import SwiftUI
import WillpowerKit
import WillpowerSync

struct SyncStatusRows: View {
    let status: CloudSync.Status
    let devices: [SyncedDevice]

    var body: some View {
        switch status {
        case .off:
            EmptyView()
        case .syncing:
            LabeledContent("Status", value: "Syncing…")
        case .upToDate(let date):
            LabeledContent("Last synced", value: date.formatted(date: .omitted, time: .shortened))
        case .unavailable(let message), .failed(let message):
            Text(message)
                .font(.callout)
                .foregroundStyle(.orange)
        }
        ForEach(devices) { SyncedDeviceRow(device: $0) }
    }
}
