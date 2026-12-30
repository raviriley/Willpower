import AppKit
import SwiftUI
import WillpowerKit

/// The part of app blocking that needs the user's session: a warning before open apps close, a polite quit
/// that lets them save, and a reason when a blocked app is opened. The daemon enforces without any of it.
@MainActor
final class AppEnforcer {
    private struct Rule {
        var appName: String
        var blockName: String
        var end: Date?
        var closesAt: Date
    }

    /// How long before the deadline open apps are asked to quit.
    private static let politeQuitLead: TimeInterval = 15

    private let worker = AppBlockWorker()
    private let notice = AppNoticePanel()
    private var rules: [String: Rule] = [:]
    private var warned: Set<String> = []
    private var asked: Set<pid_t> = []

    init() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let identifier = app.bundleIdentifier else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { self?.appLaunched(identifier, pid: pid) }
        }
    }

    func update(blocks: [ActiveBlock], now: Date, name: (ActiveBlock) -> String) {
        var updated: [String: Rule] = [:]
        for block in blocks where block.mode == .block {
            for app in block.apps where !AppBlocking.protectedApps.contains(app.bundleIdentifier) {
                let rule = Rule(appName: app.name, blockName: name(block), end: block.expiresAt,
                                closesAt: block.startedAt.addingTimeInterval(DaemonCore.appQuitGrace))
                guard let other = updated[app.bundleIdentifier] else {
                    updated[app.bundleIdentifier] = rule
                    continue
                }
                // Of two blocks, the longer one is the one worth naming.
                let isLonger = (rule.end ?? .distantFuture) > (other.end ?? .distantFuture)
                updated[app.bundleIdentifier] = isLonger ? rule : other
                updated[app.bundleIdentifier]?.closesAt = min(rule.closesAt, other.closesAt)
            }
        }
        rules = updated
        warned.formIntersection(updated.keys)
        worker.setBlockedApps(Set(updated.filter { $0.value.closesAt <= now }.keys))

        let closing = updated.filter { $0.value.closesAt > now }
        guard !closing.isEmpty else {
            asked = []
            return
        }
        for app in NSWorkspace.shared.runningApplications {
            guard let identifier = app.bundleIdentifier, let rule = closing[identifier] else { continue }
            if warned.insert(identifier).inserted {
                let seconds = Int(rule.closesAt.timeIntervalSince(now).rounded(.up))
                notice.show(icon: app.icon, title: "\(rule.appName) closes in \(seconds) seconds",
                            message: "\(rule.blockName) has started. Save your work.")
            }
            if rule.closesAt.timeIntervalSince(now) <= Self.politeQuitLead, asked.insert(app.processIdentifier).inserted {
                app.terminate()
            }
        }
    }

    private func appLaunched(_ identifier: String, pid: pid_t) {
        guard let rule = rules[identifier], let app = NSRunningApplication(processIdentifier: pid) else { return }
        app.forceTerminate()
        notice.show(icon: app.icon, title: "\(rule.appName) is blocked",
                    message: rule.end.map { "\(rule.blockName) runs until \(formattedEnd($0))." } ?? "\(rule.blockName) is on.")
    }
}

/// A small panel that tells why an app closed. It never takes the keyboard.
@MainActor
final class AppNoticePanel {
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show(icon: NSImage?, title: String, message: String) {
        let view = NSHostingView(rootView: AppNoticeView(icon: icon, title: title, message: message))
        view.frame.size = view.fittingSize

        let panel = self.panel ?? NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.midX - panel.frame.width / 2, y: screen.maxY - panel.frame.height - 24))
        }
        panel.orderFrontRegardless()
        self.panel = panel

        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }
}

struct AppNoticeView: View {
    let icon: NSImage?
    let title: String
    let message: String

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 40, height: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(message)
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize()
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}
