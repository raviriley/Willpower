import Foundation

/// A waiting period while the user types it: a whole number and its unit.
public struct WaitEntry: Sendable, Equatable {
    /// The raw value is the length in seconds.
    public enum Unit: Int, Sendable {
        case minutes = 60, hours = 3_600, days = 86_400
    }

    public var text: String
    public var unit: Unit
    /// The shortest and longest wait, in seconds.
    public let range: ClosedRange<Int>

    /// Starts with `seconds` in the longest unit that fits it. `units` goes from short to long.
    public init(seconds: Int, units: [Unit], range: ClosedRange<Int>) {
        let start = min(max(seconds, range.lowerBound), range.upperBound)
        unit = units.last { start > 0 && start.isMultiple(of: $0.rawValue) } ?? units[0]
        text = String(start / unit.rawValue)
        self.range = range
    }

    /// The numbers the user can enter for the picked unit.
    public var limits: ClosedRange<Int> {
        let first = (range.lowerBound + unit.rawValue - 1) / unit.rawValue
        return first...max(first, range.upperBound / unit.rawValue)
    }

    /// Nil unless the text is a whole number within the limits.
    public var seconds: Int? {
        let digits = text.trimmingCharacters(in: .whitespaces).map(\.wholeNumberValue)
        // Six digits cannot overflow. A keyboard can type digits of another script, which `Int` does not read.
        guard (1...6).contains(digits.count), digits.allSatisfy({ $0.map((0...9).contains) == true }) else { return nil }
        let count = digits.reduce(0) { $0 * 10 + ($1 ?? 0) }
        return limits.contains(count) ? count * unit.rawValue : nil
    }
}
