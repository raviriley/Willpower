import SwiftUI
import ServiceManagement
import WillpowerKit
import AppKit
import UniformTypeIdentifiers
import os.log

private let logger = WillpowerLogger.settings

struct SettingsView: View {
    @Bindable var viewModel: WillpowerViewModel
    @Bindable var daemonManager: DaemonManager
    @Environment(UpdaterController.self) private var updaterController
    @Environment(\.scenePhase) private var scenePhase

    @State private var isShowingResetConfirmation = false
    @State private var isShowingImportSheet = false
    @State private var launchAtLogin = false
    @State private var browserAccess: [BrowserMonitor.Browser: BrowserAccess] = [:]
    @State private var dailyResetTime: Date = Calendar.current.date(bySettingHour: 5, minute: 0, second: 0, of: Date()) ?? Date()

    var body: some View {
        Form {
            Section {
                HStack {
                    Label("Blocking Status", systemImage: viewModel.liveBlocks.isEmpty ? "shield" : "shield.fill")
                    Spacer()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(blockingStatusColor)
                            .frame(width: 8, height: 8)
                        Text(blockingStatusText)
                            .foregroundStyle(blockingStatusColor)
                    }
                }

                if daemonManager.health != .running {
                    HStack {
                        Text(daemonManager.recoveryMessage)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            switch daemonManager.health {
                            case .notInstalled: daemonManager.register()
                            case .needsApproval: daemonManager.openSystemSettings()
                            case .unresponsive: daemonManager.reinstall()
                            case .running: break
                            }
                        } label: {
                            if daemonManager.isReinstalling {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                switch daemonManager.health {
                                case .notInstalled: Text("Install")
                                case .needsApproval: Text("Open System Settings")
                                case .unresponsive: Text("Reinstall")
                                case .running: EmptyView()
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(daemonManager.isReinstalling)
                    }
                } else if let daemonVer = viewModel.daemonVersion, daemonVer != appVersionShort {
                    HStack {
                        Text("The background helper is version \(daemonVer), but the app is \(appVersionShort).")
                            .font(.callout)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button {
                            daemonManager.reinstall()
                        } label: {
                            if daemonManager.isReinstalling {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Text("Update Daemon")
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(daemonManager.isReinstalling)
                    }
                }

                if let error = daemonManager.lastError {
                    DaemonErrorMessageView(error: error)
                }

                if let lastHeartbeat = viewModel.lastDaemonHeartbeat {
                    HStack {
                        Label("Last Active", systemImage: "clock")
                        Spacer()
                        Text(lastHeartbeat, style: .relative)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Status")
            }

            Section {
                ForEach(installedBrowsers, id: \.self) { browser in
                    HStack {
                        Text(browser.rawValue)
                        Spacer()
                        let access = browserAccess[browser] ?? .notAskedYet
                        Text(access.label)
                            .foregroundStyle(access.color)
                    }
                }
                if browserAccess.values.contains(where: { $0 == .denied }) {
                    Button("Open Automation Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                    }
                }
            } header: {
                Text("Browser Access")
            } footer: {
                Text("Visit-count triggers and keywords need access to browser tabs.")
            }
            .onAppear(perform: refreshBrowserAccess)

            CommitmentSection(viewModel: viewModel)

            AllowlistSettings(isEnabled: Binding(get: { viewModel.allowlistsEnabled }, set: { viewModel.setAllowlistsEnabled($0) }))
                .disabled(!viewModel.isDaemonRunning)

            SyncSection(viewModel: viewModel)

            Section {
                Toggle(isOn: $launchAtLogin) {
                    Label("Launch at Login", systemImage: "power")
                }
                .onChange(of: launchAtLogin) { _, newValue in
                    setLaunchAtLogin(newValue)
                }

                DatePicker("Daily Visit Reset", selection: $dailyResetTime, displayedComponents: .hourAndMinute)
                    .onChange(of: dailyResetTime) { _, newValue in
                        let hour = Calendar.current.component(.hour, from: newValue)
                        let minute = Calendar.current.component(.minute, from: newValue)
                        viewModel.updateDailyResetTime(hour: hour, minute: minute)
                    }

                notificationPreference
            } header: {
                Text("Preferences")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Visit counts for all triggers reset daily at this time.")
                    notificationPreference.footer
                }
            }

            Section {
                Button {
                    exportData()
                } label: {
                    Label("Export Data", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderless)

                Button {
                    isShowingImportSheet = true
                } label: {
                    Label("Import Data", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderless)

                // It deletes every list, so it takes as long as deleting one.
                HoldToDeleteButton(title: "Reset All Data") { isShowingResetConfirmation = true }
                    .disabled(hasLockedBlocks)
            } header: {
                Text("Data")
            } footer: {
                if hasLockedBlocks {
                    Text("Cannot reset data while locked blocks are active.")
                        .foregroundStyle(.orange.opacity(0.8))
                }
            }

            Section {
                Link(destination: URL(string: "https://x.com/ravi_riley")!) {
                    HStack {
                        Label("Created by Ravi Riley", systemImage: "person.fill")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.borderless)

                HStack {
                    Label("App Version", systemImage: "info.circle")
                    Spacer()
                    Text(appVersion)
                        .foregroundStyle(.secondary)
                }

                Button {
                    updaterController.checkForUpdates()
                } label: {
                    Label("Check for Updates", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderless)

                if let daemonVersion = viewModel.daemonVersion {
                    HStack {
                        Label("Daemon Version", systemImage: "server.rack")
                        Spacer()
                        Text(daemonVersion)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack {
                    Label("Blocklists", systemImage: "list.bullet.rectangle")
                    Spacer()
                    Text("\(viewModel.regularBlocklists.count)")
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Label("Allowlists", systemImage: "checkmark.shield")
                    Spacer()
                    Text("\(viewModel.allowLists.count)")
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Label("Triggers", systemImage: "eye.trianglebadge.exclamationmark")
                    Spacer()
                    Text("\(viewModel.independentTriggers.count)")
                        .foregroundStyle(.secondary)
                }

                Link(destination: URL(string: "https://willpowerapp.com/bug-report")!) {
                    HStack {
                        Label("Report a Bug", systemImage: "ladybug")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.borderless)

                Link(destination: URL(string: "https://github.com/raviriley/Willpower")!) {
                    Label("View on GitHub", systemImage: "link")
                }
                .buttonStyle(.borderless)
            } header: {
                Text("About")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshBrowserAccess()
        }
        .onAppear {
            loadLaunchAtLoginState()
            Task { await viewModel.refreshNotificationPermission() }
            dailyResetTime = Calendar.current.date(
                bySettingHour: viewModel.dailyResetHour,
                minute: viewModel.dailyResetMinute,
                second: 0,
                of: Date()
            ) ?? Date()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await viewModel.refreshNotificationPermission() }
            }
        }
        .alert("Reset All Data?", isPresented: $isShowingResetConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Reset", role: .destructive) {
                resetAllData()
            }
        } message: {
            Text("This will delete all lists, triggers, and visit history\(viewModel.isSyncOn ? " on all your devices" : ""). This action cannot be undone.")
        }
        .fileImporter(
            isPresented: $isShowingImportSheet,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
    }

    private var installedBrowsers: [BrowserMonitor.Browser] {
        BrowserMonitor.Browser.allCases.filter {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleIdentifier) != nil
        }
    }

    private func refreshBrowserAccess() {
        browserAccess = Dictionary(uniqueKeysWithValues: installedBrowsers.map {
            ($0, BrowserMonitor.access(for: $0))
        })
    }

    private var notificationPreference: BlockNotificationPreference {
        BlockNotificationPreference(
            isOn: Binding(
                get: { viewModel.notifyBlockChanges },
                set: { viewModel.setNotifyBlockChanges($0) }
            ),
            isDenied: viewModel.notificationsDenied,
            openSettings: {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
                    NSWorkspace.shared.open(url)
                }
            }
        )
    }

    private var blockingStatusColor: Color {
        if viewModel.isDaemonRunning {
            return viewModel.liveBlocks.isEmpty ? .green : .blue
        }
        return .red
    }

    private var blockingStatusText: String {
        switch daemonManager.health {
        case .running:
            if viewModel.liveBlocks.isEmpty {
                return "Ready"
            } else {
                return viewModel.blockingSummary
            }
        case .notInstalled:
            return "Not Installed"
        case .needsApproval:
            return "Needs Approval"
        case .unresponsive:
            return "Not Responding"
        }
    }

    private var hasLockedBlocks: Bool {
        viewModel.liveBlocks.contains { $0.isLocked }
    }

    private var appVersionShort: String {
        Bundle.main.shortVersion
    }

    private var appVersion: String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(appVersionShort) (\(build))"
    }

    private func loadLaunchAtLoginState() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        // Reverting the toggle after a failure calls this again; stop when it already matches.
        guard enabled != (SMAppService.mainApp.status == .enabled) else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            logger.error("Failed to set launch at login: \(error.localizedDescription)")
            viewModel.errorMessage = "Could not change Launch at Login: \(error.localizedDescription)"
            launchAtLogin = !enabled
        }
    }

    private func exportData() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "willpower-backup.json"
        panel.title = "Export Data"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try viewModel.exportData(to: url)
        } catch {
            viewModel.errorMessage = "Failed to export: \(error.localizedDescription)"
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try viewModel.importData(from: url)
        } catch CocoaError.userCancelled {
            return
        } catch {
            viewModel.errorMessage = "Failed to import: \(error.localizedDescription)"
        }
    }

    private func resetAllData() {
        for blocklist in viewModel.blocklists {
            viewModel.deleteBlocklist(blocklist)
        }

        for trigger in viewModel.independentTriggers {
            viewModel.deleteIndependentTrigger(trigger)
        }
    }
}

private extension BrowserAccess {
    var label: String {
        switch self {
        case .allowed: "Allowed"
        case .denied: "Denied"
        case .notAskedYet: "Not Asked Yet"
        case .notRunning: "Not Running"
        }
    }

    var color: Color {
        switch self {
        case .allowed: .green
        case .denied: .red
        case .notAskedYet: .orange
        case .notRunning: .secondary
        }
    }
}

#Preview {
    SettingsView(viewModel: WillpowerViewModel(), daemonManager: DaemonManager())
        .environment(UpdaterController())
}
