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
                .sheet(item: $launchSheet) { sheet in
                    switch sheet {
                    case .onboarding:
                        OnboardingView(
                            viewModel: viewModel,
                            daemonManager: daemonManager,
                            onComplete: {
                                hasCompletedOnboarding = true
                                launchSheet = nil
                                viewModel.selectedCategory = .blocklists
                                viewModel.createBlocklist(name: "New Blocklist", domains: [])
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
                Button("About Willpower") {
                    appDelegate.showMainWindow()
                    viewModel.selectedCategory = .settings
                }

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
