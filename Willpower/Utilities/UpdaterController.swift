import AppKit
import Foundation
import SwiftUI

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

        delegateHandler.onResult = { [weak self] found in
            self?.isUpdateAvailable = found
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

    private var lastBadgeRefresh: ContinuousClock.Instant?
    private static let badgeRefreshInterval: Duration = .seconds(5 * 60)

    private func refreshUpdateBadge() {
        if let lastBadgeRefresh, lastBadgeRefresh.duration(to: .now) <= Self.badgeRefreshInterval { return }
        lastBadgeRefresh = .now
        updaterController.updater.checkForUpdateInformation()
    }

    func checkForUpdates() {
        updaterController.checkForUpdates(nil)
    }

}

/// Sparkle declares `SPUUpdaterDelegate` main-actor, so its callbacks arrive on the main thread.
private final class UpdaterDelegateHandler: NSObject, SPUUpdaterDelegate {
    var onResult: ((Bool) -> Void)?

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        onResult?(true)
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        onResult?(false)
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
