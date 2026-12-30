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
    @State private var hasJustFinishedSetup = false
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
            model.findInstalledApps()
            if model.cloudSync.isOn { Task { await model.cloudSync.refresh() } }
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .environment(\.openURL, OpenURLAction { _ in
            Haptic.tap.play()
            return .systemAction
        })
        .onChange(of: model.errorMessage) { _, message in
            if message != nil { Haptic.error.play() }
        }
        .alert("Something Went Wrong", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { Haptic.tap.play() }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    @ViewBuilder private var content: some View {
        if model.hasFinishedSetup {
            // Lists another device shared are ready to use, so show them instead of starting a new one.
            HomeView(model: model, draft: hasJustFinishedSetup && model.lists.isEmpty ? BlocklistConfig(name: "", domains: []) : nil)
        } else {
            SetupView(model: model) { hasJustFinishedSetup = true }
        }
    }
}
