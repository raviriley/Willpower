//
//  UpdaterController.swift
//  Willpower
//
//  Manages automatic updates using Sparkle framework.
//  Provides SwiftUI integration for update checking.
//

import AppKit
import Foundation
import SwiftUI

#if canImport(Sparkle)
import Sparkle

/// Observable controller for Sparkle updates
/// Use this to integrate update checking into SwiftUI views
@MainActor
@Observable
final class UpdaterController {

    // MARK: - Properties

    private let updaterController: SPUStandardUpdaterController
    private let delegateHandler = UpdaterDelegateHandler()

    /// Sparkle's appcast is authoritative: the badge must offer an installable update.
    var isUpdateAvailable: Bool = false

    /// Whether the updater can check for updates
    var canCheckForUpdates: Bool {
        updaterController.updater.canCheckForUpdates
    }

    // MARK: - Initialization

    init() {
        // Initialize the standard Sparkle updater controller
        // This handles all the UI for update prompts
        updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: delegateHandler,
            userDriverDelegate: nil
        )

        delegateHandler.onUpdateFound = { [weak self] in
            Task { @MainActor in self?.isUpdateAvailable = true }
        }
        delegateHandler.onNoUpdateFound = { [weak self] in
            Task { @MainActor in self?.isUpdateAvailable = false }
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

    /// Asks Sparkle whether an update exists without showing any UI, at most every 5 minutes.
    private func refreshUpdateBadge() {
        guard Date().timeIntervalSince(lastBadgeRefresh) > 300 else { return }
        lastBadgeRefresh = Date()
        updaterController.updater.checkForUpdateInformation()
    }

    // MARK: - Actions

    /// Manually check for updates
    /// Shows the update UI if an update is available
    func checkForUpdates() {
        updaterController.checkForUpdates(nil)
    }

}

// MARK: - Sparkle Delegate

private class UpdaterDelegateHandler: NSObject, SPUUpdaterDelegate {
    var onUpdateFound: (() -> Void)?
    var onNoUpdateFound: (() -> Void)?

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        onUpdateFound?()
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        onNoUpdateFound?()
    }
}

/// SwiftUI view for "Check for Updates" menu item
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

// MARK: - Stub Implementation (when Sparkle is not available)

/// Stub controller when Sparkle is not imported
/// This allows the app to compile without Sparkle during development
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
