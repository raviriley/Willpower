import SwiftUI

struct SidebarView: View {
    @Binding var selectedCategory: SidebarCategory
    var showsAllowlists = true
    var isDaemonRunning: Bool = false
    var isUpdateAvailable: Bool = false
    var onUpdateTap: (() -> Void)? = nil

    var body: some View {
        List(SidebarCategory.allCases.filter { $0 != .allowlists || showsAllowlists }, selection: $selectedCategory) { category in
            Label(category.rawValue, systemImage: category.icon)
                .tag(category)
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                Divider()
                DaemonStatusIndicator(isRunning: isDaemonRunning, isUpdateAvailable: isUpdateAvailable, onUpdateTap: onUpdateTap)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 250)
    }
}

#Preview {
    SidebarView(selectedCategory: .constant(.status), isDaemonRunning: true)
}
