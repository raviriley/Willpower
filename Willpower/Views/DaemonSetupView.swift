//
//  DaemonSetupView.swift
//  Willpower
//
//  Setup sheet that guides user through daemon registration
//

import SwiftUI
import WillpowerKit

struct DaemonSetupView: View {
    @Bindable var daemonManager: DaemonManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        DaemonSetupPanel(daemonManager: daemonManager, presentation: .sheet) {
            dismiss()
        }
    }
}

#Preview {
    DaemonSetupView(daemonManager: DaemonManager())
}
