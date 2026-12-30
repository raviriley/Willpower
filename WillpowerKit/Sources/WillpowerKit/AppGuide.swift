import Foundation

/// Walks the user through Apple's app picker, one app at a time.
///
/// iOS never tells which app was picked. But the guide asked for one app, so whatever the user ticks next is that app.
public struct AppGuide<Selection: DeviceAppSelection>: Equatable {
    public let steps: [String]
    /// The apps of each step, including ones from an earlier visit. Those are not ticked in the picker, because a picker
    /// that opens with a selection can hand back other tokens for the same apps.
    public private(set) var choices: [String: Selection]
    /// The step the next tick belongs to. Nil when every step has an app or was skipped.
    public private(set) var current: String?
    /// Goes up when a tick has to go away. The picker ignores selections set from outside, so the caller then replaces it
    /// with a new, empty one.
    public private(set) var pickerNumber = 0
    /// What the picker shows as ticked.
    private var ticked = Selection()
    private var skipped: Set<String> = []
    private let original: [String: Selection]

    public init(steps: [String], choices: [String: Selection] = [:]) {
        self.steps = steps
        self.choices = choices.filter { !$0.value.isEmpty }
        original = self.choices
        current = steps.first { self.choices[$0] == nil } ?? steps.first
    }

    public func choice(for step: String) -> Selection { choices[step] ?? Selection() }

    /// The steps whose apps differ from the start, with what they hold now.
    public var changes: [String: Selection] {
        Dictionary(uniqueKeysWithValues: steps.filter { choices[$0] != original[$0] }.map { ($0, choice(for: $0)) })
    }

    /// Call with everything ticked in the picker, each time it changes.
    public mutating func pick(_ selection: Selection) {
        let added = selection.subtracting(ticked), removed = ticked.subtracting(selection)
        // Nothing asked for this app.
        guard added.isEmpty || current != nil else { return replacePicker() }
        ticked = selection
        if !removed.isEmpty {
            for step in steps where !choice(for: step).isEmpty {
                let left = choice(for: step).subtracting(removed)
                guard left != choice(for: step) else { continue }
                choices[step] = left.isEmpty ? nil : left
                if added.isEmpty, left.isEmpty { current = step }
            }
        }
        guard !added.isEmpty, let step = current else { return }
        let isFirst = choices[step] == nil
        choices[step] = choice(for: step).union(added)
        skipped.remove(step)
        // A step that had an app already was opened by the user, who may want to add more.
        if isFirst { advance(from: step) }
    }

    public mutating func open(_ step: String) {
        if steps.contains(step) { current = step }
    }

    public mutating func skip() {
        guard let step = current else { return }
        skipped.insert(step)
        advance(from: step)
    }

    /// Drops the apps of the current step and asks for it again.
    public mutating func clear() {
        guard let step = current, choices.removeValue(forKey: step) != nil else { return }
        replacePicker()
    }

    public mutating func replacePicker() {
        pickerNumber += 1
        ticked = Selection()
    }

    /// The next open step, starting over at the front.
    private mutating func advance(from step: String) {
        let index = steps.firstIndex(of: step) ?? 0
        current = (steps[(index + 1)...] + steps[..<index]).first { choices[$0] == nil && !skipped.contains($0) }
    }
}
