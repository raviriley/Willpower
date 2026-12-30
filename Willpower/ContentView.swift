import SwiftUI
import WillpowerKit

struct ContentView: View {
    @Bindable var viewModel: WillpowerViewModel
    @Environment(DaemonManager.self) private var daemonManager
    @Environment(UpdaterController.self) private var updaterController

    var body: some View {
        NavigationSplitView {
            SidebarView(selectedCategory: $viewModel.selectedCategory, showsAllowlists: viewModel.allowlistsEnabled || !viewModel.allowLists.isEmpty, isDaemonRunning: viewModel.isDaemonRunning, isUpdateAvailable: updaterController.isUpdateAvailable, onUpdateTap: { updaterController.checkForUpdates() })
        } content: {
            ContentListView(viewModel: viewModel, daemonManager: daemonManager)
        } detail: {
            DetailView(viewModel: viewModel)
        }
        .environment(\.clockOffset, viewModel.clockOffset)
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 900, minHeight: 600)
        .sheet(item: $viewModel.activationTarget) { target in
            ActivationSheet(viewModel: viewModel, listId: target.listId, mode: target.mode)
        }
        .sheet(item: $viewModel.newList) { NewListSheet(viewModel: viewModel, list: $0) }
        .alert("Error", isPresented: .init(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.clearError() } }
        )) {
            Button("OK") { viewModel.clearError() }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }
}

struct ContentListView: View {
    @Bindable var viewModel: WillpowerViewModel
    @Bindable var daemonManager: DaemonManager

    var body: some View {
        Group {
            switch viewModel.selectedCategory {
            case .status:
                StatusDashboardView(viewModel: viewModel)
            case .blocklists:
                ListsView(viewModel: viewModel, mode: .block)
            case .allowlists:
                ListsView(viewModel: viewModel, mode: .allow)
            case .schedules:
                ScheduleListView(viewModel: viewModel)
            case .triggers:
                TriggerListView(viewModel: viewModel)
            case .settings:
                SettingsView(viewModel: viewModel, daemonManager: daemonManager)
            }
        }
        .navigationSplitViewColumnWidth(min: 250, ideal: 300)
    }
}

struct DetailView: View {
    @Bindable var viewModel: WillpowerViewModel

    var body: some View {
        Group {
            switch viewModel.selectedCategory {
            case .status:
                if viewModel.liveBlocks.isEmpty {
                    ContentUnavailableView(
                        "No Active Blocks",
                        systemImage: "checkmark.shield",
                        description: Text("All websites are currently accessible")
                    )
                } else {
                    ActiveBlocksDetailView(viewModel: viewModel)
                }
            case .blocklists:
                if let blocklistId = viewModel.selectedBlocklistId {
                    ListDetailView(viewModel: viewModel, listId: blocklistId, mode: .block)
                } else {
                    ContentUnavailableView(
                        "Select a Blocklist",
                        systemImage: "list.bullet.rectangle",
                        description: Text("Choose a blocklist from the list to view details")
                    )
                }
            case .allowlists:
                if let allowlistId = viewModel.selectedAllowlistId {
                    ListDetailView(viewModel: viewModel, listId: allowlistId, mode: .allow)
                } else {
                    ContentUnavailableView(
                        "Select an Allowlist",
                        systemImage: "checkmark.shield",
                        description: Text("Choose an allowlist from the list to view details")
                    )
                }
            case .schedules:
                ScheduleDetailView(viewModel: viewModel)
            case .triggers:
                TriggerDetailView(viewModel: viewModel)
            case .settings:
                EmptyView()
            }
        }
    }
}

#Preview {
    ContentView(viewModel: WillpowerViewModel())
        .environment(DaemonManager())
        .environment(UpdaterController())
}
