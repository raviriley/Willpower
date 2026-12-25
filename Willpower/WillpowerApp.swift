import SwiftUI
import WillpowerKit
import AppKit

enum LaunchSheet: String, Identifiable {
    case onboarding
    case daemonSetup
    var id: Self { self }
}

@main
struct WillpowerApp: App {
    private var viewModel: WillpowerViewModel { appDelegate.viewModel }
    private var daemonManager: DaemonManager { appDelegate.daemonManager }
    @State private var updaterController = UpdaterController()
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @State private var launchSheet: LaunchSheet?
    @State private var hasJustFinishedOnboarding = false

    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Window("Willpower", id: "main") {
            ContentView(viewModel: viewModel)
                .environment(daemonManager)
                .environment(updaterController)
                .background(WindowAccessor(appDelegate: appDelegate))
                .onAppear {
                    viewModel.syncState()

                    if !hasCompletedOnboarding {
                        launchSheet = .onboarding
                    } else if daemonManager.health != .running {
                        launchSheet = .daemonSetup
                    }
                }
                .sheet(item: $launchSheet, onDismiss: {
                    // Only one sheet can be open, so the new list waits for onboarding to close.
                    guard hasJustFinishedOnboarding else { return }
                    hasJustFinishedOnboarding = false
                    viewModel.selectedCategory = .blocklists
                    viewModel.startNewList(mode: .block)
                }) { sheet in
                    switch sheet {
                    case .onboarding:
                        OnboardingView(
                            viewModel: viewModel,
                            daemonManager: daemonManager,
                            onComplete: {
                                hasCompletedOnboarding = true
                                hasJustFinishedOnboarding = true
                                launchSheet = nil
                            }
                        )
                        .interactiveDismissDisabled()
                    case .daemonSetup:
                        DaemonSetupView(daemonManager: daemonManager)
                            .interactiveDismissDisabled(daemonManager.health != .running)
                    }
                }
        }
        .windowStyle(.automatic)
        .defaultSize(width: 1000, height: 700)
        .commands {
            CommandGroup(replacing: .appInfo) {
                AboutCommand(appDelegate: appDelegate, viewModel: viewModel)

                CheckForUpdatesView()
                    .environment(updaterController)
            }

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

/// SwiftUI builds menu commands at launch, before any window exists, so this view hands
/// AppKit the way to open the main window even when SwiftUI has not built it yet.
struct AboutCommand: View {
    let appDelegate: AppDelegate
    let viewModel: WillpowerViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let _ = appDelegate.openMainWindow = { openWindow(id: "main") }
        Button("About Willpower") {
            appDelegate.showMainWindow()
            viewModel.selectedCategory = .settings
        }
    }
}

struct WindowAccessor: NSViewRepresentable {
    let appDelegate: AppDelegate

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                window.delegate = context.coordinator
                appDelegate.windowDidBecomeVisible(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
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

        func windowShouldClose(_ window: NSWindow) -> Bool {
            Task { @MainActor in
                appDelegate.hideMainWindow()
            }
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
