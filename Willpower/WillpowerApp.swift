//
//  WillpowerApp.swift
//  Willpower
//
//  Created by Ravi Riley on 12/29/25.
//

import SwiftUI
import WillpowerKit
import AppKit

@main
struct WillpowerApp: App {
    private var viewModel: WillpowerViewModel { appDelegate.viewModel }
    private var daemonManager: DaemonManager { appDelegate.daemonManager }
    @State private var updaterController = UpdaterController()
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @State private var showOnboarding = false
    @State private var showDaemonSetup = false

    // AppDelegate adapter for menu bar and lifecycle management
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Window("Willpower", id: "main") {
            ContentView(viewModel: viewModel)
                .environment(daemonManager)
                .environment(updaterController)
                .background(WindowAccessor(appDelegate: appDelegate))
                .onAppear {
                    daemonManager.refreshStatus()

                    if !hasCompletedOnboarding {
                        // First-time user: show full onboarding
                        showOnboarding = true
                    } else if !daemonManager.isEnabled {
                        // Returning user but daemon needs setup: show daemon setup only
                        showDaemonSetup = true
                    } else {
                        // SMAppService can report .enabled from a registration
                        // record that outlived the app which earned it, leaving
                        // the helper approved-but-dead. Give the heartbeat a
                        // moment to arrive, then trust it over the record.
                        Task {
                            try? await Task.sleep(for: .seconds(20))
                            if daemonManager.hasStaleRegistration(daemonIsAlive: viewModel.isDaemonRunning) {
                                showDaemonSetup = true
                            }
                        }
                    }
                }
                // NOTE: Removed .onDisappear { viewModel.stopStateSync() }
                // Browser monitoring now continues in background when window closes
                // First-time onboarding (full flow)
                .sheet(isPresented: $showOnboarding) {
                    OnboardingView(
                        viewModel: viewModel,
                        daemonManager: daemonManager,
                        onComplete: {
                            hasCompletedOnboarding = true
                            showOnboarding = false
                            // Navigate to blocklists and create a new one
                            viewModel.selectedCategory = .blocklists
                            viewModel.createBlocklist(name: "New Blocklist", domains: [])
                        }
                    )
                    .interactiveDismissDisabled()
                }
                // Returning user daemon setup (just step 2)
                .sheet(isPresented: $showDaemonSetup) {
                    DaemonSetupView(daemonManager: daemonManager, daemonIsAlive: viewModel.isDaemonRunning)
                        .interactiveDismissDisabled(!daemonManager.isEnabled)
                }
        }
        .windowStyle(.automatic)
        .defaultSize(width: 1000, height: 700)
        .commands {
            // Replace default About with navigation to Settings
            CommandGroup(replacing: .appInfo) {
                Button("About Willpower") {
                    appDelegate.showMainWindow()
                    viewModel.selectedCategory = .settings
                }

                CheckForUpdatesView()
                    .environment(updaterController)
            }

            // Replace default Quit command - Cmd+Q hides window, keeps app in menu bar
            CommandGroup(replacing: .appTermination) {
                Button("Hide Window") {
                    appDelegate.hideMainWindow()
                }
                .keyboardShortcut("q", modifiers: .command)

                Divider()

                Button("Quit Completely") {
                    appDelegate.quitCompletely()
                }
                .keyboardShortcut("q", modifiers: [.command, .option])
            }
        }
    }
}

// MARK: - Window Accessor Helper

/// Allows AppDelegate to receive window lifecycle events
struct WindowAccessor: NSViewRepresentable {
    let appDelegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    func makeNSView(context: Context) -> NSView {
        appDelegate.openMainWindow = { openWindow(id: "main") }
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                window.isRestorable = false
                window.delegate = context.coordinator
                // Notify AppDelegate that window is visible
                appDelegate.windowDidBecomeVisible(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        // Update window delegate if window changed
        if let window = nsView.window, window.delegate !== context.coordinator {
            window.delegate = context.coordinator
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(appDelegate: appDelegate)
    }

    class Coordinator: NSObject, NSWindowDelegate {
        let appDelegate: AppDelegate

        init(appDelegate: AppDelegate) {
            self.appDelegate = appDelegate
        }

        /// Intercept window close (red X button) - hide instead of close
        func windowShouldClose(_ window: NSWindow) -> Bool {
            Task { @MainActor in
                appDelegate.hideMainWindow()
            }
            // Return false to prevent actual close - we just hide it
            return false
        }

        func windowDidBecomeKey(_ notification: Notification) {
            if let window = notification.object as? NSWindow {
                Task { @MainActor in
                    appDelegate.windowDidBecomeVisible(window)
                }
            }
        }
    }
}
