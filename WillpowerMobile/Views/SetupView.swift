import SwiftUI
import WillpowerKit

struct SetupView: View {
    enum Step { case welcome, access, sync, commitment }

    let model: PhoneModel
    @State var step = Step.welcome
    @State private var delay = 86_400
    @State private var preventsAppDeletion = true

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            switch step {
            case .welcome:
                page("shield.fill", "Take Back Your Phone",
                     "Willpower blocks the apps and websites you choose. A locked block stays on until its time is up.")
            case .access:
                page("hourglass.badge.plus", "Allow Screen Time Access",
                     "iOS blocks apps and websites through Screen Time. Willpower can't see what you do on this device.")
            case .sync:
                page("macbook.and.iphone", "Block Everywhere at Once",
                     "Share lists and blocks with your Mac through your private iCloud storage. A block you start on one device starts on the others.")
            case .commitment:
                page("hourglass", "Decide Now, Not in a Weak Moment",
                     "With Commitment on, loosening a list takes effect after a wait. So does turning Commitment off.")
                Picker("Wait", selection: $delay) { CommitmentChoices(includesOff: false) }
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Prevent Deleting Apps", isOn: $preventsAppDeletion)
                    Text(preventsAppDeletion
                         ? "No app can be deleted while Commitment is on. Deleting Willpower would end the blocking, and iOS can only protect all apps or none."
                         : "Between blocks, you can delete any app, Willpower included. That ends the blocking.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            buttons
        }
        .padding(24)
        .frame(maxWidth: 520)
        .animation(.default, value: step)
    }

    private func page(_ icon: String, _ title: String, _ text: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 64))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(title)
                .font(.title.bold())
            Text(text)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
    }

    @ViewBuilder private var buttons: some View {
        VStack(spacing: 12) {
            switch step {
            case .welcome:
                mainButton("Get Started") { step = .access }
            case .access:
                mainButton("Allow Access") {
                    Task {
                        if !model.isAuthorized { await model.requestAuthorization() }
                        if model.isAuthorized { step = .sync }
                    }
                }
                Button("Not Now") { step = .sync }
            case .sync:
                mainButton("Turn On Sync") {
                    model.setSync(true)
                    step = .commitment
                }
                Button("Not Now") { step = .commitment }
            case .commitment:
                mainButton("Turn On Commitment") {
                    model.setAppDeletionPrevented(preventsAppDeletion)
                    model.setCommitmentDelay(delay)
                    model.hasFinishedSetup = true
                }
                Button("Not Now") { model.hasFinishedSetup = true }
            }
        }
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
