import Foundation

public struct EnforcementTargets: Sendable, Equatable {
    public let blockedDomains: Set<String>
    public let allowedDomains: Set<String>
    public let isAllowListActive: Bool
}

public enum DaemonCore {
    private static var log: DaemonLogger { DaemonLogger() }

    public static func apply(_ command: DaemonCommand, to state: inout WillpowerState, now: Date) -> Bool {
        var mutableState = state
        var configChanged = false
        switch command {
        case .activateBlocklist(let blocklistId, let trigger, let isLocked):
            guard mutableState.blocklists.contains(where: { $0.id == blocklistId }) else {
                log.warning("SKIPPED: activateBlocklist for non-existent blocklist \(blocklistId)")
                break
            }
            mutableState = activateBlocklist(
                blocklistId,
                trigger: trigger,
                isLocked: isLocked,
                state: mutableState,
                now: now
            )

        case .extendBlock(let blocklistId, let until):
            // Commands run before expired blocks are cleaned up in the daemon loop.
            if let index = mutableState.activeBlocks.firstIndex(where: { $0.blocklistId == blocklistId }),
               let expiresAt = mutableState.activeBlocks[index].expiresAt,
               until > expiresAt {
                mutableState.activeBlocks[index].expiresAt = until
                log.info("Extended block \(blocklistId) until \(until)")
            } else {
                log.warning("SKIPPED: extendBlock for \(blocklistId): no timed block in state or end is not later")
            }

        case .deactivateBlocklist(let blocklistId):
            mutableState = deactivateBlocklist(blocklistId, state: mutableState, now: now)

        case .updateBlocklists(let blocklists):
            mutableState.blocklists = blocklists
            mutableState.lastUpdated = now
            configChanged = true

            let validBlocklistIds = Set(blocklists.map { $0.id })
            mutableState.activeBlocks.removeAll { block in
                guard block.reason != .visitCountTrigger else { return false }
                return !validBlocklistIds.contains(block.blocklistId)
                    && (!block.isLocked || block.isExpired(at: now))
            }

            for (blockIdx, activeBlock) in mutableState.activeBlocks.enumerated() {
                if let updatedBlocklist = blocklists.first(where: { $0.id == activeBlock.blocklistId }) {
                    let currentDomains = Set(activeBlock.domains)
                    let updatedDomains = Set(updatedBlocklist.domains)
                    switch activeBlock.mode {
                    case .block:
                        mutableState.activeBlocks[blockIdx].domains += updatedBlocklist.domains.filter { !currentDomains.contains($0) }
                    case .allow:
                        mutableState.activeBlocks[blockIdx].domains = activeBlock.allowsAdditions
                            ? updatedBlocklist.domains
                            : activeBlock.domains.filter { updatedDomains.contains($0) }
                    }
                }
            }

        case .reportVisit(let patternId, let url):
            if let idx = mutableState.visitRecords.firstIndex(where: { $0.patternId == patternId }) {
                mutableState.visitRecords[idx].recordVisit(at: now)
                log.debug("Visit recorded for pattern \(patternId): count=\(mutableState.visitRecords[idx].visitCount)")
            } else {
                var patternString = url
                for trigger in mutableState.independentTriggers {
                    if let pattern = trigger.urlPatterns.first(where: { $0.id == patternId }) {
                        patternString = pattern.pattern
                        break
                    }
                }
                if patternString == url {
                    for blocklist in mutableState.blocklists {
                        for trigger in blocklist.triggers where trigger.type == .visitCount {
                            if let vc = trigger.visitCount,
                               let pattern = vc.urlPatterns.first(where: { $0.id == patternId }) {
                                patternString = pattern.pattern
                                break
                            }
                        }
                    }
                }
                var record = VisitRecord(patternId: patternId, pattern: patternString, lastVisitAt: now, firstVisitAt: now)
                record.recordVisit(at: now)
                mutableState.visitRecords.append(record)
                log.debug("New visit record created for pattern \(patternId)")
            }
            mutableState.lastUpdated = now

        case .updateIndependentTriggers(let triggers):
            mutableState.independentTriggers = triggers
            mutableState.lastUpdated = now
            configChanged = true
            log.info("Updated independent triggers: \(triggers.count) trigger(s)")

        case .deleteIndependentTrigger(let triggerId):
            let beforeCount = mutableState.independentTriggers.count
            mutableState.independentTriggers.removeAll { $0.id == triggerId }
            if beforeCount > mutableState.independentTriggers.count {
                log.info("Deleted independent trigger \(triggerId)")
                configChanged = true
            }
            mutableState.lastUpdated = now

        case .updateDailyResetTime(let hour, let minute):
            (mutableState.dailyResetHour, mutableState.dailyResetMinute) = WillpowerState.clampedResetTime(hour: hour, minute: minute)
            mutableState.lastUpdated = now
            configChanged = true
            log.info("Updated global daily reset time to \(mutableState.dailyResetHour):\(String(format: "%02d", mutableState.dailyResetMinute))")
        }
        state = mutableState
        return configChanged
    }

    public static func activateBlocklist(
        _ blocklistId: UUID,
        trigger: TriggerConfig?,
        isLocked: Bool,
        state: WillpowerState,
        now: Date
    ) -> WillpowerState {
        var mutableState = state

        guard let blocklistIdx = mutableState.blocklists.firstIndex(where: { $0.id == blocklistId }) else {
            log.warning("Blocklist not found: \(blocklistId)")
            return state
        }

        let blocklist = mutableState.blocklists[blocklistIdx]
        guard !blocklist.domains.isEmpty else { return state }

        if let existingBlock = mutableState.activeBlocks.first(where: { $0.blocklistId == blocklistId }),
           existingBlock.isLocked && !existingBlock.isExpired(at: now) {
            log.debug("Blocklist already has active locked block until \(existingBlock.expiresAt?.description ?? "indefinite")")
            return state
        }

        var expiresAt: Date?
        var reason: ActiveBlock.BlockReason = .manualActivation

        if let trigger {
            switch trigger.type {
            case .timeBased:
                if let timeBased = trigger.timeBased {
                    if let duration = timeBased.durationSeconds {
                        expiresAt = now.addingTimeInterval(TimeInterval(duration))
                    } else if let endTime = timeBased.endTime {
                        expiresAt = endTime
                    }
                }
                reason = .timeBasedTrigger

            case .scheduleBased:
                reason = .scheduleBasedTrigger

            case .visitCount:
                if let visitConfig = trigger.visitCount {
                    expiresAt = now.addingTimeInterval(TimeInterval(visitConfig.blockDurationSeconds))
                }
                reason = .visitCountTrigger
            }
        }

        if isLocked && expiresAt == nil {
            log.warning("SKIPPED: locked activation of \(blocklistId) has no end time")
            return state
        }

        let block = ActiveBlock(
            list: blocklist,
            reason: reason,
            startedAt: now,
            expiresAt: expiresAt,
            isLocked: isLocked
        )

        mutableState.activeBlocks.removeAll { $0.blocklistId == blocklistId }

        mutableState.activeBlocks.append(block)
        mutableState.blocklists[blocklistIdx].isActive = true
        mutableState.lastUpdated = now

        let modeLabel = blocklist.mode == .allow ? "allow list" : "blocklist"
        log.info("Activated \(modeLabel) '\(blocklist.name)' - locked: \(isLocked), expires: \(expiresAt?.description ?? "indefinite")")

        return mutableState
    }

    public static func deactivateBlocklist(_ blocklistId: UUID, state: WillpowerState, now: Date) -> WillpowerState {
        var mutableState = state

        if let block = mutableState.activeBlocks.first(where: { $0.blocklistId == blocklistId }),
           block.isLocked && !block.isExpired(at: now) {
            log.warning("REJECTED: Cannot deactivate locked blocklist until \(block.expiresAt?.description ?? "indefinite")")
            log.info("This is the 'willpower' in Willpower - blocks cannot be bypassed!")
            return state
        }

        mutableState.activeBlocks.removeAll { $0.blocklistId == blocklistId }

        if let idx = mutableState.blocklists.firstIndex(where: { $0.id == blocklistId }) {
            mutableState.blocklists[idx].isActive = false
            log.info("Deactivated blocklist '\(mutableState.blocklists[idx].name)'")
        }

        mutableState.lastUpdated = now
        return mutableState
    }

    public static func performDailyResets(state: WillpowerState, now: Date, calendar: Calendar) -> WillpowerState {
        var mutableState = state

        let (hour, minute) = WillpowerState.clampedResetTime(hour: state.dailyResetHour, minute: state.dailyResetMinute)

        guard let todayResetTime = calendar.date(
            bySettingHour: hour, minute: minute, second: 0, of: now
        ) else { return mutableState }

        guard now >= todayResetTime else { return mutableState }

        for trigger in mutableState.independentTriggers where trigger.isEnabled {
            for pattern in trigger.urlPatterns {
                guard let idx = mutableState.visitRecords.firstIndex(where: { $0.patternId == pattern.id }) else {
                    continue
                }

                if let lastReset = mutableState.visitRecords[idx].lastDailyResetDate,
                   lastReset >= todayResetTime {
                    continue
                }

                mutableState.visitRecords[idx].dailyReset(at: now)
                log.info("Daily reset for pattern '\(mutableState.visitRecords[idx].pattern)' (trigger '\(trigger.name)')")
            }
        }

        return mutableState
    }

    public static func evaluateTriggers(
        state: WillpowerState,
        triggerEvaluator: TriggerEvaluator,
        now: Date,
        calendar: Calendar
    ) -> WillpowerState {
        var mutableState = state

        mutableState = evaluateIndependentTriggers(state: mutableState, now: now)

        for (idx, blocklist) in mutableState.blocklists.enumerated() {
            guard !blocklist.domains.isEmpty else { continue }
            let hasScheduleTrigger = blocklist.triggers.contains { $0.type == .scheduleBased && $0.isEnabled }
            guard hasScheduleTrigger else { continue }

            if mutableState.activeBlocks.contains(where: { $0.blocklistId == blocklist.id && !$0.isExpired(at: now) }) {
                continue
            }

            for trigger in blocklist.triggers where trigger.type == .scheduleBased && trigger.isEnabled {
                let result = triggerEvaluator.evaluateTrigger(trigger, visitRecords: mutableState.visitRecords, now: now, calendar: calendar)

                if case .active(let expiresAt) = result {
                    log.info("Schedule window active for '\(blocklist.name)'")

                    var block = ActiveBlock(
                        list: blocklist,
                        reason: .scheduleBasedTrigger,
                        startedAt: now,
                        expiresAt: expiresAt,
                        isLocked: true
                    )
                    if let expiredScheduleIndex = mutableState.activeBlocks.firstIndex(where: {
                        $0.blocklistId == blocklist.id && $0.reason == .scheduleBasedTrigger && $0.isExpired(at: now)
                    }) {
                        block.id = mutableState.activeBlocks[expiredScheduleIndex].id
                        mutableState.activeBlocks[expiredScheduleIndex] = block
                    } else {
                        mutableState.activeBlocks.append(block)
                    }
                    mutableState.blocklists[idx].isActive = true
                    mutableState.lastUpdated = now
                    break
                }
            }
        }

        return mutableState
    }

    public static func evaluateIndependentTriggers(state: WillpowerState, now: Date) -> WillpowerState {
        var mutableState = state

        for trigger in mutableState.independentTriggers where trigger.isEnabled {
            var totalVisits = 0
            for pattern in trigger.urlPatterns {
                if let record = mutableState.visitRecords.first(where: { $0.patternId == pattern.id }) {
                    totalVisits += record.visitCount
                }
            }

            guard totalVisits >= trigger.maxVisits else { continue }

            for pattern in trigger.urlPatterns {
                if mutableState.activeBlocks.contains(where: { $0.blocklistId == pattern.id && !$0.isExpired(at: now) }) {
                    continue
                }

                let expiresAt = now.addingTimeInterval(TimeInterval(trigger.blockDurationSeconds))

                switch pattern.blockAction {
                case .blockDomain:
                    log.info("Visit threshold exceeded - blocking domain '\(pattern.associatedDomain)'")

                    let block = ActiveBlock(
                        blocklistId: pattern.id,
                        domains: [pattern.associatedDomain],
                        mode: .block,
                        startedAt: now,
                        expiresAt: expiresAt,
                        reason: .visitCountTrigger,
                        isLocked: true,
                        triggerId: trigger.id
                    )

                    mutableState.activeBlocks.append(block)
                    mutableState.lastUpdated = now

                case .activateBlocklist(let blocklistId):
                    if let blocklist = mutableState.blocklists.first(where: { $0.id == blocklistId }) {
                        guard !blocklist.domains.isEmpty else { continue }
                        let existingBlocklistBlock = mutableState.activeBlocks.first {
                            $0.blocklistId == blocklistId && !$0.isExpired(at: now)
                        }

                        if existingBlocklistBlock == nil {
                            log.info("Visit threshold exceeded - activating blocklist '\(blocklist.name)'")

                            let block = ActiveBlock(
                                list: blocklist,
                                reason: .visitCountTrigger,
                                startedAt: now,
                                expiresAt: expiresAt,
                                isLocked: true,
                                triggerId: trigger.id
                            )

                            mutableState.activeBlocks.append(block)

                            if let idx = mutableState.blocklists.firstIndex(where: { $0.id == blocklistId }) {
                                mutableState.blocklists[idx].isActive = true
                            }

                            mutableState.lastUpdated = now
                        }
                    } else {
                        log.warning("Blocklist \(blocklistId) not found for trigger activation")
                    }
                }
            }

            for pattern in trigger.urlPatterns {
                if let idx = mutableState.visitRecords.firstIndex(where: { $0.patternId == pattern.id }) {
                    mutableState.visitRecords[idx].reset(at: now)
                }
            }
        }

        return mutableState
    }

    public static func cleanupExpiredBlocks(state: WillpowerState, now: Date) -> WillpowerState {
        var mutableState = state
        let expiredBlocks = mutableState.activeBlocks.filter { $0.isExpired(at: now) }

        if !expiredBlocks.isEmpty {
            log.info("Cleaning up \(expiredBlocks.count) expired block(s)")

            for block in expiredBlocks {
                if let idx = mutableState.blocklists.firstIndex(where: { $0.id == block.blocklistId }) {
                    let hasOtherActiveBlock = mutableState.activeBlocks.contains {
                        $0.blocklistId == block.blocklistId && $0.id != block.id && !$0.isExpired(at: now)
                    }
                    if !hasOtherActiveBlock {
                        mutableState.blocklists[idx].isActive = false
                    }
                }
            }

            mutableState.activeBlocks.removeAll { $0.isExpired(at: now) }
            mutableState.lastUpdated = now
        }

        return mutableState
    }

    public static func enforcementTargets(for state: WillpowerState, now: Date) -> EnforcementTargets {
        var blockedDomains = Set<String>()
        for block in state.activeBlocks where !block.isExpired(at: now) && block.mode == .block {
            for domain in block.domains {
                if let host = DomainParser.hostName(domain) {
                    blockedDomains.insert(host)
                } else {
                    log.warning("Skipping domain that is not a plain host name")
                }
            }
        }
    
        var allowedDomains = Set<String>()
        let isAllowListActive = state.activeBlocks.contains { !$0.isExpired(at: now) && $0.mode == .allow }
        for block in state.activeBlocks where !block.isExpired(at: now) && block.mode == .allow {
            for domain in block.domains {
                if let host = DomainParser.hostName(domain) {
                    allowedDomains.insert(host)
                } else {
                    log.warning("Skipping domain that is not a plain host name")
                }
            }
        }
    
        allowedDomains.subtract(blockedDomains)
        return EnforcementTargets(blockedDomains: blockedDomains, allowedDomains: allowedDomains, isAllowListActive: isAllowListActive)
    }
}
