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
            // VALIDATE: Only activate if blocklist exists in current state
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

        case .deactivateBlocklist(let blocklistId):
            mutableState = deactivateBlocklist(blocklistId, state: mutableState, now: now)

        case .updateBlocklists(let blocklists):
            mutableState.blocklists = blocklists
            mutableState.lastUpdated = now
            configChanged = true  // Blocklists modified - backup needed

            // Clean up orphaned active blocks (blocks for deleted blocklists)
            // NOTE: Skip blocks from independent visit-count triggers - they use pattern.id as blocklistId
            let validBlocklistIds = Set(blocklists.map { $0.id })
            mutableState.activeBlocks.removeAll { block in
                guard block.reason != .visitCountTrigger else { return false }
                return !validBlocklistIds.contains(block.blocklistId)
                    && (!block.isLocked || block.isExpired(at: now))
            }

            // Use the mode and addition policy captured when each block started.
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
            // Visit reported from app (which runs BrowserMonitor)
            if let idx = mutableState.visitRecords.firstIndex(where: { $0.patternId == patternId }) {
                mutableState.visitRecords[idx].recordVisit(at: now)
                log.debug("Visit recorded for pattern \(patternId): count=\(mutableState.visitRecords[idx].visitCount)")
            } else {
                // Create new visit record if it doesn't exist
                // Find the pattern string from independent triggers first
                var patternString = url
                for trigger in mutableState.independentTriggers {
                    if let pattern = trigger.urlPatterns.first(where: { $0.id == patternId }) {
                        patternString = pattern.pattern
                        break
                    }
                }
                // Fall back to blocklist triggers (legacy)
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
            configChanged = true  // Triggers modified - backup needed
            log.info("Updated independent triggers: \(triggers.count) trigger(s)")

        case .deleteIndependentTrigger(let triggerId):
            let beforeCount = mutableState.independentTriggers.count
            mutableState.independentTriggers.removeAll { $0.id == triggerId }
            if beforeCount > mutableState.independentTriggers.count {
                log.info("Deleted independent trigger \(triggerId)")
                configChanged = true  // Trigger deleted - backup needed
            }
            mutableState.lastUpdated = now

        case .updateDailyResetTime(let hour, let minute):
            mutableState.dailyResetHour = min(max(hour, 0), 23)
            mutableState.dailyResetMinute = min(max(minute, 0), 59)
            mutableState.lastUpdated = now
            configChanged = true
            log.info("Updated global daily reset time to \(mutableState.dailyResetHour):\(String(format: "%02d", mutableState.dailyResetMinute))")
        }
        state = mutableState
        return configChanged
    }

    // MARK: - Blocklist Activation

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

        // Check if already has an active locked block
        if let existingBlock = mutableState.activeBlocks.first(where: { $0.blocklistId == blocklistId }),
           existingBlock.isLocked && !existingBlock.isExpired(at: now) {
            log.debug("Blocklist already has active locked block until \(existingBlock.expiresAt?.description ?? "indefinite")")
            return state
        }

        // Calculate expiration based on trigger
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
                // For schedule-based, expiration is calculated by TriggerEvaluator
                reason = .scheduleBasedTrigger

            case .visitCount:
                if let visitConfig = trigger.visitCount {
                    expiresAt = now.addingTimeInterval(TimeInterval(visitConfig.blockDurationSeconds))
                }
                reason = .visitCountTrigger
            }
        }

        // Create active block
        let block = ActiveBlock(
            list: blocklist,
            reason: reason,
            startedAt: now,
            expiresAt: expiresAt,
            isLocked: isLocked
        )

        // Remove any existing blocks for this blocklist
        mutableState.activeBlocks.removeAll { $0.blocklistId == blocklistId }

        // Add new block
        mutableState.activeBlocks.append(block)
        mutableState.blocklists[blocklistIdx].isActive = true
        mutableState.lastUpdated = now

        let modeLabel = blocklist.mode == .allow ? "allow list" : "blocklist"
        log.info("Activated \(modeLabel) '\(blocklist.name)' - locked: \(isLocked), expires: \(expiresAt?.description ?? "indefinite")")

        return mutableState
    }

    public static func deactivateBlocklist(_ blocklistId: UUID, state: WillpowerState, now: Date) -> WillpowerState {
        var mutableState = state

        // Check if there's a locked block that hasn't expired
        if let block = mutableState.activeBlocks.first(where: { $0.blocklistId == blocklistId }),
           block.isLocked && !block.isExpired(at: now) {
            log.warning("REJECTED: Cannot deactivate locked blocklist until \(block.expiresAt?.description ?? "indefinite")")
            log.info("This is the 'willpower' in Willpower - blocks cannot be bypassed!")
            return state  // REJECT the deactivation
        }

        // Remove active blocks for this blocklist
        mutableState.activeBlocks.removeAll { $0.blocklistId == blocklistId }

        // Mark blocklist as inactive
        if let idx = mutableState.blocklists.firstIndex(where: { $0.id == blocklistId }) {
            mutableState.blocklists[idx].isActive = false
            log.info("Deactivated blocklist '\(mutableState.blocklists[idx].name)'")
        }

        mutableState.lastUpdated = now
        return mutableState
    }

    // MARK: - Daily Visit Count Reset

    /// Reset visit counts for all enabled independent triggers at the global daily reset time
    public static func performDailyResets(state: WillpowerState, now: Date, calendar: Calendar) -> WillpowerState {
        var mutableState = state

        let hour = min(max(state.dailyResetHour, 0), 23)
        let minute = min(max(state.dailyResetMinute, 0), 59)

        guard let todayResetTime = calendar.date(
            bySettingHour: hour, minute: minute, second: 0, of: now
        ) else { return mutableState }

        // Only reset if we've passed today's reset time
        guard now >= todayResetTime else { return mutableState }

        for trigger in mutableState.independentTriggers where trigger.isEnabled {
            for pattern in trigger.urlPatterns {
                guard let idx = mutableState.visitRecords.firstIndex(where: { $0.patternId == pattern.id }) else {
                    continue
                }

                // Skip if already reset today (at or after today's reset time)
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

    // MARK: - Trigger Evaluation

    public static func evaluateTriggers(
        state: WillpowerState,
        triggerEvaluator: TriggerEvaluator,
        now: Date,
        calendar: Calendar
    ) -> WillpowerState {
        var mutableState = state

        // PART 1: Evaluate independent triggers (new architecture)
        mutableState = evaluateIndependentTriggers(state: mutableState, now: now)

        // PART 2: Evaluate blocklist schedule triggers (legacy, still useful)
        for (idx, blocklist) in mutableState.blocklists.enumerated() {
            guard !blocklist.domains.isEmpty else { continue }
            // Only handle schedule-based triggers here (visit-count now independent)
            let hasScheduleTrigger = blocklist.triggers.contains { $0.type == .scheduleBased && $0.isEnabled }
            guard hasScheduleTrigger else { continue }

            // Check if already has an active block
            if let existingBlock = mutableState.activeBlocks.first(where: { $0.blocklistId == blocklist.id }),
               !existingBlock.isExpired(at: now) {
                continue  // Already blocked
            }

            // Check schedule-based triggers
            for trigger in blocklist.triggers where trigger.type == .scheduleBased && trigger.isEnabled {
                let result = triggerEvaluator.evaluateTrigger(trigger, visitRecords: mutableState.visitRecords, now: now, calendar: calendar)

                if case .active(let expiresAt) = result {
                    // Schedule window is active
                    let existingScheduleBlock = mutableState.activeBlocks.first {
                        $0.blocklistId == blocklist.id && $0.reason == .scheduleBasedTrigger
                    }

                    if existingScheduleBlock == nil {
                        log.info("Schedule window active for '\(blocklist.name)'")

                        let block = ActiveBlock(
                            list: blocklist,
                            reason: .scheduleBasedTrigger,
                            startedAt: now,
                            expiresAt: expiresAt,
                            isLocked: true  // Schedule blocks are locked (controlled by schedule)
                        )

                        mutableState.activeBlocks.append(block)
                        mutableState.blocklists[idx].isActive = true
                        mutableState.lastUpdated = now
                    }

                    break
                }
            }
        }

        return mutableState
    }

    /// Evaluate independent visit-count triggers
    public static func evaluateIndependentTriggers(state: WillpowerState, now: Date) -> WillpowerState {
        var mutableState = state

        for trigger in mutableState.independentTriggers where trigger.isEnabled {
            // Calculate total visits for this trigger's patterns
            var totalVisits = 0
            for pattern in trigger.urlPatterns {
                if let record = mutableState.visitRecords.first(where: { $0.patternId == pattern.id }) {
                    totalVisits += record.visitCount
                }
            }

            // Check if threshold exceeded
            guard totalVisits >= trigger.maxVisits else { continue }

            // Process each pattern's block action
            for pattern in trigger.urlPatterns {
                // Check if this pattern already has an active block (uses pattern.id as block identifier)
                if mutableState.activeBlocks.contains(where: { $0.blocklistId == pattern.id && !$0.isExpired(at: now) }) {
                    continue  // Already blocked
                }

                let expiresAt = now.addingTimeInterval(TimeInterval(trigger.blockDurationSeconds))

                switch pattern.blockAction {
                case .blockDomain:
                    // Block just the pattern's associated domain
                    log.info("Visit threshold exceeded - blocking domain '\(pattern.associatedDomain)'")

                    let block = ActiveBlock(
                        blocklistId: pattern.id,  // Use pattern ID to track this specific block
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
                    // Activate the specified blocklist
                    if let blocklist = mutableState.blocklists.first(where: { $0.id == blocklistId }) {
                        guard !blocklist.domains.isEmpty else { continue }
                        // Check if blocklist already has an active block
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

                            // Mark blocklist as active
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

            // Reset visit counts after triggering
            for pattern in trigger.urlPatterns {
                if let idx = mutableState.visitRecords.firstIndex(where: { $0.patternId == pattern.id }) {
                    mutableState.visitRecords[idx].reset(at: now)
                }
            }
        }

        return mutableState
    }

    // MARK: - Expired Block Cleanup

    public static func cleanupExpiredBlocks(state: WillpowerState, now: Date) -> WillpowerState {
        var mutableState = state
        let expiredBlocks = mutableState.activeBlocks.filter { $0.isExpired(at: now) }

        if !expiredBlocks.isEmpty {
            log.info("Cleaning up \(expiredBlocks.count) expired block(s)")

            for block in expiredBlocks {
                // Mark blocklist as inactive if no other active blocks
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
        // Collect blocked domains (from .block mode active blocks)
        var blockedDomains = Set<String>()
        for block in state.activeBlocks where !block.isExpired(at: now) && block.mode == .block {
            for domain in block.domains {
                blockedDomains.insert(domain.lowercased())
            }
        }
    
        // Collect allowed domains (from .allow mode active blocks)
        var allowedDomains = Set<String>()
        let isAllowListActive = state.activeBlocks.contains { !$0.isExpired(at: now) && $0.mode == .allow }
        for block in state.activeBlocks where !block.isExpired(at: now) && block.mode == .allow {
            for domain in block.domains {
                allowedDomains.insert(domain.lowercased())
            }
        }
    
        // Block wins: remove blocked domains from allowed set
        allowedDomains.subtract(blockedDomains)
        return EnforcementTargets(blockedDomains: blockedDomains, allowedDomains: allowedDomains, isAllowListActive: isAllowListActive)
    }
}
