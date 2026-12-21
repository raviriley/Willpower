import SwiftUI

struct BlockNotificationPreference: View {
    @Binding var isOn: Bool
    let isDenied: Bool
    let openSettings: () -> Void

    var body: some View {
        Toggle(isOn: $isOn) {
            Label("Notify when blocks start and end", systemImage: "bell")
        }
    }

    @ViewBuilder var footer: some View {
        if isDenied {
            VStack(alignment: .leading, spacing: 4) {
                Text("Notifications are denied for Willpower.")
                Button("Open Notification Settings", action: openSettings)
            }
        }
    }
}
