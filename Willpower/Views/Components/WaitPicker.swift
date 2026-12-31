import SwiftUI
import WillpowerKit

/// What a wait can be: the ones in the menu, and the units and limits for one the user enters.
struct WaitOptions {
    let choices: [Int]
    let units: [WaitEntry.Unit]
    let range: ClosedRange<Int>
    let zeroLabel: String
    /// Says what a wait of this many seconds leads to, before the user sets it.
    var note: (Int) -> String? = { _ in nil }

    static let commitment = WaitOptions(
        choices: Commitment.choices, units: [.hours, .days], range: Commitment.customRange, zeroLabel: "Off",
        note: { "It then takes \(waitDescription($0)) to shorten Commitment or turn it off." }
    )
    static let emergencyUnlock = WaitOptions(
        choices: EmergencyUnlock.waitChoices, units: [.minutes], range: EmergencyUnlock.waitRange, zeroLabel: "None"
    )

    func label(_ seconds: Int) -> String { seconds == 0 ? zeroLabel : waitDescription(seconds) }
}

/// A menu of waits. Its last choice asks for any other wait.
struct WaitPicker<Label: View>: View {
    let title: String
    let options: WaitOptions
    var includesZero = true
    @Binding var seconds: Int
    @ViewBuilder let label: Label

    @State private var isEntering = false

    /// Stands for the menu's Custom choice, which is no wait itself.
    private static var custom: Int { -1 }

    /// The wait in use may be one the user entered, here or on another device.
    private var choices: [Int] {
        Set(options.choices + [seconds]).filter { includesZero || $0 > 0 }.sorted()
    }

    var body: some View {
        Picker(selection: Binding(get: { seconds }, set: { pick($0) })) {
            ForEach(choices, id: \.self) { Text(options.label($0)).tag($0) }
            Divider()
            Text("Custom…").tag(Self.custom)
        } label: {
            label
        }
        .sheet(isPresented: $isEntering) {
            CustomWaitView(title: title, options: options, seconds: seconds) { seconds = $0 }
        }
    }

    private func pick(_ choice: Int) {
        Haptic.selection.play()
        if choice == Self.custom { isEntering = true } else { seconds = choice }
    }
}

/// Asks for a number and a unit. Nothing changes until the user clicks Set, because a longer Commitment counts at once.
struct CustomWaitView: View {
    let title: String
    let options: WaitOptions
    let onSet: (Int) -> Void

    @State private var entry: WaitEntry
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(title: String, options: WaitOptions, seconds: Int, onSet: @escaping (Int) -> Void) {
        self.title = title
        self.options = options
        self.onSet = onSet
        _entry = State(initialValue: WaitEntry(seconds: seconds, units: options.units, range: options.range))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Wait", text: $entry.text, prompt: Text("Number"))
                            .labelsHidden()
                            .focused($isFocused)
                            #if os(macOS)
                            .textFieldStyle(.roundedBorder)
                            #else
                            .keyboardType(.numberPad)
                            #endif
                            .onSubmit(set)
                        if options.units.count > 1 {
                            Picker("Unit", selection: $entry.unit) {
                                ForEach(options.units, id: \.self) { Text($0.name).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                            .onChange(of: entry.unit) { Haptic.selection.play() }
                        } else {
                            Text(entry.unit.name)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    #if os(macOS)
                    Text(title)
                    #endif
                } footer: {
                    if let seconds = entry.seconds {
                        if let note = options.note(seconds) { Text(note) }
                    } else {
                        Text("Enter a whole number from \(entry.limits.lowerBound.formatted()) to \(entry.limits.upperBound.formatted()).")
                            .foregroundStyle(.orange)
                    }
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            .frame(width: 360, height: 170)
            #else
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        Haptic.tap.play()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set") {
                        Haptic.tap.play()
                        set()
                    }
                    .disabled(entry.seconds == nil)
                }
            }
        }
        .presentationDetents([.height(260)])
        .onAppear { isFocused = true }
    }

    private func set() {
        guard let seconds = entry.seconds else { return }
        onSet(seconds)
        dismiss()
    }
}

private extension WaitEntry.Unit {
    var name: String {
        switch self {
        case .minutes: "minutes"
        case .hours: "hours"
        case .days: "days"
        }
    }
}

/// The two waits in Settings, on the Mac and the iPhone.
struct CommitmentPicker: View {
    @Binding var seconds: Int

    var body: some View {
        WaitPicker(title: "Commitment", options: .commitment, seconds: $seconds) {
            Label("Commitment", systemImage: "hourglass")
        }
    }
}

struct EmergencyUnlockWaitPicker: View {
    @Binding var seconds: Int

    var body: some View {
        WaitPicker(title: "Unlock Wait", options: .emergencyUnlock, seconds: $seconds) {
            Label("Unlock Wait", systemImage: "timer")
        }
    }
}
