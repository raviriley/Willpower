import CloudKit
import Foundation
import Observation
import WillpowerKit
import os
#if os(macOS)
import Security
#endif

/// Moves `SyncLedger` items through the user's private iCloud database. Payloads are encrypted fields.
@MainActor
@Observable
public final class CloudSync: CKSyncEngineDelegate {
    public enum Status: Equatable, Sendable {
        case off
        /// This build cannot use iCloud, or nobody is signed in to it.
        case unavailable(String)
        case syncing
        case upToDate(Date)
        case failed(String)
    }

    public static let containerID = "iCloud.raviriley.Willpower"
    private static let recordType = "Item"
    private static let zoneID = CKRecordZone.ID(zoneName: "Willpower")

    private struct Storage: Codable {
        var ledger = SyncLedger()
        var engineState: CKSyncEngine.State.Serialization?
        /// CloudKit's own fields of the last record version seen, which a save needs to avoid conflicts.
        var systemFields: [String: Data] = [:]
        /// How far `pullChanges` has read. The engine keeps its own position in `engineState`.
        var changeToken: Data?
    }

    public private(set) var status: Status = .off
    public private(set) var devices: [SyncedDevice] = []
    /// Called with the merged values after another device changed something.
    @ObservationIgnored public var onRemoteChange: ((SyncSnapshot, _ endedBlocks: Set<UUID>) -> Void)?

    /// Called before changes from iCloud are merged. Push here whatever changed on this device but is not
    /// recorded yet, or the merged values would undo it.
    @ObservationIgnored public var onWillMerge: (() -> Void)?

    @ObservationIgnored private let storageURL: URL
    @ObservationIgnored private var storage: Storage
    @ObservationIgnored private var engine: CKSyncEngine?
    /// Why iCloud refused the last save. The engine does not always throw it, and may not try the save again.
    @ObservationIgnored private var saveError: CKError?
    @ObservationIgnored private let log = Logger(subsystem: WillpowerLogger.kitSubsystem, category: "CloudSync")

    public init(storageURL: URL) {
        self.storageURL = storageURL
        storage = (try? Data(contentsOf: storageURL)).flatMap { try? JSONDecoder().decode(Storage.self, from: $0) } ?? Storage()
        devices = storage.ledger.snapshot().devices
    }

    public var isOn: Bool { engine != nil }

    /// False in builds signed without the iCloud entitlement, where CloudKit would stop the app.
    public static var isSupportedByBuild: Bool {
        guard Bundle.main.object(forInfoDictionaryKey: "WillpowerCloudSync") as? Bool != false else { return false }
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let services = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-services" as CFString, nil) as? [String]
        return services?.contains("CloudKit") == true
        #else
        return true
        #endif
    }

    // MARK: Control

    /// `isResuming` is false when the user just turned sync on. History from an earlier install must not count then.
    public func start(with local: SyncSnapshot, isResuming: Bool) {
        guard engine == nil else { return }
        if !isResuming { storage = Storage() }
        guard Self.isSupportedByBuild else {
            status = .unavailable("This copy of Willpower was built without iCloud.")
            return
        }
        let container = CKContainer(identifier: Self.containerID)
        let engine = CKSyncEngine(.init(database: container.privateCloudDatabase, stateSerialization: storage.engineState, delegate: self))
        self.engine = engine
        status = .syncing
        if storage.engineState == nil {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
        }
        // Record what is here before the first fetch, or merging would read missing lists as deleted ones.
        storage.ledger.record(local, now: Date(), isStart: true)
        sendUnsent()
        announce()
        Task { await refresh() }
    }

    /// Forgets the sync history. Lists stay on every device.
    public func stop() {
        engine = nil
        saveError = nil
        storage = Storage()
        devices = []
        save()
        status = .off
    }

    public func push(_ local: SyncSnapshot, ended: [UUID] = [], now: Date = Date()) {
        guard engine != nil else { return }
        storage.ledger.recordEnded(ended, now: now)
        storage.ledger.record(local, now: now)
        devices = storage.ledger.snapshot().devices
        sendUnsent()
    }

    /// Hands `onRemoteChange` everything known again, for a device that could not apply it before.
    public func replay() {
        guard isOn else { return }
        announce()
    }

    private func sendUnsent() {
        guard let engine, !storage.ledger.unsent.isEmpty else { return }
        save()
        engine.state.add(pendingRecordZoneChanges: storage.ledger.unsent.map { .saveRecord(recordID($0)) })
    }

    public func refresh() async {
        guard let engine else { return }
        if saveError != nil {
            saveError = nil
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
        }
        sendUnsent()
        do {
            try await engine.fetchChanges()
            try await pullChanges()
            try await engine.sendChanges()
            if self.engine != nil { status = saveError.map(Self.status) ?? .upToDate(Date()) }
        } catch {
            log.error("Sync failed: \(error.localizedDescription)")
            if self.engine != nil { status = Self.status(for: saveError ?? error) }
        }
    }

    /// Asks iCloud for changes. After its first fetch, the engine contacts iCloud only when a push notification
    /// arrives, so a lost one would leave this device without a block that started on another.
    private func pullChanges() async throws {
        let database = CKContainer(identifier: Self.containerID).privateCloudDatabase
        var isMoreComing = true
        while isMoreComing, let engine {
            let token = storage.changeToken.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0) }
            do {
                let changes = try await database.recordZoneChanges(inZoneWith: Self.zoneID, since: token)
                guard engine === self.engine else { return }
                storage.changeToken = try NSKeyedArchiver.archivedData(withRootObject: changes.changeToken, requiringSecureCoding: true)
                isMoreComing = changes.moreComing
                receive(changes.modificationResultsByID.values.compactMap { try? $0.get().record })
            } catch let error as CKError where error.code == .changeTokenExpired && token != nil {
                storage.changeToken = nil
            } catch let error as CKError where [.zoneNotFound, .userDeletedZone].contains(error.code) {
                guard engine === self.engine else { return }
                uploadEverything()
                return
            }
        }
    }

    private func receive(_ records: [CKRecord]) {
        guard let engine, !records.isEmpty else { return }
        onWillMerge?()
        records.forEach(merge)
        engine.state.add(pendingRecordZoneChanges: storage.ledger.unsent.map { .saveRecord(recordID($0)) })
        announce()
    }

    /// Creates the zone and sends every item, for a new account or after the iCloud data was deleted.
    private func uploadEverything() {
        storage.systemFields = [:]
        storage.changeToken = nil
        storage.ledger.markAllUnsent()
        engine?.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
        sendUnsent()
        save()
    }

    private static func status(for error: Error) -> Status {
        switch (error as? CKError)?.code {
        case .notAuthenticated, .accountTemporarilyUnavailable: .unavailable("Sign in to iCloud on this device to sync.")
        case .networkUnavailable, .networkFailure: .failed("Offline. Willpower syncs when the connection is back.")
        case .quotaExceeded: .failed("Your iCloud storage is full.")
        default: .failed("iCloud sync has a problem. Your other devices may not have the latest changes.")
        }
    }

    private func recordID(_ id: String) -> CKRecord.ID { CKRecord.ID(recordName: id, zoneID: Self.zoneID) }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(storage).write(to: storageURL, options: .atomic)
        } catch {
            log.error("Could not save sync state: \(error.localizedDescription)")
        }
    }

    // MARK: Records

    private func record(for item: SyncItem) -> CKRecord {
        let record = storage.systemFields[item.id].flatMap(Self.record(fromSystemFields:))
            ?? CKRecord(recordType: Self.recordType, recordID: recordID(item.id))
        record["kind"] = item.kind.rawValue
        record["modifiedAt"] = item.modifiedAt
        record.encryptedValues["payload"] = item.payload
        return record
    }

    private static func item(from record: CKRecord) -> SyncItem? {
        guard record.recordType == recordType, let kind = (record["kind"] as? String).flatMap(SyncItem.Kind.init(rawValue:)),
              let modifiedAt = record["modifiedAt"] as? Date else { return nil }
        return SyncItem(id: record.recordID.recordName, kind: kind, modifiedAt: modifiedAt, payload: record.encryptedValues["payload"] as? Data)
    }

    private static func systemFields(of record: CKRecord) -> Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: archiver)
        return archiver.encodedData
    }

    private static func record(fromSystemFields data: Data) -> CKRecord? {
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        unarchiver.requiresSecureCoding = true
        defer { unarchiver.finishDecoding() }
        return CKRecord(coder: unarchiver)
    }

    private func merge(_ record: CKRecord) {
        guard let item = Self.item(from: record) else { return }
        storage.systemFields[item.id] = Self.systemFields(of: record)
        storage.ledger.merge(item)
    }

    // MARK: CKSyncEngineDelegate

    public func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let changes = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        let ledger = storage.ledger
        let records = Dictionary(uniqueKeysWithValues: changes.compactMap { change -> (CKRecord.ID, CKRecord)? in
            guard case .saveRecord(let id) = change, let item = ledger.items[id.recordName] else { return nil }
            return (id, record(for: item))
        })
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes) { id in
            if records[id] == nil { syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(id)]) }
            return records[id]
        }
    }

    public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard syncEngine === engine else { return }
        switch event {
        case .stateUpdate(let event):
            storage.engineState = event.stateSerialization
            save()

        case .accountChange(let event):
            switch event.changeType {
            case .signIn:
                uploadEverything()
            case .signOut, .switchAccounts:
                // The next account must not receive this one's lists through the ledger.
                stop()
                status = .unavailable("The iCloud account changed. Turn sync on again to use the new one.")
            @unknown default:
                break
            }

        case .fetchedDatabaseChanges(let event):
            if event.deletions.contains(where: { $0.zoneID == Self.zoneID }) { uploadEverything() }

        case .fetchedRecordZoneChanges(let event):
            receive(event.modifications.map(\.record))
            reportUpToDate()

        case .sentDatabaseChanges(let event):
            if let failure = event.failedZoneSaves.first { reportSaveError(failure.error) }

        case .sentRecordZoneChanges(let event):
            for record in event.savedRecords {
                storage.systemFields[record.recordID.recordName] = Self.systemFields(of: record)
                if let item = Self.item(from: record) { storage.ledger.markSent(item) }
            }
            var retry: [CKSyncEngine.PendingRecordZoneChange] = []
            var didMerge = false
            if event.failedRecordSaves.contains(where: { $0.error.code == .serverRecordChanged }) { onWillMerge?() }
            for failure in event.failedRecordSaves {
                let id = failure.record.recordID
                switch failure.error.code {
                case .serverRecordChanged:
                    guard let server = failure.error.serverRecord else { continue }
                    merge(server)
                    didMerge = true
                    if storage.ledger.unsent.contains(id.recordName) { retry.append(.saveRecord(id)) }
                case .zoneNotFound where saveError == nil:
                    syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
                    storage.systemFields[id.recordName] = nil
                    retry.append(.saveRecord(id))
                case .unknownItem:
                    storage.systemFields[id.recordName] = nil
                    retry.append(.saveRecord(id))
                default:
                    reportSaveError(failure.error)
                }
            }
            syncEngine.state.add(pendingRecordZoneChanges: retry)
            reportUpToDate()
            if didMerge { announce() } else { save() }

        default:
            break
        }
    }

    private func reportUpToDate() {
        guard storage.ledger.unsent.isEmpty else { return }
        saveError = nil
        status = .upToDate(Date())
    }

    private func reportSaveError(_ error: CKError) {
        log.error("Could not save to iCloud, CKError \(error.code.rawValue): \(error.localizedDescription)")
        saveError = error
        status = Self.status(for: error)
    }

    private func announce() {
        save()
        let snapshot = storage.ledger.snapshot()
        devices = snapshot.devices
        onRemoteChange?(snapshot, storage.ledger.endedBlocks)
    }
}
