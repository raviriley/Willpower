import Darwin
import Foundation

/// What the system says about time at one moment. The user can change `wall` and `timeZone`,
/// but not `uptime`, which counts seconds since boot and keeps counting during sleep.
public struct ClockReading: Sendable {
    public var wall: Date
    public var uptime: TimeInterval
    public var bootID: String
    public var timeZone: String
    /// True while the system sets the time zone from the location, so the user cannot pick another.
    public var isTimeZoneAutomatic: Bool

    public init(wall: Date, uptime: TimeInterval, bootID: String, timeZone: String, isTimeZoneAutomatic: Bool = false) {
        self.wall = wall
        self.uptime = uptime
        self.bootID = bootID
        self.timeZone = timeZone
        self.isTimeZoneAutomatic = isTimeZoneAutomatic
    }

    public static func current(isTimeZoneAutomatic: () -> Bool) -> ClockReading {
        NSTimeZone.resetSystemTimeZone()
        var reading = ClockReading(
            wall: Date(),
            uptime: currentUptime(),
            bootID: bootSession(),
            timeZone: TimeZone.current.identifier
        )
        // Asked after the zone was read. Whoever picks a zone by hand has turned this off before.
        reading.isTimeZoneAutomatic = isTimeZoneAutomatic()
        return reading
    }

    #if os(macOS)
    public static func current() -> ClockReading {
        current {
            // System Settings > General > Date & Time > Set time zone automatically using your current location.
            CFPreferencesCopyValue("Active" as CFString, "com.apple.timezone.auto" as CFString,
                                   kCFPreferencesAnyUser, kCFPreferencesCurrentHost) as? Bool ?? false
        }
    }
    #endif

    static func currentUptime() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    private static func bootSession() -> String {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return "" }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return "" }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }
}

/// The last trusted time, saved with the state so a restart cannot lose it.
public struct ClockAnchor: Codable, Sendable, Equatable {
    public var trusted: Date
    public var uptime: TimeInterval
    public var bootID: String
    /// False after a restart until a network time check confirms how long the device was off.
    public var isVerified: Bool
    /// The trusted time at which `isVerified` turned false.
    public var unverifiedSince: Date?
    /// The time zone schedules follow.
    public var timeZone: String
    /// A time zone the user picked, which schedules adopt after a day.
    public var newTimeZone: String?
    public var newTimeZoneSince: Date?
    /// Whether the system set the time zone at the last reading. Nil in state from before this was recorded.
    public var isTimeZoneAutomatic: Bool?
}

/// A clock and calendar a schedule can be read against.
public struct ScheduleContext: Sendable {
    public var now: Date
    public var calendar: Calendar

    public init(now: Date, calendar: Calendar) {
        self.now = now
        self.calendar = calendar
    }
}

/// How far trusted time was off between a restart and the network check that confirmed the time.
public struct ClockCorrection: Sendable {
    var since: Date
    var until: Date
    var seconds: TimeInterval

    /// Moves a time that counts from `start` if `start` was read from the uncertain clock.
    func shift(_ time: Date, from start: Date) -> Date {
        // Before the first run, only a start that is still to come proves that the clock was wrong.
        let isFromTheFuture = seconds < 0 && start > until.addingTimeInterval(seconds)
        return (start > since && start <= until) || isFromTheFuture ? time.addingTimeInterval(seconds) : time
    }
}

/// Keeps time from the uptime counter, so changing the system clock neither ends a block nor skips one.
///
/// When the clock or time zone is in doubt, a schedule starts if any reading says it should, and a
/// block ends only when trusted time reaches its end.
public enum TrustedClock {
    /// A system clock this far from trusted time was changed by someone.
    public static let tolerance: TimeInterval = 60
    public static let timeZoneDelay: TimeInterval = 86_400
    /// How fast trusted time may follow the system clock, to absorb hardware drift.
    private static let maximumDriftRate = 0.005
    private static let maximumNetworkCorrection: TimeInterval = 300

    /// Schedules follow a time zone the system found by itself at once. One the user picked counts after
    /// `timeZoneDelay`. With a longer Commitment it has to be that long, because moving a schedule by a few
    /// hours weakens it.
    public static func advance(_ anchor: ClockAnchor?, reading: ClockReading, network: Date? = nil,
                               timeZoneDelay: TimeInterval = TrustedClock.timeZoneDelay) -> ClockAnchor {
        guard let anchor else {
            return ClockAnchor(trusted: network ?? reading.wall, uptime: reading.uptime, bootID: reading.bootID, isVerified: network != nil,
                               unverifiedSince: network == nil ? reading.wall.addingTimeInterval(-1) : nil, timeZone: reading.timeZone,
                               isTimeZoneAutomatic: reading.isTimeZoneAutomatic)
        }
        var next = anchor
        next.isTimeZoneAutomatic = reading.isTimeZoneAutomatic
        next.uptime = reading.uptime
        next.bootID = reading.bootID
        let counted = Self.counted(from: anchor, to: reading)

        if isSameBoot(anchor, reading) {
            if let network, !anchor.isVerified || abs(network.timeIntervalSince(counted)) <= maximumNetworkCorrection {
                next.trusted = network
                next.isVerified = true
                next.unverifiedSince = nil
            } else {
                let gap = reading.wall.timeIntervalSince(counted)
                let limit = (reading.uptime - anchor.uptime) * maximumDriftRate
                next.trusted = abs(gap) > tolerance ? counted : counted.addingTimeInterval(min(max(gap, -limit), limit))
            }
        } else if let network {
            next.trusted = network
            next.isVerified = true
            next.unverifiedSince = nil
        } else {
            next.trusted = counted
            next.isVerified = false
            next.unverifiedSince = anchor.unverifiedSince ?? anchor.trusted
        }
        if let correction = Self.correction(from: anchor, to: next, reading: reading) {
            next.newTimeZoneSince = next.newTimeZoneSince.map { correction.shift($0, from: $0) }
        }

        let isNew = reading.timeZone != (next.newTimeZone ?? next.timeZone)
        // Both readings have to agree. Otherwise the user could pick a zone and then turn the setting on.
        let isFromSystem = isNew && reading.isTimeZoneAutomatic && anchor.isTimeZoneAutomatic == true
        if isFromSystem { next.timeZone = reading.timeZone }

        if reading.timeZone == next.timeZone {
            next.newTimeZone = nil
            next.newTimeZoneSince = nil
        } else if next.newTimeZone != reading.timeZone {
            next.newTimeZone = reading.timeZone
            next.newTimeZoneSince = next.trusted
        } else if let since = next.newTimeZoneSince, next.trusted.timeIntervalSince(since) >= timeZoneDelay {
            next.timeZone = reading.timeZone
            next.newTimeZone = nil
            next.newTimeZoneSince = nil
        }
        return next
    }

    private static func isSameBoot(_ anchor: ClockAnchor, _ reading: ClockReading) -> Bool {
        reading.bootID == anchor.bootID && reading.uptime >= anchor.uptime
    }

    /// The time by the uptime counter alone. After a restart, only the time since the boot is certain.
    private static func counted(from anchor: ClockAnchor, to reading: ClockReading) -> Date {
        anchor.trusted.addingTimeInterval(isSameBoot(anchor, reading) ? reading.uptime - anchor.uptime : reading.uptime)
    }

    static func correction(from anchor: ClockAnchor?, to next: ClockAnchor, reading: ClockReading) -> ClockCorrection? {
        guard let anchor, let since = anchor.unverifiedSince, next.isVerified else { return nil }
        let counted = Self.counted(from: anchor, to: reading)
        return ClockCorrection(since: since, until: counted, seconds: next.trusted.timeIntervalSince(counted))
    }

    public static func calendar(timeZone identifier: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        if let timeZone = TimeZone(identifier: identifier) { calendar.timeZone = timeZone }
        return calendar
    }

    /// Other readings of the time that can start a schedule. Empty when the clock and time zone are settled.
    public static func alternateContexts(_ anchor: ClockAnchor, reading: ClockReading) -> [ScheduleContext] {
        let systemCalendar = calendar(timeZone: reading.timeZone)
        var contexts: [ScheduleContext] = []
        if reading.timeZone != anchor.timeZone {
            contexts.append(ScheduleContext(now: anchor.trusted, calendar: systemCalendar))
        }
        if abs(reading.wall.timeIntervalSince(anchor.trusted)) > tolerance {
            contexts.append(ScheduleContext(now: reading.wall, calendar: systemCalendar))
        }
        return contexts
    }
}

extension WillpowerState {
    /// Moves trusted time forward and returns it. Blocks and waits that started while the time was
    /// uncertain keep their length when the network corrects it.
    public mutating func advanceClock(reading: ClockReading, network: Date? = nil) -> (now: Date, correction: ClockCorrection?) {
        let next = TrustedClock.advance(clock, reading: reading, network: network,
                                        timeZoneDelay: max(TrustedClock.timeZoneDelay, TimeInterval(commitmentDelay)))
        let correction = TrustedClock.correction(from: clock, to: next, reading: reading)
        if let correction { apply(correction) }
        clock = next
        clockOffset = next.trusted.timeIntervalSince(reading.wall)
        return (next.trusted, correction)
    }

    private mutating func apply(_ correction: ClockCorrection) {
        // A schedule starts its block again with the right end, so its blocks need no help.
        for index in activeBlocks.indices where activeBlocks[index].reason != .scheduleBasedTrigger {
            let start = activeBlocks[index].startedAt
            activeBlocks[index].startedAt = correction.shift(start, from: start)
            activeBlocks[index].expiresAt = activeBlocks[index].expiresAt.map { correction.shift($0, from: start) }
        }
        for index in pendingChanges.indices {
            let start = pendingChanges[index].requestedAt
            pendingChanges[index].requestedAt = correction.shift(start, from: start)
            pendingChanges[index].appliesAt = correction.shift(pendingChanges[index].appliesAt, from: start)
        }
        if let request = emergencyRequest {
            let start = request.requestedAt
            emergencyRequest = EmergencyRequest(blockId: request.blockId, requestedAt: correction.shift(start, from: start),
                                                opensAt: correction.shift(request.opensAt, from: start),
                                                closesAt: correction.shift(request.closesAt, from: start))
        }
        emergencyUnlocks = emergencyUnlocks.map { correction.shift($0, from: $0) }
    }
}

/// Reads the time from the `Date` header of an HTTPS response, which a local clock change cannot fake.
public actor NetworkClock {
    /// `SiteCatalog.neverBlocked` holds the first two. Blocking every source would leave a restarted Mac without the time.
    private static let sources = ["https://captive.apple.com/hotspot-detect.html", "https://www.gstatic.com/generate_204",
                                  "https://cp.cloudflare.com/generate_204"].compactMap(URL.init(string:))

    private var latest: (date: Date, uptime: TimeInterval)?
    private var lastAttempt: TimeInterval = -.infinity
    private var isFetching = false

    public init() {}

    /// Starts a check at most once a minute, or every six hours when nothing is in doubt.
    public func refresh(isUrgent: Bool) {
        let uptime = ClockReading.currentUptime()
        guard !isFetching, uptime - lastAttempt > (isUrgent ? 60 : 21_600) else { return }
        isFetching = true
        lastAttempt = uptime
        Task { await fetch() }
    }

    /// Asks now and waits for the answer.
    public func currentTime() async -> Date? {
        await fetch()
        return takeTime()
    }

    /// The most recent answer, moved forward to now. Each answer is handed out once.
    public func takeTime() -> Date? {
        defer { latest = nil }
        guard let latest else { return nil }
        return latest.date.addingTimeInterval(ClockReading.currentUptime() - latest.uptime)
    }

    private func fetch() async {
        defer { isFetching = false }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        for source in Self.sources {
            var request = URLRequest(url: source)
            request.httpMethod = "HEAD"
            guard let (_, response) = try? await session.data(for: request) as? (Data, HTTPURLResponse),
                  let date = Self.time(date: response.value(forHTTPHeaderField: "Date"), age: response.value(forHTTPHeaderField: "Age")) else { continue }
            latest = (date, ClockReading.currentUptime())
            return
        }
    }

    /// A cache answers with the date it stored the page and how many seconds ago that was.
    static func time(date: String?, age: String?) -> Date? {
        date.flatMap(parse)?.addingTimeInterval(age.flatMap(TimeInterval.init) ?? 0)
    }

    static func parse(_ header: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: header)
    }
}
