import FamilyControls
import SwiftUI
import WillpowerKit

/// Which app belongs to each blocked website. iOS never tells an app which apps are installed or which one was picked,
/// so the user chooses each one once. After that, every block of the website covers the app, also one started on a Mac.
struct SiteAppsView: View {
    let model: PhoneModel

    /// The website whose app the user is choosing.
    @State private var openSite: SiteApp?
    @State private var isPicking = false
    @State private var picked = FamilyActivitySelection()
    @State private var hasPickedOnlyWebsites = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let sites = model.siteApps
        Form {
            AccessWarning(model: model)
            if sites.isEmpty {
                ContentUnavailableView("No Blocked Websites", systemImage: "app.badge.checkmark",
                                       description: Text("Add a website to a blocklist, and then choose its app here."))
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    rows(sites.filter { $0.appName != nil })
                } footer: {
                    Text("Choose the app for each website. Willpower then blocks the app on this device whenever it blocks the website, also when your Mac starts the block.")
                }
                let others = sites.filter { $0.appName == nil }
                if !others.isEmpty { Section("Other Websites") { rows(others) } }
            }
        }
        .navigationTitle("Apps for Websites")
        .navigationBarTitleDisplayMode(.inline)
        .familyActivityPicker(headerText: pickerHeader, isPresented: $isPicking, selection: $picked)
        .onChange(of: isPicking) { _, isOpen in
            if !isOpen { savePicked() }
        }
        .alert("Choose an App", isPresented: $hasPickedOnlyWebsites) {
            Button("OK") { Haptic.tap.play() }
        } message: {
            Text("You chose a website. Choose the app instead.")
        }
        // Seeing the page counts as having been asked.
        .onAppear { model.stopOffering(model.appsToOffer) }
    }

    private var pickerHeader: String {
        guard let openSite else { return "" }
        return openSite.appName.map { "Search for \($0), and choose only that app." } ?? "Search for the app of \(openSite.site), and choose only that app."
    }

    private func rows(_ sites: [SiteApp]) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())
        return ForEach(sites) { app in
            let selection = model.data.apps.desired(forSite: app.site)
            Button { pick(app, current: selection) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    layout {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name)
                                .foregroundStyle(Color.primary)
                            if app.appName != nil {
                                Text(app.site)
                                    .font(.caption)
                                    .foregroundStyle(Color.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(selection.isEmpty ? "Choose" : "Change")
                    }
                    AppRows(selection: selection)
                        .foregroundStyle(Color.primary)
                }
                .contentShape(.rect)
            }
            .disabled(!model.isAuthorized)
            if let change = model.data.apps.pendingSites[app.site] {
                PendingChangeRow(title: "App you removed", appliesAt: change.appliesAt) { model.undoSelection(for: app) }
            }
        }
    }

    private func pick(_ app: SiteApp, current: AppSelection) {
        Haptic.tap.play()
        openSite = app
        picked = current.picked
        isPicking = true
    }

    private func savePicked() {
        guard let app = openSite else { return }
        openSite = nil
        var chosen = AppSelection(picked)
        hasPickedOnlyWebsites = !chosen.hasApps && !chosen.websites.isEmpty
        guard !hasPickedOnlyWebsites else { return }
        chosen.websites = []
        guard chosen != model.data.apps.desired(forSite: app.site) else { return }
        model.setSelection(chosen, for: app)
    }
}

/// Asks once about apps that stay open while their website is blocked.
struct SiteAppOffer: View {
    let apps: [SiteApp]
    let onChoose: () -> Void
    let onDecline: () -> Void

    private var names: String { apps.map(\.name).formatted(.list(type: .and)) }

    private var title: String {
        switch apps.count {
        case 1: "Block the \(names) app too?"
        case 2, 3: "Block the \(names) apps too?"
        default: "Block \(apps.count) apps too?"
        }
    }

    private var explanation: String {
        if apps.count == 1, let app = apps.first {
            return "Blocking \(app.site) does not block the \(app.name) app on this device. Choose the app once, and Willpower blocks it whenever it blocks the website."
        }
        return "Blocking a website does not block its app on this device. Choose the apps for \(names) once, and Willpower blocks each one whenever it blocks its website."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            Text(explanation)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { buttons }
                VStack(alignment: .leading, spacing: 8) { buttons }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var buttons: some View {
        Button(apps.count == 1 ? "Choose App" : "Choose Apps", action: onChoose)
            .buttonStyle(.borderedProminent)
        Button("No Thanks") {
            Haptic.tap.play()
            onDecline()
        }
            .buttonStyle(.bordered)
    }
}
