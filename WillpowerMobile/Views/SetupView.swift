import SwiftUI
import WillpowerKit

struct SetupView: View {
    enum Step { case welcome, access, sync, commitment }

    let model: PhoneModel
    let onFinish: () -> Void
    @State var step = Step.welcome
    @State private var delay = 86_400
    @State private var preventsAppDeletion = true
    @State private var isAsking = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// iOS makes the app inactive at the moment its alert opens.
    private var isAlertOpen: Bool { isAsking && scenePhase != .active }

    var body: some View {
        Group {
            if step == .access { accessPage } else { centeredPage }
        }
        .padding(24)
        .frame(maxWidth: 520)
        .animation(.default, value: step)
    }

    /// Equal space above and below puts the copy in the middle, where iOS shows the real alert.
    private var accessPage: some View {
        VStack(spacing: 24) {
            ViewThatFits(in: .vertical) {
                page("hourglass.badge.plus", "Allow Screen Time Access", "Your screen time data never leaves your device.")
                page(nil, "Allow Screen Time Access", "Your screen time data never leaves your device.")
            }
            .frame(maxHeight: .infinity)
            ScreenTimeAlertCopy(isWaiting: isAsking, onContinue: askForAccess)
            pointer
                .padding(.top, -12)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func askForAccess() {
        guard !isAsking else { return }
        Haptic.tap.play()
        isAsking = true
        Task {
            if !model.isAuthorized { await model.requestAuthorization() }
            isAsking = false
            if model.isAuthorized { Haptic.success.play() }
            // Also after a refusal. The app keeps a warning on screen until access is on.
            step = .sync
        }
    }

    /// Points at the real Continue button and says to tap it. iOS dims this screen behind its alert, so the purple is brighter.
    /// The two halves of the row meet in the middle of the alert, like its buttons do.
    private var pointer: some View {
        HStack(spacing: ScreenTimeAlertCopy.gap) {
            UpArrow()
                .stroke(
                    colorScheme == .dark ? AnyShapeStyle(Color(red: 0.74, green: 0.5, blue: 1)) : AnyShapeStyle(.tint),
                    style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 64, height: 120)
                .phaseAnimator(reduceMotion ? [0] : [0, 12]) { arrow, drop in
                    arrow.offset(y: drop)
                } animation: { _ in .easeInOut(duration: 0.55) }
                .opacity(isAsking ? 1 : 0)
                .animation(.snappy, value: isAsking)
                .accessibilityHidden(true)
                .frame(width: ScreenTimeAlertCopy.continueWidth)
                .frame(maxWidth: .infinity, alignment: .trailing)
            VStack(alignment: .leading, spacing: 4) {
                Text("Tap Continue Again")
                    .font(.headline)
                Text("This alert is from iOS.")
                    .font(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(isAlertOpen ? 1 : 0)
            .animation(.default, value: isAlertOpen)
            .accessibilityHidden(!isAlertOpen)
        }
    }

    private var centeredPage: some View {
        VStack(spacing: 24) {
            Spacer()
            switch step {
            case .welcome:
                page("shield.fill", "Take Back Your Time",
                     "Willpower blocks the apps and websites that distract you. A block can't be turned off until its time is up.")
            case .access:
                EmptyView()
            case .sync:
                page("macbook.and.iphone", "Block Everywhere at Once",
                     "Share lists and blocks with your Mac through your private iCloud storage. A block you start on one device starts on the others.")
            case .commitment:
                page("hourglass", "Commit Now, Not in a Weak Moment") { CommitmentSentence(delay: $delay) }
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Prevent App Uninstall", isOn: $preventsAppDeletion)
                    if preventsAppDeletion {
                        Text(appUninstallNote)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            buttons
        }
    }

    private func page(_ icon: String?, _ title: String, _ text: String) -> some View {
        page(icon, title) { Text(text) }
    }

    private func page(_ icon: String?, _ title: String, @ViewBuilder text: () -> some View) -> some View {
        VStack(spacing: 16) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.title.bold())
            text()
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
    }

    @ViewBuilder private var buttons: some View {
        VStack(spacing: 12) {
            switch step {
            case .welcome:
                mainButton("Get Started") { move(to: .access) }
            case .access:
                EmptyView()
            case .sync:
                mainButton("Turn On Sync") {
                    model.setSync(true)
                    move(to: .commitment)
                }
                Button("Not Now") { move(to: .commitment) }
            case .commitment:
                mainButton("Turn On Commitment") {
                    model.setAppDeletionPrevented(preventsAppDeletion)
                    model.setCommitmentDelay(delay)
                    finish()
                }
                Button("Not Now", action: finish)
            }
        }
    }

    private func move(to next: Step) {
        Haptic.tap.play()
        step = next
    }

    private func finish() {
        Haptic.success.play()
        onFinish()
        model.hasFinishedSetup = true
    }

    private func mainButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }
}

/// Copies the alert iOS shows after Continue, so the real Continue button appears in the same place.
/// The sizes and words come from that alert on iOS 26 and 27.
private struct ScreenTimeAlertCopy: View {
    static let width: CGFloat = 320
    static let inset: CGFloat = 16
    static let gap: CGFloat = 8
    static let continueWidth = (width - 2 * inset - gap) / 2

    /// True from the tap until the user has answered the real alert.
    let isWaiting: Bool
    let onContinue: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 7) {
                Text("“Willpower” Would Like to Access Screen Time")
                    .font(.headline)
                Text("Providing “Willpower” access to Screen Time may allow it to see your activity data, restrict content, and limit the usage of apps and websites.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            HStack(spacing: Self.gap) {
                Button(action: onContinue) {
                    label("Continue")
                        .opacity(isWaiting ? 0 : 1)
                        .overlay { if isWaiting { ProgressView() } }
                        .background(Color(.tertiarySystemFill), in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(TouchDownStyle(action: onContinue))
                label("Don’t Allow")
                    .foregroundStyle(.white)
                    .background(.blue, in: .capsule)
                    .opacity(0.4)
                    .accessibilityHidden(true)
            }
        }
        .padding(EdgeInsets(top: 22, leading: Self.inset, bottom: Self.inset, trailing: Self.inset))
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 36))
    }

    private func label(_ title: String) -> some View {
        Text(title)
            .fontWeight(.medium)
            .frame(maxWidth: .infinity, minHeight: 48)
    }
}

/// SF Symbols has no arrow this long.
private struct UpArrow: Shape {
    func path(in rect: CGRect) -> Path {
        let head = rect.width / 2
        return Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + head))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + head))
        }
    }
}

/// Acts when the finger lands instead of when it lifts, because iOS then still needs up to a second to open its alert.
/// The button's own action stays for VoiceOver.
private struct TouchDownStyle: ButtonStyle {
    let action: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, isPressed in
                if isPressed { action() }
            }
    }
}
