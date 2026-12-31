import Foundation

public enum DaemonCore {
    private static var log: DaemonLogger { DaemonLogger() }

    public static func apply(_ command: DaemonCommand, to state: inout WillpowerState, now: Date) -> Bool {
        var mutableState = state
        var configChanged = false
        switch command {
        case .activateBlocklist(let blocklistId, let trigger, let isLocked, let isLocalOnly):
            guard mutableState.blocklists.contains(where: { $0.id == blocklistId }) else {
                log.warning("SKIPPED: activateBlocklist for non-existent blocklist \(blocklistId)")
                break
            }
            mutableState = activateBlocklist(
                blocklistId,
                trigger: trigger,
                isLocked: isLocked,
                isLocalOnly: isLocalOnly ?? false,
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
            let enforced = Commitment.submit(blocklists, to: &mutableState, now: now)
            replaceBlocklists(enforced, in: &mutableState, now: now)
            mutableState.lastUpdated = now
            configChanged = true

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
                // Counting starts now, so today's reset must not erase this first visit.
                var record = VisitRecord(patternId: patternId, pattern: patternString, lastVisitAt: now, firstVisitAt: now, lastDailyResetDate: now)
                record.recordVisit(at: now)
                mutableState.visitRecords.append(record)
                log.debug("New visit record created for pattern \(patternId)")
            }
            mutableState.lastUpdated = now

        case .updateIndependentTriggers(let triggers):
            mutableState.independentTriggers = Commitment.submit(triggers, to: &mutableState, now: now)
            mutableState.lastUpdated = now
            configChanged = true
            log.info("Updated independent triggers: \(triggers.count) trigger(s)")

        case .deleteIndependentTrigger(let triggerId):
            // The daemon may hold back other changes, so delete from what the user asked for last.
            var desired = desiredTriggers(in: mutableState)
            guard desired.contains(where: { $0.id == triggerId }) else { break }
            desired.removeAll { $0.id == triggerId }
            mutableState.independentTriggers = Commitment.submit(desired, to: &mutableState, now: now)
            log.info("Deleted independent trigger \(triggerId)")
            configChanged = true
            mutableState.lastUpdated = now

        case .updateDailyResetTime(let hour, let minute):
            Commitment.setDailyReset(hour: hour, minute: minute, state: &mutableState, now: now)
            mutableState.lastUpdated = now
            configChanged = true
            log.info("Updated global daily reset time to \(mutableState.dailyResetHour):\(String(format: "%02d", mutableState.dailyResetMinute))")

        case .updateCommitmentDelay(let seconds):
            Commitment.setDelay(seconds, state: &mutableState, now: now)
            configChanged = true

        case .setEmergencyUnlockEnabled(let isEnabled):
            Commitment.setEmergencyUnlock(isEnabled, state: &mutableState, now: now)
            configChanged = true

        case .setEmergencyUnlockWait(let seconds):
            Commitment.setEmergencyUnlockWait(seconds, state: &mutableState, now: now)
            configChanged = true

        case .requestEmergencyUnlock(let blockId):
            EmergencyUnlock.request(blockId, state: &mutableState, now: now)

        case .confirmEmergencyUnlock(let blockId):
            EmergencyUnlock.confirm(blockId, state: &mutableState, now: now)

        case .cancelEmergencyUnlock:
            mutableState.emergencyRequest = nil

        case .adoptUnlock(let release):
            EmergencyUnlock.adopt(release, state: &mutableState, now: now)

        case .setAppDeletionPrevented(let isPrevented):
            Commitment.setAppDeletionPrevented(isPrevented, state: &mutableState, now: now)
            configChanged = true

        case .setAllowlistsEnabled(let isEnabled):
            mutableState.allowlistsEnabled = isEnabled
            configChanged = true

        case .adoptBlock(let block):
            adopt(block, in: &mutableState, now: now)
        }
        recordAllowlistLocks(in: &mutableState, now: now)
        Commitment.keepExitClosed(in: &mutableState, now: now)
        state = mutableState
        return configChanged
    }

    /// Runs the time-driven rules once: resets, waiting changes, triggers, and expiry.
    /// `alternates` are other readings of a clock or time zone in doubt. They can start a schedule but never end a block.
    /// Returns true when a waiting change took effect.
    @discardableResult
    public static func tick(_ state: inout WillpowerState, now: Date, calendar: Calendar, alternates: [ScheduleContext] = []) -> Bool {
        Commitment.keepExitClosed(in: &state, now: now)
        let changed = Commitment.applyDueChanges(to: &state, now: now)
        EmergencyUnlock.removeStaleEntries(from: &state, now: now)
        state = performDailyResets(state: state, now: now, calendar: calendar)
        state = evaluateTriggers(state: state, triggerEvaluator: TriggerEvaluator(), now: now, calendar: calendar, alternates: alternates)
        recordAllowlistLocks(in: &state, now: now)
        state = cleanupExpiredBlocks(state: state, now: now)
        return changed
    }

    /// The triggers the user asked for last, including changes that still wait.
    public static func desiredTriggers(in state: WillpowerState) -> [IndependentTrigger] {
        state.independentTriggers.compactMap { trigger in
            for change in state.pendingChanges {
                if case .trigger(trigger.id, let desired) = change.target { return desired }
            }
            return trigger
        }
    }

    /// The pages whose visits the app counts. A limit in force counts until its change or deletion takes effect. The `desired`
    /// triggers add the ones the daemon has not read yet, so the first visit to a new one counts.
    public static func patternsToWatch(desired: [IndependentTrigger], enforced: [IndependentTrigger]) -> [URLPattern] {
        let inForce = enforced.filter(\.isEnabled).flatMap(\.urlPatterns)
        let known = Set(inForce.map(\.id))
        return inForce + desired.filter(\.isEnabled).flatMap(\.urlPatterns).filter { !known.contains($0.id) }
    }

    /// Replaces the enforced lists and updates running blocks without ever loosening a locked one.
    static func replaceBlocklists(_ blocklists: [BlocklistConfig], in state: inout WillpowerState, now: Date) {
        state.blocklists = blocklists
        let validIDs = Set(blocklists.map(\.id))
        state.activeBlocks.removeAll { $0.endsWithoutList(at: now) && !validIDs.contains($0.blocklistId) }

        for index in state.activeBlocks.indices {
            let block = state.activeBlocks[index]
            guard let list = blocklists.first(where: { $0.id == block.blocklistId }) else { continue }
            switch block.mode {
            case .block:
                state.activeBlocks[index].domains += list.domains.filter { !block.domains.contains($0) }
                let appIDs = Set(block.apps.map(\.id))
                state.activeBlocks[index].apps += list.apps.filter { !appIDs.contains($0.id) }
                state.activeBlocks[index].keywords += list.keywords.filter { !block.keywords.contains($0) }
                state.activeBlocks[index].blocksAdultContent = block.blocksAdultContent || list.blocksAdultContent
            case .allow:
                state.activeBlocks[index].domains = block.allowsAdditions
                    ? list.domains
                    : block.domains.filter { list.domains.contains($0) }
                // Turning Strict Mode on counts at once. Turning it off waits for the block to end.
                state.activeBlocks[index].allowsAdditions = block.allowsAdditions && !list.isStrict
            }
        }
    }

    /// Joins a block that started on another device. It can lengthen or lock a running block, never shorten it.
    static func adopt(_ block: ActiveBlock, in state: inout WillpowerState, now: Date) {
        guard let end = block.expiresAt, end > now,
              !state.releases.contains(where: { $0.covers(block) }) else { return }
        if let index = state.activeBlocks.firstIndex(where: { $0.blocklistId == block.blocklistId && $0.isRunning(at: now) }) {
            guard state.activeBlocks[index].mode == block.mode else { return }
            if let currentEnd = state.activeBlocks[index].expiresAt {
                state.activeBlocks[index].expiresAt = max(currentEnd, end)
            } else if block.isLocked {
                state.activeBlocks[index].expiresAt = end
            }
            state.activeBlocks[index].isLocked = state.activeBlocks[index].isLocked || block.isLocked
            state.activeBlocks[index].allowsAdditions = state.activeBlocks[index].allowsAdditions && block.allowsAdditions
        } else {
            guard !block.endsWithoutList(at: now) || state.blocklists.contains(where: { $0.id == block.blocklistId }) else { return }
            state.activeBlocks.removeAll { $0.blocklistId == block.blocklistId }
            state.activeBlocks.append(block)
            if let index = state.blocklists.firstIndex(where: { $0.id == block.blocklistId }) {
                state.blocklists[index].isActive = true
                // Lists sync separately, so a list here may hold sites the block's copy lacks.
                replaceBlocklists(state.blocklists, in: &state, now: now)
            }
        }
        state.lastUpdated = now
    }

    public static func activateBlocklist(
        _ blocklistId: UUID,
        trigger: TriggerConfig?,
        isLocked: Bool,
        isLocalOnly: Bool = false,
        state: WillpowerState,
        now: Date
    ) -> WillpowerState {
        var mutableState = state

        guard let blocklistIdx = mutableState.blocklists.firstIndex(where: { $0.id == blocklistId }) else {
            log.warning("Blocklist not found: \(blocklistId)")
            return state
        }

        let blocklist = mutableState.blocklists[blocklistIdx]
        guard state.hasContent(blocklist) else { return state }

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
            isLocked: isLocked,
            isLocalOnly: isLocalOnly
        )

        mutableState.releases.removeAll { $0.listId == blocklistId }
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
        calendar: Calendar,
        alternates: [ScheduleContext] = []
    ) -> WillpowerState {
        var mutableState = state

        mutableState = evaluateIndependentTriggers(state: mutableState, now: now)

        for (idx, blocklist) in mutableState.blocklists.enumerated() {
            guard state.hasContent(blocklist), !mutableState.releases.contains(where: { $0.listId == blocklist.id }) else { continue }
            let hasScheduleTrigger = blocklist.triggers.contains { $0.type == .scheduleBased && $0.isEnabled }
            guard hasScheduleTrigger else { continue }

            if mutableState.activeBlocks.contains(where: { $0.blocklistId == blocklist.id && !$0.isExpired(at: now) }) {
                continue
            }

            for trigger in blocklist.triggers where trigger.type == .scheduleBased && trigger.isEnabled {
                var end: Date??
                for context in [ScheduleContext(now: now, calendar: calendar)] + alternates {
                    let result = triggerEvaluator.evaluateTrigger(trigger, visitRecords: mutableState.visitRecords, now: context.now, calendar: context.calendar)
                    guard case .active(let contextEnd) = result else { continue }
                    // Another clock's end time means nothing here; only the time left does.
                    end = .some(contextEnd.map { now.addingTimeInterval($0.timeIntervalSince(context.now)) })
                    break
                }

                if case .some(let expiresAt) = end {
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
                        guard mutableState.hasContent(blocklist),
                              !mutableState.releases.contains(where: { $0.listId == blocklistId }) else { continue }
                        let existing = mutableState.activeBlocks.firstIndex {
                            $0.blocklistId == blocklistId && !$0.isExpired(at: now)
                        }

                        if let existing {
                            // Starting the list unlocked just before the limit must not avoid the locked block.
                            if !mutableState.activeBlocks[existing].isLocked {
                                mutableState.activeBlocks[existing].isLocked = true
                                mutableState.activeBlocks[existing].expiresAt = max(mutableState.activeBlocks[existing].expiresAt ?? expiresAt, expiresAt)
                                mutableState.lastUpdated = now
                            }
                        } else {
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

    /// Notes what the other allowlists hold when one gets locked, however that happened.
    private static func recordAllowlistLocks(in state: inout WillpowerState, now: Date) {
        for index in state.activeBlocks.indices {
            let block = state.activeBlocks[index]
            guard block.mode == .allow, block.isHeld(at: now), block.allowlistLock == nil else { continue }
            state.activeBlocks[index].allowlistLock = AllowlistLock(
                runningBlocks: Set(state.activeBlocks.filter { $0.mode == .allow && $0.isRunning(at: now) }.map(\.id)),
                sites: Dictionary(state.blocklists.filter { $0.mode == .allow }.map { ($0.id.uuidString, $0.domains) }) { $1 }
            )
        }
    }

    /// Making or editing an allowlist must not open a site that a locked allowlist keeps closed.
    private static func lockedDomains(of block: ActiveBlock, beside running: [ActiveBlock], now: Date) -> [String] {
        running.filter { $0.isHeld(at: now) }.compactMap(\.allowlistLock).reduce(block.domains) { domains, lock in
            guard !lock.runningBlocks.contains(block.id) else { return domains }
            let known = Set(lock.sites[block.blocklistId.uuidString] ?? [])
            return domains.filter(known.contains)
        }
    }

    private static func hosts(in domains: [String]) -> Set<String> {
        Set(domains.compactMap { domain in
            let host = DomainParser.hostName(domain)
            if host == nil { log.warning("Skipping domain that is not a plain host name") }
            return host
        })
    }

    public static func enforcementTargets(for state: WillpowerState, now: Date) -> EnforcementTargets {
        let running = state.activeBlocks.filter { $0.isRunning(at: now) }
        let blocking = running.filter { $0.mode == .block }
        let allowing = running.filter { $0.mode == .allow }

        var targets = EnforcementTargets(
            blockedDomains: hosts(in: blocking.flatMap(\.domains)),
            isAllowListActive: !allowing.isEmpty,
            blocksAdultContent: blocking.contains(where: \.blocksAdultContent),
            keywords: Set(blocking.flatMap(\.keywords)),
            blockedApps: Set(blocking.filter { $0.startedAt.addingTimeInterval(appQuitGrace) <= now }.flatMap(\.apps).map(\.bundleIdentifier))
        )
        // A blocklist always wins, also when the allowlist names a subdomain or sister site of a blocked one.
        let rules = TabRules(targets: targets)
        targets.allowedDomains = hosts(in: allowing.flatMap { lockedDomains(of: $0, beside: running, now: now) })
            .filter { rules.reason(toBlock: "https://\($0)") == nil }
        return targets
    }

    /// The sites of an allowlist block that are open beside the running ones. The block itself need not run yet.
    /// `inScreenTime` counts what the iPhone's web filter opens, which can be less than on a Mac.
    public static func openSites(of block: ActiveBlock, running: [ActiveBlock], now: Date, inScreenTime: Bool = false) -> [String] {
        let blocks = running.contains { $0.id == block.id } ? running : running + [block]
        let targets = enforcementTargets(for: WillpowerState(activeBlocks: blocks), now: now)
        let open = inScreenTime
            ? Set(SiteCatalog.screenTimeDomains(allowing: targets.allowedDomains, blocking: targets.blockedDomains))
            : targets.allowedDomains
        return block.domains.filter { DomainParser.hostName($0).map(open.contains) ?? false }
    }

    /// How many sites of an allowlist would stay closed if it started now.
    public static func closedSiteCount(starting list: BlocklistConfig, running: [ActiveBlock], now: Date, inScreenTime: Bool = false) -> Int {
        guard list.mode == .allow else { return 0 }
        let block = ActiveBlock(list: list, reason: .manualActivation, startedAt: now, expiresAt: nil, isLocked: false)
        return list.domains.count - openSites(of: block, running: running, now: now, inScreenTime: inScreenTime).count
    }

    /// How long apps that are already open have to save and quit when a block starts.
    public static let appQuitGrace: TimeInterval = 60
}
