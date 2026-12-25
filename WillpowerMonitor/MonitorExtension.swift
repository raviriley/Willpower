import DeviceActivity
import Foundation
import WillpowerKit
import os

/// iOS runs this when a schedule starts or a block ends, whether or not the app is open.
final class MonitorExtension: DeviceActivityMonitor {
    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        run()
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        run()
    }

    /// iOS suspends the extension as soon as a callback returns, so this waits.
    private func networkTime() -> Date? {
        let answer = OSAllocatedUnfairLock<Date?>(initialState: nil)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let time = await NetworkClock().currentTime()
            answer.withLock { $0 = time }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 15)
        return answer.withLock { $0 }
    }

    private func run() {
        // iOS may call a moment early, when the schedule has not started by the clock yet.
        let untilMinute = 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
        if untilMinute < 3 { Thread.sleep(forTimeInterval: untilMinute + 0.1) }
        do {
            let data = try PhoneStore.update()
            PhoneEnforcer.enforce(data)
            guard data.state.clock?.isVerified != true, let time = networkTime() else { return }
            // The phone restarted, and trusted time misses however long it was off.
            PhoneEnforcer.enforce(try PhoneStore.update(network: time))
        } catch {
            // Settings stay as they are, so a block that runs keeps running.
            Logger(subsystem: WillpowerLogger.appSubsystem, category: "Monitor").error("Could not update: \(error.localizedDescription)")
        }
    }
}
