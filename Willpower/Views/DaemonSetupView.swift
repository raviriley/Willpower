import SwiftUI
import WillpowerKit

struct DaemonSetupView: View {
    @Bindable var daemonManager: DaemonManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        DaemonSetupPanel(daemonManager: daemonManager, presentation: .sheet, onFinish: {
            dismiss()
        }, onSetUpLater: {
            dismiss()
        })
    }
}

#Preview {
    DaemonSetupView(daemonManager: DaemonManager())
}
