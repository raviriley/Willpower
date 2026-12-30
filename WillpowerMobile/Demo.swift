#if DEBUG
import FamilyControls
import ManagedSettings
import SwiftUI
import WillpowerKit

/// Shows screens with made-up data in the simulator, which has no Screen Time to ask.
/// Run with `-demo -screen <name>`. Nothing is saved, blocked, or synced.
/// `scripts/appstore-screenshots.sh` takes the App Store screenshots from the `store-` screens and `setup-commitment`.
struct DemoView: View {
    let model: PhoneModel
    @State private var isFilled = false

    private var screen: String {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-screen"), index + 1 < arguments.count else { return "main" }
        return arguments[index + 1]
    }

    var body: some View {
        ZStack {
            if isFilled { content }
        }
        .onAppear {
            switch screen {
            case "home-empty": break
            case "home-waiting": Self.fillWithWaitingDeletions(model)
            case let name where name.hasPrefix("store-"): Self.fillForStore(model, isBlocking: name == "store-home")
            default: Self.fill(model)
            }
            isFilled = true
        }
    }

    @ViewBuilder private var content: some View {
        switch screen {
        case "setup": SetupView(model: model, onFinish: {})
        case "setup-access": SetupView(model: model, onFinish: {}, step: .access)
        case "setup-sync": SetupView(model: model, onFinish: {}, step: .sync)
        case "setup-commitment": SetupView(model: model, onFinish: {}, step: .commitment)
        case "editor": if let list = model.lists.first { NavigationStack { ListEditorView(model: model, listId: list.id) } }
        case "allowlist": if let list = model.lists.last { NavigationStack { ListEditorView(model: model, listId: list.id) } }
        case "delete": Color.clear.sheet(isPresented: .constant(true)) { DeleteConfirmation(list: BlocklistConfig(name: "Games", domains: [], createdAt: .now - 42 * 86_400), now: .now) {} }
        case "disclaimer": Color.clear.sheet(isPresented: .constant(true)) { AllowlistDisclaimer {} }
        case "schedule": if let list = model.lists.last {
            ScheduleEditorView(draft: ScheduleDraft(), lockEnd: { model.state.lockEnd(saving: $0, in: list, now: model.now) }, onSave: { _ in })
        }
        case "start": if let list = model.lists.last { StartBlockView(model: model, list: list) }
        case "settings": NavigationStack { SettingsView(model: model) }
        case "app-guide": AppGuideView(steps: model.appsToChoose.map(AppGuideStep.init)) { _ in }
        case "site-apps": NavigationStack { SiteAppsView(model: model) }
        case "guide": NavigationStack { HardeningGuide(model: model) }
        case "store-new-list": NewListView(model: model, list: Self.list(from: ListMode.forMode(.block).presets[0], .block))
        case "store-start": if let list = model.lists.first { StartBlockView(model: model, list: list) }
        case "store-schedule": ScheduleEditorView(draft: ScheduleDraft(), lockEnd: { _ in nil }, onSave: { _ in })
        case "store-allowlist": if let list = model.lists.last { NavigationStack { ListEditorView(model: model, listId: list.id) } }
        default: HomeView(model: model)
        }
    }

    /// Every list is deleted, but Commitment makes the deletions wait.
    private static func fillWithWaitingDeletions(_ model: PhoneModel) {
        for preset in ListMode.forMode(.block).presets {
            model.create(BlocklistConfig(name: preset.name, domains: preset.domains), selection: AppSelection())
        }
        model.setCommitmentDelay(86_400)
        for list in model.lists { model.deleteList(list.id) }
    }

    /// Every template as a list, with no warnings and nothing waiting.
    private static func fillForStore(_ model: PhoneModel, isBlocking: Bool) {
        for (preset, apps) in zip(ListMode.forMode(.block).presets, [8, 7, 10, 5]) {
            model.create(list(from: preset, .block), selection: madeUpApps(apps))
        }
        for preset in ListMode.forMode(.allow).presets {
            model.create(list(from: preset, .allow), selection: AppSelection())
        }
        model.stopOffering(model.appsToOffer.map(\.site))
        if isBlocking, let list = model.lists.first { model.start(list, seconds: 7_200, isLocked: true, isLocalOnly: false) }
    }

    private static func list(from preset: ListPreset, _ mode: BlocklistMode) -> BlocklistConfig {
        BlocklistConfig(name: preset.name, domains: preset.domains, mode: mode)
    }

    /// iOS cannot name these apps, so show them only as a count.
    private static func madeUpApps(_ count: Int) -> AppSelection {
        var selection = AppSelection()
        for index in 0..<count {
            let token = ["data": Data("app \(index)".utf8)]
            if let json = try? JSONEncoder().encode(token), let app = try? JSONDecoder().decode(ApplicationToken.self, from: json) {
                selection.apps.insert(app)
            }
        }
        return selection
    }

    private static func fill(_ model: PhoneModel) {
        func add(_ name: String, _ mode: BlocklistMode, _ preset: ListPreset?) -> UUID {
            let list = BlocklistConfig(name: name, domains: preset?.domains ?? [], mode: mode)
            model.create(list, selection: AppSelection())
            return list.id
        }
        let games = add("Games", .block, ListMode.forMode(.block).presets.last)
        let social = add("Social Media", .block, ListMode.forMode(.block).presets.first)
        _ = add("Study", .allow, ListMode.forMode(.allow).presets.last)
        model.change(games) { list in
            list.apps = [BlockedApp(bundleIdentifier: "com.valvesoftware.steam", name: "Steam")]
            list.keywords = ["speedrun"]
            list.triggers = [.scheduleBased(ScheduleBasedTrigger(windows: [
                .init(startHour: 20, startMinute: 30, endHour: 7, endMinute: 0, weekdays: ScheduleBasedTrigger.ScheduleWindow.weekdaysOnly)
            ]))]
        }
        if let list = model.list(games) { model.start(list, seconds: 7_200, isLocked: true, isLocalOnly: false) }
        model.setCommitmentDelay(86_400)
        model.change(social) { $0.domains.removeLast() }
        model.setCommitmentDelay(0)
    }
}
#endif
