import SwiftUI

/// Keeps the colors of a Screen Time token's label the same while the app is not in front.
///
/// Another iOS process draws these labels. When the user leaves, iOS takes pictures of the app in light and dark mode,
/// and the change of color makes that process draw every name again. If iOS has closed it by the time the user
/// returns, the names are blank.
struct SteadyLabel<Content: View>: View {
    @ViewBuilder let label: () -> Content
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var lastScheme: ColorScheme?

    private var activeScheme: ColorScheme? { scenePhase == .active ? colorScheme : nil }

    var body: some View {
        label()
            .environment(\.colorScheme, activeScheme ?? lastScheme ?? colorScheme)
            .onChange(of: activeScheme, initial: true) { _, scheme in
                if let scheme { lastScheme = scheme }
            }
    }
}
