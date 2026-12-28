import AppKit
import SwiftUI
import WillpowerKit

/// Shows whether Willpower may read each browser's tabs, with a button for every browser that needs one.
struct BrowserAccessSection: View {
    @State private var statuses: [BrowserMonitor.Browser: BrowserStatus] = [:]
    @State private var asking: Set<BrowserMonitor.Browser> = []

    var body: some View {
        Section {
            ForEach(installedBrowsers, id: \.self) { browser in
                BrowserAccessRow(name: browser.rawValue, status: statuses[browser], isAsking: asking.contains(browser)) {
                    allow(browser)
                }
            }
        } header: {
            Text("Browser Access")
                .task { await watch() }
        } footer: {
            Text("Visit-count triggers and keywords need access to browser tabs.\(needsToOpenBrowser ? " Willpower has to open a closed browser to check its access." : "")")
        }
    }

    private var installedBrowsers: [BrowserMonitor.Browser] {
        BrowserMonitor.Browser.allCases.filter {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleIdentifier) != nil
        }
    }

    private var needsToOpenBrowser: Bool {
        statuses.values.contains { !$0.isRunning && $0.access != .allowed }
    }

    /// The user opens and closes browsers and changes System Settings while this is on screen.
    private func watch() async {
        while !Task.isCancelled {
            let latest = await BrowserMonitor.statuses(of: installedBrowsers)
            if latest != statuses { statuses = latest }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func allow(_ browser: BrowserMonitor.Browser) {
        let wasDenied = statuses[browser]?.access == .denied
        asking.insert(browser)
        Task {
            let status = await BrowserMonitor.requestAccess(to: browser)
            statuses[browser] = status
            asking.remove(browser)
            // macOS never asks again after a no, so only System Settings can change it.
            if wasDenied && status.access == .denied {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
        }
    }
}

struct BrowserAccessRow: View {
    let name: String
    /// Nil until the first check finishes.
    let status: BrowserStatus?
    let isAsking: Bool
    let allow: () -> Void

    var body: some View {
        HStack {
            Text(name)
            Spacer()
            if let status {
                switch status.access {
                case .allowed:
                    Text(status.isRunning ? "Running" : "Not Running")
                        .foregroundStyle(status.isRunning ? Color.green : .secondary)
                case .denied, .notAskedYet:
                    Text("Not Allowed")
                        .foregroundStyle(.orange)
                    button("Allow")
                case nil:
                    button("Check Access")
                }
            }
        }
    }

    @ViewBuilder private func button(_ title: String) -> some View {
        if isAsking {
            ProgressView()
                .controlSize(.small)
        } else {
            Button(title, action: allow)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("\(title), \(name)")
        }
    }
}
