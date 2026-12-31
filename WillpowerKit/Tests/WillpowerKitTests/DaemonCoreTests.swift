import Foundation
import Testing
import WillpowerKit

struct DaemonCoreTests {
    @Test func daysKeptCountsWholeDays() {
        let made = Date(timeIntervalSince1970: 1_800_000_000)
        let list = BlocklistConfig(name: "Games", domains: [], createdAt: made)
        #expect(list.daysKept(at: made + 10 * 86_400 - 1) == 9)
        #expect(list.daysKept(at: made + 10 * 86_400) == 10)
        #expect(list.daysKept(at: made - 86_400) == 0)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    private func date(_ day: Int = 5, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: day, hour: hour, minute: minute))!
    }

    @Test(arguments: [BlocklistMode.block, .allow])
    func manualActivationRequiresDomains(mode: BlocklistMode) {
        let now = date(5, 12)
        for domains in [[], ["example.com"]] {
            let list = BlocklistConfig(name: "List", domains: domains, mode: mode)
            let state = DaemonCore.activateBlocklist(list.id, trigger: .timeBased(TimeBasedTrigger(durationSeconds: 600)), isLocked: true, state: WillpowerState(blocklists: [list]), now: now)
            #expect(state.activeBlocks.count == (domains.isEmpty ? 0 : 1))
            #expect(state.blocklists[0].isActive == !domains.isEmpty)
        }
    }

    @Test(arguments: [BlocklistMode.block, .allow])
    func scheduledActivationRequiresDomains(mode: BlocklistMode) {
        let now = date(5, 12)
        let window = ScheduleBasedTrigger.ScheduleWindow(startHour: 9, startMinute: 0, endHour: 17, endMinute: 0, weekdays: [2])
        for domains in [[], ["example.com"]] {
            let list = BlocklistConfig(name: "List", domains: domains, mode: mode, triggers: [.scheduleBased(ScheduleBasedTrigger(windows: [window]))])
            let state = DaemonCore.evaluateTriggers(state: WillpowerState(blocklists: [list]), triggerEvaluator: TriggerEvaluator(), now: now, calendar: calendar)
            #expect(state.activeBlocks.count == (domains.isEmpty ? 0 : 1))
            #expect(state.blocklists[0].isActive == !domains.isEmpty)
        }
    }

    @Test(arguments: [BlocklistMode.block, .allow])
    func visitActivationRequiresDomains(mode: BlocklistMode) {
        let now = date(5, 12)
        for domains in [[], ["example.com"]] {
            let list = BlocklistConfig(name: "List", domains: domains, mode: mode)
            let pattern = URLPattern(pattern: "video.com", associatedDomain: "video.com", blockAction: .activateBlocklist(blocklistId: list.id))
            let trigger = IndependentTrigger(name: "Visits", urlPatterns: [pattern], maxVisits: 1, blockDurationSeconds: 300)
            var initial = WillpowerState(blocklists: [list], independentTriggers: [trigger])
            _ = DaemonCore.apply(.reportVisit(patternId: pattern.id, url: pattern.pattern), to: &initial, now: now)
            let state = DaemonCore.evaluateIndependentTriggers(state: initial, now: now)
            #expect(state.activeBlocks.count == (domains.isEmpty ? 0 : 1))
            #expect(state.blocklists[0].isActive == !domains.isEmpty)
        }
    }

    @Test(arguments: [BlocklistMode.block, .allow])
    func emptyListDoesNotReplaceRunningBlock(mode: BlocklistMode) {
        let now = date(5, 12)
        var list = BlocklistConfig(name: "List", domains: ["example.com"], mode: mode)
        let block = ActiveBlock(list: list, reason: .manualActivation, startedAt: now, expiresAt: nil, isLocked: true)
        list.domains = []
        let initial = WillpowerState(blocklists: [list], activeBlocks: [block])
        let manual = DaemonCore.activateBlocklist(list.id, trigger: nil, isLocked: false, state: initial, now: now)
        let evaluated = DaemonCore.evaluateTriggers(state: initial, triggerEvaluator: TriggerEvaluator(), now: now, calendar: calendar)
        #expect(manual.activeBlocks == [block])
        #expect(evaluated.activeBlocks == [block])
    }

    @Test func extensionPreservesLockedBlock() {
        let now = date(5, 12)
        var list = BlocklistConfig(name: "List", domains: ["original.com"])
        let block = ActiveBlock(list: list, reason: .timeBasedTrigger, startedAt: now.addingTimeInterval(-60), expiresAt: now.addingTimeInterval(600), isLocked: true)
        list.domains = ["changed.com"]
        var state = WillpowerState(blocklists: [list], activeBlocks: [block])
        let until = now.addingTimeInterval(86400 * 3)

        #expect(!DaemonCore.apply(.extendBlock(blocklistId: list.id, until: until), to: &state, now: now))
        var expected = block
        expected.expiresAt = until
        #expect(state.activeBlocks == [expected])
        #expect(state.activeBlocks[0].domains == ["original.com"])
        #expect(!DaemonCore.apply(.extendBlock(blocklistId: list.id, until: now.addingTimeInterval(300)), to: &state, now: now))
        #expect(state.activeBlocks == [expected])
    }

    @Test func extensionRequiresTimedBlockStillInState() {
        let now = date(5, 12)
        let list = BlocklistConfig(name: "List", domains: ["example.com"])
        let until = now.addingTimeInterval(3600)
        for block: ActiveBlock? in [nil,
                                   ActiveBlock(list: list, reason: .manualActivation, startedAt: now, expiresAt: nil, isLocked: false)] {
            var state = WillpowerState(blocklists: [list], activeBlocks: block.map { [$0] } ?? [])
            #expect(!DaemonCore.apply(.extendBlock(blocklistId: list.id, until: until), to: &state, now: now))
            #expect(state.activeBlocks == (block.map { [$0] } ?? []))
        }

        let expired = ActiveBlock(list: list, reason: .manualActivation, startedAt: now.addingTimeInterval(-1200), expiresAt: now.addingTimeInterval(-1), isLocked: true)
        var state = WillpowerState(blocklists: [list], activeBlocks: [expired])
        #expect(!DaemonCore.apply(.extendBlock(blocklistId: list.id, until: until), to: &state, now: now))
        var expected = expired
        expected.expiresAt = until
        #expect(state.activeBlocks == [expected])
    }

    @Test func activationAndLockedDeactivation() {
        let now = date(5, 12)
        let list = BlocklistConfig(name: "Allowed", domains: ["example.com"], mode: .allow)
        let trigger = TriggerConfig.timeBased(TimeBasedTrigger(durationSeconds: 600))
        var state = WillpowerState(blocklists: [list])

        #expect(!DaemonCore.apply(.activateBlocklist(blocklistId: UUID(), trigger: trigger, isLocked: true), to: &state, now: now))
        #expect(state.activeBlocks.isEmpty)
        #expect(!DaemonCore.apply(.activateBlocklist(blocklistId: list.id, trigger: trigger, isLocked: true), to: &state, now: now))
        #expect(state.activeBlocks.count == 1)
        #expect(state.activeBlocks[0].mode == .allow)
        #expect(state.activeBlocks[0].expiresAt == now.addingTimeInterval(600))
        #expect(state.activeBlocks[0].isLocked)
        #expect(state.blocklists[0].isActive)

        let originalId = state.activeBlocks[0].id
        _ = DaemonCore.apply(.activateBlocklist(blocklistId: list.id, trigger: nil, isLocked: false), to: &state, now: now)
        #expect(state.activeBlocks[0].id == originalId)
        _ = DaemonCore.apply(.deactivateBlocklist(blocklistId: list.id), to: &state, now: now)
        #expect(state.activeBlocks[0].id == originalId)
        #expect(state.blocklists[0].isActive)

        state.activeBlocks[0].isLocked = false
        _ = DaemonCore.apply(.deactivateBlocklist(blocklistId: list.id), to: &state, now: now)
        #expect(state.activeBlocks.isEmpty)
        #expect(!state.blocklists[0].isActive)
    }

    @Test func lockedActivationNeedsAnEndTime() {
        let now = date(5, 12)
        let list = BlocklistConfig(name: "List", domains: ["example.com"])
        for trigger: TriggerConfig? in [nil, .timeBased(TimeBasedTrigger(durationSeconds: nil, endTime: nil))] {
            var state = WillpowerState(blocklists: [list])
            _ = DaemonCore.apply(.activateBlocklist(blocklistId: list.id, trigger: trigger, isLocked: true), to: &state, now: now)
            #expect(state.activeBlocks.isEmpty)
            _ = DaemonCore.apply(.activateBlocklist(blocklistId: list.id, trigger: trigger, isLocked: false), to: &state, now: now)
            #expect(state.activeBlocks.map(\.isLocked) == [false])
        }
    }

    @Test func blocklistUpdatePreservesActiveDomainsAndVisitBlocks() {
        let now = date(5, 12)
        let kept = BlocklistConfig(name: "Keep", domains: ["old.com", "removed.com"])
        let deleted = BlocklistConfig(name: "Delete", domains: ["gone.com"])
        let patternId = UUID()
        let keepBlock = ActiveBlock(blocklistId: kept.id, domains: kept.domains, mode: .block, expiresAt: nil, reason: .manualActivation)
        let deletedBlock = ActiveBlock(blocklistId: deleted.id, domains: deleted.domains, mode: .block, expiresAt: nil, reason: .manualActivation)
        let visitBlock = ActiveBlock(blocklistId: patternId, domains: ["visit.com"], mode: .block, expiresAt: nil, reason: .visitCountTrigger)
        var state = WillpowerState(blocklists: [kept, deleted], activeBlocks: [keepBlock, deletedBlock, visitBlock])

        var updated = kept
        updated.domains = ["old.com", "new.com"]
        #expect(DaemonCore.apply(.updateBlocklists([updated]), to: &state, now: now))
        #expect(state.blocklists.map(\.id) == [kept.id])
        #expect(state.activeBlocks.count == 3)
        #expect(state.activeBlocks.contains(deletedBlock))
        #expect(state.activeBlocks.contains { $0.id == visitBlock.id })
        #expect(Set(state.activeBlocks.first { $0.id == keepBlock.id }!.domains) == ["old.com", "removed.com", "new.com"])
    }

    @Test func emptyListUpdateKeepsOnlyLockedUnexpiredAndVisitBlocks() {
        let now = date(5, 12)
        let list = BlocklistConfig(name: "Deleted", domains: ["blocked.com"])
        let locked = ActiveBlock(list: list, reason: .manualActivation, startedAt: now, expiresAt: now.addingTimeInterval(60), isLocked: true)
        let indefinite = ActiveBlock(list: list, reason: .scheduleBasedTrigger, startedAt: now, expiresAt: nil, isLocked: true)
        let unlocked = ActiveBlock(list: list, reason: .manualActivation, startedAt: now, expiresAt: nil, isLocked: false)
        let expired = ActiveBlock(list: list, reason: .manualActivation, startedAt: now, expiresAt: now, isLocked: true)
        let visit = ActiveBlock(blocklistId: UUID(), domains: ["video.com"], mode: .block, expiresAt: now, reason: .visitCountTrigger, isLocked: false)
        var state = WillpowerState(blocklists: [list], activeBlocks: [locked, indefinite, unlocked, expired, visit])
        #expect(DaemonCore.apply(.updateBlocklists([]), to: &state, now: now))
        #expect(state.blocklists.isEmpty)
        #expect(state.activeBlocks == [locked, indefinite, visit])
    }

    @Test func emptyIndependentTriggerUpdateClearsConfiguration() {
        let trigger = IndependentTrigger(name: "Deleted", urlPatterns: [], maxVisits: 2, blockDurationSeconds: 60)
        var state = WillpowerState(independentTriggers: [trigger])
        #expect(DaemonCore.apply(.updateIndependentTriggers([]), to: &state, now: date(5, 12)))
        #expect(state.independentTriggers.isEmpty)
    }

    @Test func visitReportsUsePatternAndIncrementExistingRecord() {
        let now = date(5, 12)
        let pattern = URLPattern(pattern: "example.com/shorts", associatedDomain: "example.com")
        let trigger = IndependentTrigger(name: "Videos", urlPatterns: [pattern], maxVisits: 3, blockDurationSeconds: 60)
        var state = WillpowerState(independentTriggers: [trigger])
        #expect(!DaemonCore.apply(.reportVisit(patternId: pattern.id, url: "https://example.com/shorts/1"), to: &state, now: now))
        #expect(state.visitRecords.count == 1)
        #expect(state.visitRecords[0].pattern == "example.com/shorts")
        #expect(state.visitRecords[0].visitCount == 1)
        #expect(state.visitRecords[0].lastVisitAt == now)
        let later = now.addingTimeInterval(5)
        _ = DaemonCore.apply(.reportVisit(patternId: pattern.id, url: "another"), to: &state, now: later)
        #expect(state.visitRecords.count == 1)
        #expect(state.visitRecords[0].visitCount == 2)
        #expect(state.visitRecords[0].lastVisitAt == later)
    }

    @Test func dailyResetOccursOnceAfterConfiguredTime() {
        let pattern = URLPattern(pattern: "news.com", associatedDomain: "news.com")
        let trigger = IndependentTrigger(name: "News", urlPatterns: [pattern], maxVisits: 3, blockDurationSeconds: 60)
        let record = VisitRecord(patternId: pattern.id, pattern: pattern.pattern, visitCount: 2, lastVisitAt: date(5, 4), firstVisitAt: date(5, 4))
        let initial = WillpowerState(independentTriggers: [trigger], visitRecords: [record], dailyResetHour: 5)
        let before = DaemonCore.performDailyResets(state: initial, now: date(5, 4, 59), calendar: calendar)
        #expect(before.visitRecords[0].visitCount == 2)
        #expect(before.visitRecords[0].lastDailyResetDate == nil)
        var after = DaemonCore.performDailyResets(state: before, now: date(5, 5), calendar: calendar)
        #expect(after.visitRecords[0].visitCount == 0)
        #expect(after.visitRecords[0].lastDailyResetDate == date(5, 5))
        after.visitRecords[0].recordVisit(at: date(5, 6))
        let twice = DaemonCore.performDailyResets(state: after, now: date(5, 7), calendar: calendar)
        #expect(twice.visitRecords[0].visitCount == 1)
        #expect(twice.visitRecords[0].lastDailyResetDate == date(5, 5))
    }

    @Test func scheduleWindowCreatesOneLockedBlockAndSkipsOutside() {
        let window = ScheduleBasedTrigger.ScheduleWindow(startHour: 9, startMinute: 0, endHour: 17, endMinute: 0, weekdays: [2])
        let list = BlocklistConfig(name: "Work", domains: ["social.com"], triggers: [.scheduleBased(ScheduleBasedTrigger(windows: [window]))])
        let evaluator = TriggerEvaluator()
        let initial = WillpowerState(blocklists: [list])
        #expect(DaemonCore.evaluateTriggers(state: initial, triggerEvaluator: evaluator, now: date(5, 8), calendar: calendar).activeBlocks.isEmpty)
        let active = DaemonCore.evaluateTriggers(state: initial, triggerEvaluator: evaluator, now: date(5, 10), calendar: calendar)
        #expect(active.activeBlocks.count == 1)
        #expect(active.activeBlocks[0].isLocked)
        #expect(active.activeBlocks[0].reason == .scheduleBasedTrigger)
        #expect(active.activeBlocks[0].expiresAt == date(5, 17))
        let again = DaemonCore.evaluateTriggers(state: active, triggerEvaluator: evaluator, now: date(5, 11), calendar: calendar)
        #expect(again.activeBlocks.map(\.id) == active.activeBlocks.map(\.id))
        #expect(DaemonCore.evaluateTriggers(state: initial, triggerEvaluator: evaluator, now: date(5, 18), calendar: calendar).activeBlocks.isEmpty)
    }

    @Test func schedulesHandoffWithoutUnblocking() {
        for nextStart in [11, 12] {
            let morning = ScheduleBasedTrigger.ScheduleWindow(startHour: 9, startMinute: 0, endHour: 12, endMinute: 0, weekdays: [2])
            let afternoon = ScheduleBasedTrigger.ScheduleWindow(startHour: nextStart, startMinute: 0, endHour: 17, endMinute: 0, weekdays: [2])
            let list = BlocklistConfig(name: "Work", domains: ["social.com"], triggers: [
                .scheduleBased(ScheduleBasedTrigger(windows: [morning])),
                .scheduleBased(ScheduleBasedTrigger(windows: [afternoon]))
            ])
            let evaluator = TriggerEvaluator()
            var state = WillpowerState(blocklists: [list])

            for now in [date(5, 11, 59).addingTimeInterval(58), date(5, 12).addingTimeInterval(3), date(5, 12).addingTimeInterval(8)] {
                let previous = state.activeBlocks
                state = DaemonCore.evaluateTriggers(state: state, triggerEvaluator: evaluator, now: now, calendar: calendar)
                state = DaemonCore.cleanupExpiredBlocks(state: state, now: now)
                let expectedDomains: Set<String> = now < date(5, 12) ? ["social.com"] : ["social.com", "new.com"]
                #expect(DaemonCore.enforcementTargets(for: state, now: now).blockedDomains == expectedDomains)
                #expect(state.activeBlocks.count == 1)
                #expect(state.activeBlocks.first?.expiresAt == (now < date(5, 12) ? date(5, 12) : date(5, 17)))
                if now < date(5, 12) {
                    state.blocklists[0].domains.append("new.com")
                } else {
                    #expect(state.activeBlocks.first?.id == previous.first?.id)
                    #expect(BlockTransitions.changes(from: previous, to: state.activeBlocks, now: now).isEmpty)
                }
            }
        }

        let morning = ScheduleBasedTrigger.ScheduleWindow(startHour: 9, startMinute: 0, endHour: 12, endMinute: 0, weekdays: [2])
        let afternoon = ScheduleBasedTrigger.ScheduleWindow(startHour: 12, startMinute: 0, endHour: 17, endMinute: 0, weekdays: [2])
        let list = BlocklistConfig(name: "Work", domains: ["social.com"], triggers: [
            .scheduleBased(ScheduleBasedTrigger(windows: [morning, afternoon]))
        ])
        let pattern = URLPattern(pattern: "social.com", associatedDomain: "social.com", blockAction: .activateBlocklist(blocklistId: list.id))
        let visit = IndependentTrigger(name: "Visits", urlPatterns: [pattern], maxVisits: 1, blockDurationSeconds: 600)
        let before = date(5, 11, 59).addingTimeInterval(58)
        let now = date(5, 12).addingTimeInterval(3)
        let record = VisitRecord(patternId: pattern.id, pattern: pattern.pattern, visitCount: 1, lastVisitAt: now, firstVisitAt: now)
        let evaluator = TriggerEvaluator()
        var state = DaemonCore.evaluateTriggers(state: WillpowerState(blocklists: [list], independentTriggers: [visit]), triggerEvaluator: evaluator, now: before, calendar: calendar)
        state.visitRecords = [record]
        state = DaemonCore.evaluateTriggers(state: state, triggerEvaluator: evaluator, now: now, calendar: calendar)
        state = DaemonCore.cleanupExpiredBlocks(state: state, now: now)
        #expect(state.activeBlocks.count == 1)
        #expect(state.activeBlocks.first?.reason == .visitCountTrigger)
        #expect(DaemonCore.enforcementTargets(for: state, now: now).blockedDomains == ["social.com"])
    }

    @Test func overnightScheduleSpansEveningAndNextMorning() {
        let window = ScheduleBasedTrigger.ScheduleWindow(startHour: 22, startMinute: 0, endHour: 6, endMinute: 0, weekdays: [2])
        let list = BlocklistConfig(name: "Night", domains: ["late.com"], triggers: [.scheduleBased(ScheduleBasedTrigger(windows: [window]))])
        let initial = WillpowerState(blocklists: [list])
        let evaluator = TriggerEvaluator()
        let evening = DaemonCore.evaluateTriggers(state: initial, triggerEvaluator: evaluator, now: date(5, 23), calendar: calendar)
        let morning = DaemonCore.evaluateTriggers(state: initial, triggerEvaluator: evaluator, now: date(6, 5), calendar: calendar)
        #expect(evening.activeBlocks.count == 1)
        #expect(morning.activeBlocks.count == 1)
        #expect(evening.activeBlocks[0].expiresAt == date(6, 6))
        #expect(morning.activeBlocks[0].expiresAt == date(6, 6))
        #expect(DaemonCore.evaluateTriggers(state: initial, triggerEvaluator: evaluator, now: date(6, 7), calendar: calendar).activeBlocks.isEmpty)
    }

    @Test func visitBlocksRecordTheirOriginatingTrigger() throws {
        let now = date(5, 12)
        let list = BlocklistConfig(name: "Allowed", domains: ["safe.com"], mode: .allow)
        let domain = URLPattern(pattern: "video.com", associatedDomain: "video.com")
        let activation = URLPattern(pattern: "news.com", associatedDomain: "news.com", blockAction: .activateBlocklist(blocklistId: list.id))
        let trigger = IndependentTrigger(name: "Visits", urlPatterns: [domain, activation], maxVisits: 1, blockDurationSeconds: 300)
        var state = WillpowerState(blocklists: [list], independentTriggers: [trigger])
        _ = DaemonCore.apply(.reportVisit(patternId: domain.id, url: domain.pattern), to: &state, now: now)
        state = DaemonCore.evaluateIndependentTriggers(state: state, now: now)
        #expect(state.activeBlocks.count == 2)
        for block in state.activeBlocks {
            let data = try JSONEncoder().encode(block)
            let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(json["triggerId"] as? String == trigger.id.uuidString)
            #expect(try JSONDecoder().decode(ActiveBlock.self, from: data) == block)
            var legacy = json
            legacy.removeValue(forKey: "triggerId")
            let legacyBlock = try JSONDecoder().decode(ActiveBlock.self, from: JSONSerialization.data(withJSONObject: legacy))
            #expect(legacyBlock.triggerId == nil)
        }
    }

    @Test func blocksOfOneTriggerShowAsOneWhileTheyEndTogether() throws {
        let now = date(5, 12)
        let patterns = ["x.com", "reddit.com"].map { URLPattern(pattern: $0, associatedDomain: $0) }
        let news = URLPattern(pattern: "news.com", associatedDomain: "news.com")
        let list = BlocklistConfig(name: "Work", domains: ["work.com"])
        var state = WillpowerState(blocklists: [list], independentTriggers: [
            IndependentTrigger(name: "Social", urlPatterns: patterns, maxVisits: 1, blockDurationSeconds: 300),
            IndependentTrigger(name: "News", urlPatterns: [news], maxVisits: 1, blockDurationSeconds: 300)
        ])
        _ = DaemonCore.apply(.activateBlocklist(blocklistId: list.id, trigger: nil, isLocked: false, isLocalOnly: nil), to: &state, now: now)
        for pattern in [patterns[0], news] {
            _ = DaemonCore.apply(.reportVisit(patternId: pattern.id, url: pattern.pattern), to: &state, now: now)
        }
        state = DaemonCore.evaluateIndependentTriggers(state: state, now: now)
        #expect(ActiveBlock.grouped(state.activeBlocks).map { $0.flatMap(\.domains) } == [["work.com"], ["x.com", "reddit.com"], ["news.com"]])

        // One countdown cannot stand for two ends.
        let reddit = try #require(state.activeBlocks.firstIndex { $0.domains == ["reddit.com"] })
        state.activeBlocks[reddit].expiresAt = now + 600
        #expect(ActiveBlock.grouped(state.activeBlocks).map { $0.flatMap(\.domains) } == [["work.com"], ["x.com"], ["reddit.com"], ["news.com"]])
    }

    @Test func visitThresholdKeepsActivatedAllowlistMode() throws {
        let now = date(5, 12)
        let list = BlocklistConfig(name: "Allowed", domains: ["safe.com"], mode: .allow)
        let pattern = URLPattern(pattern: "video.com", associatedDomain: "video.com", blockAction: .activateBlocklist(blocklistId: list.id))
        let trigger = IndependentTrigger(name: "Video", urlPatterns: [pattern], maxVisits: 2, blockDurationSeconds: 300)
        var state = WillpowerState(blocklists: [list], independentTriggers: [trigger])
        for _ in 0..<2 {
            _ = DaemonCore.apply(.reportVisit(patternId: pattern.id, url: pattern.pattern), to: &state, now: now)
        }
        state = DaemonCore.evaluateIndependentTriggers(state: state, now: now)
        let block = try #require(state.activeBlocks.first)
        #expect(block.blocklistId == list.id)
        #expect(block.domains == list.domains)
        #expect(block.mode == .allow)
    }

    @Test func visitThresholdBlocksPatternDomainAndResetsCount() {
        let now = date(5, 12)
        let pattern = URLPattern(pattern: "video.com/shorts", associatedDomain: "video.com")
        let trigger = IndependentTrigger(name: "Video", urlPatterns: [pattern], maxVisits: 2, blockDurationSeconds: 300)
        let record = VisitRecord(patternId: pattern.id, pattern: pattern.pattern, visitCount: 2, lastVisitAt: now, firstVisitAt: now)
        let initial = WillpowerState(independentTriggers: [trigger], visitRecords: [record])
        let state = DaemonCore.evaluateIndependentTriggers(state: initial, now: now)
        #expect(state.activeBlocks.count == 1)
        #expect(state.activeBlocks[0].blocklistId == pattern.id)
        #expect(state.activeBlocks[0].domains == ["video.com"])
        #expect(state.activeBlocks[0].expiresAt == now.addingTimeInterval(300))
        #expect(state.visitRecords[0].visitCount == 0)
    }

    @Test func expiredBlocksAreRemovedAndListBecomesInactive() {
        let now = date(5, 12)
        let list = BlocklistConfig(name: "Expired", domains: ["example.com"], isActive: true)
        let expired = ActiveBlock(blocklistId: list.id, domains: list.domains, mode: .block, expiresAt: now, reason: .manualActivation)
        let initial = WillpowerState(blocklists: [list], activeBlocks: [expired])
        let state = DaemonCore.cleanupExpiredBlocks(state: initial, now: now)
        #expect(state.activeBlocks.isEmpty)
        #expect(!state.blocklists[0].isActive)
        #expect(state.lastUpdated == now)
    }

    @Test func enforcementTargetsLowercaseAndBlockWins() {
        let now = date(5, 12)
        let blocked = ActiveBlock(blocklistId: UUID(), domains: ["EXAMPLE.com", "News.COM"], mode: .block, expiresAt: nil, reason: .manualActivation)
        let allowed = ActiveBlock(blocklistId: UUID(), domains: ["Example.COM", "Safe.COM"], mode: .allow, expiresAt: nil, reason: .manualActivation)
        let expired = ActiveBlock(blocklistId: UUID(), domains: ["OLD.COM"], mode: .allow, expiresAt: now, reason: .manualActivation)
        let targets = DaemonCore.enforcementTargets(for: WillpowerState(activeBlocks: [blocked, allowed, expired]), now: now)
        #expect(targets.blockedDomains == ["example.com", "news.com"])
        #expect(targets.allowedDomains == ["safe.com"])
        #expect(targets.isAllowListActive)
        let expiredOnly = DaemonCore.enforcementTargets(for: WillpowerState(activeBlocks: [expired]), now: now)
        #expect(!expiredOnly.isAllowListActive)
    }

    @Test(arguments: [false, true])
    func allowlistsAddUp(isLocked: Bool) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let blocks = ["a.com", "b.com"].map {
            ActiveBlock(list: BlocklistConfig(name: $0, domains: [$0], mode: .allow), reason: .timeBasedTrigger,
                        startedAt: now, expiresAt: now.addingTimeInterval(60), isLocked: isLocked)
        }
        let targets = DaemonCore.enforcementTargets(for: WillpowerState(activeBlocks: blocks), now: now)
        #expect(targets.isAllowListActive)
        #expect(targets.allowedDomains == ["a.com", "b.com"])
    }

    @Test func emptiedAllowlistKeepsBlockingUntilItExpires() {
        let start = date(5, 12)
        let list = BlocklistConfig(name: "Focus", domains: ["docs.com"], mode: .allow)
        var state = WillpowerState(blocklists: [list])
        _ = DaemonCore.apply(.activateBlocklist(blocklistId: list.id, trigger: .timeBased(TimeBasedTrigger(durationSeconds: 600)), isLocked: true), to: &state, now: start)
        var emptied = list
        emptied.domains = []
        _ = DaemonCore.apply(.updateBlocklists([emptied]), to: &state, now: start)

        let during = DaemonCore.enforcementTargets(for: state, now: start)
        let after = DaemonCore.enforcementTargets(for: state, now: start.addingTimeInterval(600))

        #expect(during.isAllowListActive)
        #expect(during.allowedDomains.isEmpty)
        #expect(!after.isAllowListActive)
        #expect(during != after)
    }
}

private struct LegacyBlocklist: Decodable {
    let id: UUID
    let name: String
    let domains: [String]
    let mode: BlocklistMode?
    let triggers: [TriggerConfig]
    let isActive: Bool
    let createdAt: Date
    let updatedAt: Date
}

private struct LegacyActiveBlock: Decodable {
    let id: UUID
    let blocklistId: UUID
    let domains: [String]
    let mode: BlocklistMode?
    let startedAt: Date
    let expiresAt: Date?
    let reason: ActiveBlock.BlockReason
    let isLocked: Bool
}

extension DaemonCoreTests {
    private func jsonObject<T: Encodable>(_ value: T) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    private func listWithAdditions(_ allowed: Bool, mode: BlocklistMode) throws -> BlocklistConfig {
        var json = try jsonObject(BlocklistConfig(name: "List", domains: ["kept.com", "removed.com"], mode: mode))
        json["allowsAdditionsDuringBlock"] = allowed
        return try JSONDecoder().decode(BlocklistConfig.self, from: JSONSerialization.data(withJSONObject: json))
    }

    @Test(arguments: [BlocklistMode.block, .allow], [true, false])
    func domainUpdatesFollowActivationSnapshot(mode: BlocklistMode, allowsAdditions: Bool) throws {
        let now = date(5, 12)
        var list = try listWithAdditions(allowsAdditions, mode: mode)
        var state = WillpowerState(blocklists: [list])
        _ = DaemonCore.apply(.activateBlocklist(blocklistId: list.id, trigger: .timeBased(TimeBasedTrigger(durationSeconds: 600)), isLocked: true), to: &state, now: now)
        let original = try #require(state.activeBlocks.first)
        #expect(try jsonObject(original)["allowsAdditions"] as? Bool == allowsAdditions)

        var json = try jsonObject(list)
        json["allowsAdditionsDuringBlock"] = !allowsAdditions
        list = try JSONDecoder().decode(BlocklistConfig.self, from: JSONSerialization.data(withJSONObject: json))
        list.domains = ["kept.com", "added.com"]
        list.mode = mode == .block ? .allow : .block
        _ = DaemonCore.apply(.updateBlocklists([list]), to: &state, now: now)
        let block = try #require(state.activeBlocks.first)
        let expected: Set<String> = mode == .block
            ? ["kept.com", "removed.com", "added.com"]
            : (allowsAdditions ? ["kept.com", "added.com"] : ["kept.com"])
        // Turning additions off counts at once. Turning them on waits for the next block.
        let allowsMore = mode == .block && allowsAdditions
        #expect(Set(block.domains) == expected)
        #expect(block.mode == mode)
        #expect(block.id == original.id)
        #expect(try jsonObject(block)["allowsAdditions"] as? Bool == allowsMore)
    }

    @Test func additionsSettingIsCopiedForScheduleAndVisitActivation() throws {
        let now = date(5, 12)
        var list = try listWithAdditions(false, mode: .allow)
        let window = ScheduleBasedTrigger.ScheduleWindow(startHour: 9, startMinute: 0, endHour: 17, endMinute: 0, weekdays: [2])
        list.triggers = [.scheduleBased(ScheduleBasedTrigger(windows: [window]))]
        let scheduled = DaemonCore.evaluateTriggers(state: WillpowerState(blocklists: [list]), triggerEvaluator: TriggerEvaluator(), now: now, calendar: calendar)
        #expect(try jsonObject(#require(scheduled.activeBlocks.first))["allowsAdditions"] as? Bool == false)
        let pattern = URLPattern(pattern: "video.com", associatedDomain: "video.com", blockAction: .activateBlocklist(blocklistId: list.id))
        let trigger = IndependentTrigger(name: "Video", urlPatterns: [pattern], maxVisits: 1, blockDurationSeconds: 60)
        let record = VisitRecord(patternId: pattern.id, pattern: pattern.pattern, visitCount: 1)
        let visited = DaemonCore.evaluateIndependentTriggers(state: WillpowerState(blocklists: [list], independentTriggers: [trigger], visitRecords: [record]), now: now)
        #expect(try jsonObject(#require(visited.activeBlocks.first))["allowsAdditions"] as? Bool == false)
    }

    @Test func additionsDefaultsAndLegacyJSONCompatibility() throws {
        let legacyJSON = Data("""
        {"id":"00000000-0000-0000-0000-000000000001","name":"Legacy","domains":["safe.com"],"triggers":[],"isActive":false,"createdAt":0,"updatedAt":0}
        """.utf8)
        let list = try JSONDecoder().decode(BlocklistConfig.self, from: legacyJSON)
        #expect(list.mode == .block)
        #expect(try jsonObject(list)["allowsAdditionsDuringBlock"] as? Bool == true)
        #expect(try jsonObject(BlocklistConfig(name: "Default", domains: []))["allowsAdditionsDuringBlock"] as? Bool == true)
        var blockJSON = try jsonObject(ActiveBlock(list: list, reason: .manualActivation, startedAt: date(5, 12), expiresAt: nil, isLocked: true))
        blockJSON.removeValue(forKey: "allowsAdditions")
        let block = try JSONDecoder().decode(ActiveBlock.self, from: JSONSerialization.data(withJSONObject: blockJSON))
        #expect(try jsonObject(block)["allowsAdditions"] as? Bool == true)

        let configured = try listWithAdditions(false, mode: .allow)
        let encodedList = try JSONEncoder().encode(configured)
        #expect(try jsonObject(configured)["allowsAdditionsDuringBlock"] as? Bool == false)
        let legacyList = try JSONDecoder().decode(LegacyBlocklist.self, from: encodedList)
        #expect(legacyList.id == configured.id)
        #expect(legacyList.mode == .allow)
        #expect(legacyList.domains == configured.domains)
        let active = ActiveBlock(list: configured, reason: .manualActivation, startedAt: date(5, 12), expiresAt: nil, isLocked: true)
        let legacyBlock = try JSONDecoder().decode(LegacyActiveBlock.self, from: JSONEncoder().encode(active))
        #expect(legacyBlock.blocklistId == configured.id)
        #expect(legacyBlock.mode == .allow)
        #expect(legacyBlock.domains == configured.domains)
    }
}
