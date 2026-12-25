#if DEBUG
import SwiftUI
import WillpowerKit

/// Shows screens with made-up data in the simulator, which has no Screen Time to ask.
/// Run with `-demo -screen <name>`. Nothing is saved, blocked, or synced.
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
            Self.fill(model)
            isFilled = true
        }
    }

    @ViewBuilder private var content: some View {
        switch screen {
        case "setup": SetupView(model: model, onFinish: { _ in })
        case "setup-access": SetupView(model: model, onFinish: { _ in }, step: .access)
        case "setup-sync": SetupView(model: model, onFinish: { _ in }, step: .sync)
        case "setup-commitment": SetupView(model: model, onFinish: { _ in }, step: .commitment)
        case "home": HomeView(model: model)
        case "lists": ListsView(model: model)
        case "editor": if let list = model.lists.first { NavigationStack { ListEditorView(model: model, listId: list.id) } }
        case "allowlist": if let list = model.lists.last { NavigationStack { ListEditorView(model: model, listId: list.id) } }
        case "schedule": ScheduleEditorView(draft: ScheduleDraft(), onSave: { _ in }, onDelete: {})
        case "start": if let list = model.lists.last { StartBlockView(model: model, list: list) }
        case "settings": SettingsView(model: model)
        case "guide": NavigationStack { HardeningGuide(model: model) }
        default: MainView(model: model)
        }
    }

    private static func fill(_ model: PhoneModel) {
        let games = model.addList(name: "Games", mode: .block, preset: ListMode.forMode(.block).presets.last)
        let social = model.addList(name: "Social Media", mode: .block, preset: ListMode.forMode(.block).presets.first)
        _ = model.addList(name: "Study", mode: .allow, preset: ListMode.forMode(.allow).presets.last)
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
