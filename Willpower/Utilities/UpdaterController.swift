import AppKit
import Foundation
import os
import SwiftUI

#if canImport(Sparkle)
import Sparkle

@MainActor
@Observable
final class UpdaterController {

    private let updaterController: SPUStandardUpdaterController
    private let delegateHandler = UpdaterDelegateHandler()

    var isUpdateAvailable: Bool = false

    var canCheckForUpdates: Bool {
        updaterController.updater.canCheckForUpdates
    }

    init() {
        updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: delegateHandler,
            userDriverDelegate: nil
        )

        delegateHandler.onResult.withLock {
            $0 = { [weak self] found in
                Task { @MainActor in self?.isUpdateAvailable = found }
            }
        }

        refreshUpdateBadge()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshUpdateBadge() }
        }
    }

    private var lastBadgeRefresh: Date = .distantPast
    private static let badgeRefreshInterval: TimeInterval = 5 * 60

    private func refreshUpdateBadge() {
        guard Date().timeIntervalSince(lastBadgeRefresh) > Self.badgeRefreshInterval else { return }
        lastBadgeRefresh = Date()
        updaterController.updater.checkForUpdateInformation()
    }

    func checkForUpdates() {
        updaterController.checkForUpdates(nil)
    }

}

/// Sparkle may call its delegate on any thread, so this type is not main-actor isolated.
private nonisolated final class UpdaterDelegateHandler: NSObject, SPUUpdaterDelegate, Sendable {
    let onResult = OSAllocatedUnfairLock<(@Sendable (Bool) -> Void)?>(initialState: nil)

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        onResult.withLock { $0 }?(true)
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        onResult.withLock { $0 }?(false)
    }
}

struct CheckForUpdatesView: View {
    @Environment(UpdaterController.self) private var updaterController

    var body: some View {
        Button("Check for Updates...") {
            updaterController.checkForUpdates()
        }
        .disabled(!updaterController.canCheckForUpdates)
    }
}

#else

@MainActor
@Observable
final class UpdaterController {
    var isUpdateAvailable: Bool = false
    var canCheckForUpdates: Bool { false }

    init() {
        print("[UpdaterController] Sparkle not available - updates disabled")
    }

    func checkForUpdates() {
        print("[UpdaterController] Sparkle not available")
    }
}

struct CheckForUpdatesView: View {
    var body: some View {
        Button("Check for Updates...") { }
            .disabled(true)
    }
}

#endif
