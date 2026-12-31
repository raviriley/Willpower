import SwiftUI
import Combine

extension EnvironmentValues {
    /// Trusted time minus the system clock, so countdowns stay right when the clock is wrong.
    @Entry var clockOffset: TimeInterval = 0
}

struct TimeRemainingView: View {
    let expiresAt: Date
    var showsEnd = true

    @Environment(\.clockOffset) private var clockOffset
    @Environment(\.dynamicTypeSize) private var textSize

    @State private var timeRemaining: TimeInterval = 0

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        // Side by side, very large text would break the countdown in the middle.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 4))
        layout {
            Text(formattedTime)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(timeRemaining < 300 ? .orange : .primary)
            if showsEnd {
                Text("(until \(formattedEnd(expiresAt)))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .onReceive(timer) { _ in
            timeRemaining = max(0, expiresAt.timeIntervalSinceNow - clockOffset)
        }
        .onAppear {
            timeRemaining = max(0, expiresAt.timeIntervalSinceNow - clockOffset)
        }
    }

    private var formattedTime: String {
        let days = Int(timeRemaining) / 86400
        let hours = (Int(timeRemaining) % 86400) / 3600
        let minutes = (Int(timeRemaining) % 3600) / 60
        let seconds = Int(timeRemaining) % 60

        if days > 0 {
            return String(format: "%dd %02d:%02d:%02d", days, hours, minutes, seconds)
        } else if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        } else {
            return String(format: "%02d:%02d", minutes, seconds)
        }
    }
}

#Preview {
    VStack(spacing: 20) {
        TimeRemainingView(expiresAt: Date().addingTimeInterval(3661))
        TimeRemainingView(expiresAt: Date().addingTimeInterval(125))
        TimeRemainingView(expiresAt: Date().addingTimeInterval(59))
    }
    .padding()
}
