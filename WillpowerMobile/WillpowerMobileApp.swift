import BackgroundTasks
import SwiftUI
import WillpowerKit
import WillpowerSync

@main
struct WillpowerMobileApp: App {
    private static let refreshTask = "raviriley.Willpower.mobile.refresh"

    @State private var model = PhoneModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .tint(Color("AccentColor"))
                .environment(\.clockOffset, model.clockOffset)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { scheduleRefresh() }
        }
        .backgroundTask(.appRefresh(Self.refreshTask)) {
            await scheduleRefresh()
            await model.waitForAuthorization()
            await model.refresh()
            await model.cloudSync.refresh()
        }
    }

    /// A backstop. iOS decides when it runs, so nothing depends on it.
    private func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 3_600)
        try? BGTaskScheduler.shared.submit(request)
    }
}

struct RootView: View {
    @Bindable var model: PhoneModel
    @State private var finishedSetup: (isNow: Bool, list: UUID?) = (false, nil)
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            #if DEBUG
            if PhoneModel.isDemo { DemoView(model: model) } else { content }
            #else
            content
            #endif
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            if model.cloudSync.isOn { Task { await model.cloudSync.refresh() } }
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .alert("Something Went Wrong", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    @ViewBuilder private var content: some View {
        if model.hasFinishedSetup {
            MainView(model: model, tab: finishedSetup.isNow ? .lists : .home, openList: finishedSetup.list)
        } else {
            SetupView(model: model) { finishedSetup = (true, $0) }
        }
    }
}

struct MainView: View {
    enum Page { case home, lists, settings }

    let model: PhoneModel
    @State var tab = Page.home
    var openList: UUID?

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "shield.fill", value: .home) { HomeView(model: model) }
            Tab("Lists", systemImage: "list.bullet.rectangle", value: .lists) { ListsView(model: model, path: openList.map { [$0] } ?? []) }
            Tab("Settings", systemImage: "gearshape", value: .settings) { SettingsView(model: model) }
        }
    }
}
