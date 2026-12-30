import Foundation
import WillpowerKit

/// Everything Willpower knows on this device.
nonisolated struct PhoneData: Codable {
    var state = WillpowerState()
    var apps = DeviceAppRules<AppSelection>()
    /// The entries of the web filter, which keep their place while a block holds them. Files from before this key lack it.
    private(set) var webFilter: [String]?

    func webFilter(blocking domains: Set<String>) -> [String] {
        SiteCatalog.screenTimeDomains(blocking: domains, keeping: webFilter ?? [], leavingRoomFor: apps.enforced.websites.count).domains
    }

    mutating func updateWebFilter(now: Date) {
        webFilter = webFilter(blocking: DaemonCore.enforcementTargets(for: state, now: now).blockedDomains)
    }
}

/// Does on an iPhone what the daemon does on a Mac. No process runs all the time here, so the app and the
/// monitor extension share one file and run the same rules whenever iOS wakes either of them.
nonisolated enum PhoneStore {
    static let appGroup = "group.raviriley.Willpower"

    static let folder: URL = {
        #if DEBUG
        // Lets the demo in the simulator start from nothing and leave the real file alone.
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            return FileManager.default.temporaryDirectory.appending(path: "demo-\(ProcessInfo.processInfo.processIdentifier)")
        }
        #endif
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) ?? .applicationSupportDirectory
    }()

    private static var file: URL { folder.appending(path: "willpower.json") }

    static func load() throws -> PhoneData {
        guard FileManager.default.fileExists(atPath: file.path) else { return PhoneData() }
        return try JSONDecoder().decode(PhoneData.self, from: Data(contentsOf: file))
    }

    /// Makes a change, runs the time-driven rules, and saves. An unreadable file throws and stays as it is.
    static func update(network: Date? = nil, _ change: (inout PhoneData, _ now: Date) -> Void = { _, _ in }) throws -> PhoneData {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let lock = open(folder.appending(path: "lock").path, O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { flock(lock, LOCK_UN) }

        var data = try load()
        let reading = ClockReading.current { PhoneEnforcer.isTimeAutomatic }
        let (now, correction) = data.state.advanceClock(reading: reading, network: network)
        if let correction { data.apps.apply(correction) }

        change(&data, now)
        markListsWithApps(&data)
        DaemonCore.tick(&data.state, now: now, calendar: TrustedClock.calendar(timeZone: data.state.clock?.timeZone ?? reading.timeZone),
                        alternates: data.state.clock.map { TrustedClock.alternateContexts($0, reading: reading) } ?? [])
        data.apps.update(for: data.state, now: now)
        markListsWithApps(&data)
        data.updateWebFilter(now: now)

        try JSONEncoder().encode(data).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return data
    }

    private static func markListsWithApps(_ data: inout PhoneData) {
        data.state.listsWithDeviceApps = Set(data.apps.lists.filter { !$0.value.isEmpty }.keys)
    }
}
