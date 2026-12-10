import AppKit
import SwiftUI
import ServiceManagement
import WillpowerKit
import os.log

private let logger = WillpowerLogger.logger(subsystem: WillpowerLogger.appSubsystem, category: .appDelegate)

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    let viewModel = WillpowerViewModel()
    let daemonManager = DaemonManager()
    private var mainWindow: NSWindow?
    var openMainWindow: (() -> Void)?
    private var isWindowVisible = false
    private var iconUpdateTimer: Timer?
    private var quitShortcutMonitor: Any?
    private lazy var logoIcon: NSImage = createLogoIcon()

    override init() {
        super.init()
        viewModel.daemonManager = daemonManager
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenuBarItem()
        quitShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "q" else {
                return event
            }
            Task { @MainActor [weak self] in
                logger.info("Command-Q: hiding window and continuing browser monitoring")
                self?.hideMainWindow()
            }
            return nil
        }

        logger.info("Starting state sync and browser monitoring from app lifecycle")
        viewModel.startStateSync()

        let launchedAtLogin = isLaunchedAtLogin()

        if launchedAtLogin {
            NSApp.setActivationPolicy(.accessory)
            isWindowVisible = false
            logger.info("Launched at login - running in background")
        } else {
            NSApp.setActivationPolicy(.regular)
            isWindowVisible = true
            logger.info("User-initiated launch - showing window")
        }

        startIconUpdateTimer()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        logger.info("Last window closed; continuing browser monitoring")
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        logger.info("App termination requested")
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        logger.info("App terminating; browser monitoring will stop")
        if let quitShortcutMonitor { NSEvent.removeMonitor(quitShortcutMonitor) }
        quitShortcutMonitor = nil
        viewModel.stopStateSync()
        iconUpdateTimer?.invalidate()
        iconUpdateTimer = nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Let SwiftUI create its singleton if no content view has been mounted yet.
        if !flag && mainWindow == nil && findMainContentWindow() == nil && openMainWindow == nil {
            return true
        }
        if !flag {
            showMainWindow()
        }
        return false // This delegate handled reopening; do not also ask SwiftUI.
    }

    private func isLaunchedAtLogin() -> Bool {
        if let event = NSAppleEventManager.shared().currentAppleEvent {
            if let propData = event.paramDescriptor(forKeyword: keyAEPropData)?.stringValue,
               propData.contains("com.apple.loginitemregistration") {
                return true
            }
        }

        let bootTime = ProcessInfo.processInfo.systemUptime
        if bootTime < 120 {
            if SMAppService.mainApp.status == .enabled {
                return true
            }
        }

        return false
    }

    private func setupMenuBarItem() {
        guard statusItem == nil else { return }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        logger.debug("Created NSStatusItem")

        if let button = statusItem?.button {
            updateMenuBarIcon()
            button.action = #selector(menuBarButtonClicked)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            logger.debug("Configured status item button")
        } else {
            logger.error("Failed to get status item button")
        }

        setupMenu()
    }

    private func setupMenu() {
        statusMenu = NSMenu()

        let openItem = NSMenuItem(title: "Open Willpower", action: #selector(showMainWindow), keyEquivalent: "")
        openItem.target = self
        statusMenu?.addItem(openItem)

        statusMenu?.addItem(NSMenuItem.separator())

        let statusItem = NSMenuItem(title: "Status: Ready", action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        statusItem.tag = 100
        statusMenu?.addItem(statusItem)

        statusMenu?.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit Completely", action: #selector(quitCompletelyFromMenu), keyEquivalent: "")
        quitItem.target = self
        statusMenu?.addItem(quitItem)
    }

    private func startIconUpdateTimer() {
        guard iconUpdateTimer == nil else { return }

        iconUpdateTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor [weak self] in
                self?.updateMenuBarIcon()
                self?.updateStatusMenuItem()
            }
        }
    }

    func updateMenuBarIcon() {
        guard let button = statusItem?.button else { return }

        let isBlocking = !viewModel.liveBlocks.isEmpty

        if isBlocking {
            if let image = NSImage(systemSymbolName: "shield.fill", accessibilityDescription: "Willpower Active") {
                let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
                button.image = image.withSymbolConfiguration(config)
            }
        } else {
            button.image = logoIcon
        }
    }

    private func createLogoIcon() -> NSImage {
        let size: CGFloat = 18
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            NSColor.black.setStroke()

            let scale = size / 24.0
            let lineWidth: CGFloat = 1.5

            let shieldPath = NSBezierPath()
            shieldPath.lineWidth = lineWidth
            shieldPath.lineCapStyle = .round
            shieldPath.lineJoinStyle = .round

            shieldPath.move(to: NSPoint(x: 4 * scale, y: (24 - 13) * scale))
            shieldPath.line(to: NSPoint(x: 4 * scale, y: (24 - 6) * scale))

            shieldPath.curve(to: NSPoint(x: 12 * scale, y: (24 - 2.28) * scale),
                            controlPoint1: NSPoint(x: 4 * scale, y: (24 - 5) * scale),
                            controlPoint2: NSPoint(x: 9 * scale, y: (24 - 2.28) * scale))

            shieldPath.curve(to: NSPoint(x: 20 * scale, y: (24 - 6) * scale),
                            controlPoint1: NSPoint(x: 15 * scale, y: (24 - 2.28) * scale),
                            controlPoint2: NSPoint(x: 20 * scale, y: (24 - 5) * scale))

            shieldPath.line(to: NSPoint(x: 20 * scale, y: (24 - 13) * scale))

            shieldPath.curve(to: NSPoint(x: 12 * scale, y: (24 - 21.95) * scale),
                            controlPoint1: NSPoint(x: 20 * scale, y: (24 - 18) * scale),
                            controlPoint2: NSPoint(x: 16 * scale, y: (24 - 21) * scale))

            shieldPath.curve(to: NSPoint(x: 4 * scale, y: (24 - 13) * scale),
                            controlPoint1: NSPoint(x: 8 * scale, y: (24 - 21) * scale),
                            controlPoint2: NSPoint(x: 4 * scale, y: (24 - 18) * scale))

            shieldPath.stroke()

            let wPath = NSBezierPath()
            wPath.lineWidth = lineWidth
            wPath.lineCapStyle = .round
            wPath.lineJoinStyle = .round

            wPath.move(to: NSPoint(x: 8.5 * scale, y: (24 - 8) * scale))
            wPath.line(to: NSPoint(x: 8.5 * scale, y: (24 - 16) * scale))

            wPath.move(to: NSPoint(x: 15.5 * scale, y: (24 - 8) * scale))
            wPath.line(to: NSPoint(x: 15.5 * scale, y: (24 - 16) * scale))

            wPath.move(to: NSPoint(x: 8.5 * scale, y: (24 - 16) * scale))
            wPath.line(to: NSPoint(x: 12 * scale, y: (24 - 12) * scale))

            wPath.move(to: NSPoint(x: 15.5 * scale, y: (24 - 16) * scale))
            wPath.line(to: NSPoint(x: 12 * scale, y: (24 - 12) * scale))

            wPath.stroke()

            return true
        }

        image.isTemplate = true
        return image
    }

    private func updateStatusMenuItem() {
        guard let menu = statusMenu else { return }

        if let statusItem = menu.item(withTag: 100) {
            if !viewModel.liveBlocks.isEmpty {
                statusItem.title = viewModel.blockingSummary
            } else {
                statusItem.title = "Status: Ready"
            }
        }
    }

    @objc private func menuBarButtonClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.option) {
            statusItem?.menu = statusMenu
            statusItem?.button?.performClick(nil)
            // Reset menu to nil after showing to allow left-click action
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.statusItem?.menu = nil
            }
        } else {
            showMainWindow()
        }
    }

    @objc func showMainWindow() {
        NSApp.setActivationPolicy(.regular)

        if let window = mainWindow {
            showAndFocusWindow(window)
            logger.debug("Showing cached window")
            return
        }

        if let window = findMainContentWindow() {
            mainWindow = window
            showAndFocusWindow(window)
            logger.debug("Showing found window")
            return
        }

        logger.debug("No window found - requesting new window")
        requestNewWindow()
    }

    private func showAndFocusWindow(_ window: NSWindow) {
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()

        NSApp.activate(ignoringOtherApps: true)

        DispatchQueue.main.async {
            window.makeKey()
            NSApp.activate(ignoringOtherApps: true)
        }

        isWindowVisible = true
    }

    private func findMainContentWindow() -> NSWindow? {
        for window in NSApp.windows {
            guard window.canBecomeMain else { continue }
            guard window.frame.width > 200 && window.frame.height > 200 else { continue }
            guard window.className != "NSStatusBarWindow" else { continue }

            return window
        }
        return nil
    }

    private func requestNewWindow() {
        openMainWindow?()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            if let window = self?.findMainContentWindow() {
                self?.mainWindow = window
                self?.showAndFocusWindow(window)
                logger.debug("Window created and shown")
            } else {
                logger.warning("Failed to create window")
            }
        }
    }

    func hideMainWindow() {
        let window = mainWindow ?? findMainContentWindow()
        window?.orderOut(nil)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            NSApp.setActivationPolicy(.accessory)
        }

        isWindowVisible = false
        logger.info("Window hidden; continuing browser monitoring")
    }

    func windowDidBecomeVisible(_ window: NSWindow) {
        mainWindow = window
        isWindowVisible = true
        NSApp.setActivationPolicy(.regular)
    }

    @objc private func quitCompletelyFromMenu() {
        quitCompletely()
    }

    func quitCompletely() {
        if viewModel.requiresBackgroundMonitoring {
            showQuitWarningThenTerminate()
        } else {
            viewModel.stopStateSync()
            NSApp.terminate(nil)
        }
    }

    private func showQuitWarningThenTerminate() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "Quit Willpower?"
        alert.informativeText = "You have visit-based triggers enabled. If you quit Willpower, browser monitoring will stop and these triggers won't work."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Quit Anyway")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            forceQuit()
        } else {
            if !isWindowVisible {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    private func forceQuit() {
        NSApp.terminate(nil)
    }
}
