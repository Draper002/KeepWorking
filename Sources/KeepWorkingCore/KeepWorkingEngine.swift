// KeepWorkingEngine.swift — Pure-Swift state machine coordinating all 8 KeepWorking
// capabilities with strict safety invariants, controlled retry/throttle, crash recovery,
// thermal & battery protection, bilingual status, and opt-in local monitors.

import Foundation

public final class KeepWorkingEngine {
    private let clock: ClockProtocol
    private let powerManager: PowerManagerProtocol
    private let metrics: SystemMetricsProtocol
    private let monitorProvider: MonitorProviderProtocol?
    private let store: StateStoreProtocol
    private let legacyReader: LegacySettingsReaderProtocol?
    private let notifications: NotificationSinkProtocol
    private let systemPreferredLanguagesProvider: () -> [String]

    public private(set) var settings: KeepWorkingSettings
    public private(set) var sessionState: PersistedSessionState
    public private(set) var observedState: KeepAwakeObservedState = .off
    public private(set) var lastBattery: BatterySnapshot = BatterySnapshot(
        powerSource: .unknown,
        presence: .unknown(reason: "not yet sampled")
    )
    public private(set) var lastLowPowerMode: Bool = false
    public private(set) var lastThermalLevel: ThermalLevel = .nominal
    public private(set) var userForcedOn: Bool = false
    public private(set) var activeTimerPreset: TimerPreset = .off
    public private(set) var timerDeadline: Date?
    public private(set) var timerSource: TimerSource = .none
    public private(set) var lastNetworkStatus: NetworkStatusSnapshot?
    public private(set) var watchedAppStatuses: [WatchedAppStatus] = []
    public private(set) var healthIssues: [HealthIssue] = []
    public private(set) var lastStatusMessage: String?

    // Safety & retry bookkeeping
    private struct PendingDisableContext {
        let retryKey: String
        let safetyReason: SafetyStopReason?
        let thermalLevel: ThermalLevel?
    }

    private var previousPowerSource: PowerSourceKind?
    private var seriousThermalSince: Date?
    private var consecutiveUnknownBatteryReads: Int = 0
    private var savedManualTimerDeadline: Date?
    public private(set) var disableRetryCount: Int = 0
    private var nextAllowedDisableRetryAt: Date?
    private var activeDisableRetry: PendingDisableContext?
    private var exhaustedDisableContext: PendingDisableContext?
    private var disableRetryExhaustedOrHalted: Bool = false
    private var grantRevokedHalted: Bool = false

    public var isDisableRetryActive: Bool {
        activeDisableRetry != nil
    }

    public var isAutoDisableHalted: Bool {
        disableRetryExhaustedOrHalted
    }

    private var shouldEnforceSafetyGuards: Bool {
        sessionState.appManagedSleepDisabled && (observedState.isOn || observedState.isUnknown)
    }

    // Notification deduplication & throttling
    private var lastNotificationTimes: [String: Date] = [:]
    private var lastAlertedNetworkOnline: Bool?
    private var lastKnownAppRunning: [String: Bool] = [:]

    public init(
        clock: ClockProtocol = SystemClock(),
        powerManager: PowerManagerProtocol,
        metrics: SystemMetricsProtocol,
        monitorProvider: MonitorProviderProtocol? = nil,
        store: StateStoreProtocol,
        legacyReader: LegacySettingsReaderProtocol? = nil,
        notifications: NotificationSinkProtocol,
        systemPreferredLanguagesProvider: @escaping () -> [String] = { Locale.preferredLanguages }
    ) {
        self.clock = clock
        self.powerManager = powerManager
        self.metrics = metrics
        self.monitorProvider = monitorProvider
        self.store = store
        self.legacyReader = legacyReader
        self.notifications = notifications
        self.systemPreferredLanguagesProvider = systemPreferredLanguagesProvider
        self.settings = store.loadSettings()
        self.sessionState = store.loadSessionState()
    }

    public var resolvedLanguage: ResolvedLanguage {
        L10n.resolveLanguage(settings.language, systemPreferredLanguages: systemPreferredLanguagesProvider())
    }

    public var snapshot: EngineSnapshot {
        EngineSnapshot(
            observedState: observedState,
            glyph: computeGlyph(),
            language: resolvedLanguage,
            settings: settings,
            battery: lastBattery,
            isLowPowerMode: lastLowPowerMode,
            thermalLevel: lastThermalLevel,
            userForcedOn: userForcedOn,
            activeTimerPreset: activeTimerPreset,
            timerDeadline: timerDeadline,
            timerSource: timerSource,
            networkStatus: settings.networkMonitoringEnabled ? lastNetworkStatus : nil,
            watchedAppStatuses: settings.appMonitoringEnabled ? watchedAppStatuses : [],
            healthIssues: healthIssues,
            lastStatusMessage: lastStatusMessage,
            isAppManagingSleep: sessionState.appManagedSleepDisabled
        )
    }

    // MARK: - Launch Lifecycle (Crash Recovery + Opt-In Auto-Restore)

    public func handleLaunch() {
        let currentBoot = metrics.bootSessionID()
        let priorSession = sessionState
        let bootChanged: Bool
        if let prev = priorSession.lastSessionBootID, let curr = currentBoot {
            bootChanged = (prev != curr)
        } else {
            bootChanged = false
        }

        sampleSystemMetrics()
        let readResult = powerManager.readSleepDisabled()
        updateObservedState(from: readResult)

        // 1. Detect & recover leftover app-managed state after a crash/kill on the SAME boot.
        if priorSession.appManagedSleepDisabled && !bootChanged {
            if readResult.isKnownOn {
                if priorSession.priorExternalSleepDisabled == true {
                    // Preserve pre-existing third-party setting; do not clobber it.
                    sessionState.appManagedSleepDisabled = false
                    sessionState.lastSessionBootID = currentBoot
                    store.saveSessionState(sessionState)
                    addIssue(.externalStatePreexisting)
                } else {
                    recoverLeftoverManagedState(currentBoot: currentBoot)
                    refreshOptionalMonitors()
                    refreshFloorWarningIssue()
                    return
                }
            } else {
                // Sleep is already off (or unreadable); clear stale managed flag.
                sessionState.appManagedSleepDisabled = false
                if readResult.isKnownOff {
                    sessionState.priorExternalSleepDisabled = nil
                }
            }
        }

        // 2. If boot changed, clear stale runtime-only flags from the prior boot.
        if bootChanged {
            if priorSession.appManagedSleepDisabled {
                // Unclean termination before reboot: do not auto-restore after crash/power loss.
                sessionState.lastExplicitEnableIntent = false
                sessionState.lastIntentSource = .failure(.crashedLeftoverRecovered)
                sessionState.persistedTimerDeadline = nil
                sessionState.persistedTimerSource = .none
            }
            sessionState.appManagedSleepDisabled = false
            sessionState.priorExternalSleepDisabled = nil
        }

        // 3. If SleepDisabled is currently ON without KeepWorking managing it, treat as third-party.
        if readResult.isKnownOn && !sessionState.appManagedSleepDisabled {
            sessionState.priorExternalSleepDisabled = true
            addIssue(.externalStatePreexisting)
            lastStatusMessage = L10n.notifyExternalOwnershipConflict(resolvedLanguage)
        }

        sessionState.lastSessionBootID = currentBoot
        store.saveSessionState(sessionState)

        // 4. Optional auto-restore at login (strictly opt-in, default OFF, never after failure/safety/quit/crash).
        if settings.autoRestoreAtLogin
            && !priorSession.appManagedSleepDisabled
            && sessionState.lastExplicitEnableIntent
            && sessionState.lastIntentSource == .userEnabled
            && readResult.isKnownOff
        {
            attemptAutoRestoreAtLogin(priorSession: priorSession)
        }

        refreshOptionalMonitors()
        refreshFloorWarningIssue()
    }

    private func recoverLeftoverManagedState(currentBoot: String?) {
        let lang = resolvedLanguage
        let writeResult = powerManager.setDisableSleep(false)
        let verify = powerManager.readSleepDisabled()
        updateObservedState(from: verify)

        sessionState.lastExplicitEnableIntent = false
        sessionState.lastIntentSource = .failure(.crashedLeftoverRecovered)
        sessionState.persistedTimerDeadline = nil
        sessionState.persistedTimerSource = .none
        sessionState.lastSessionBootID = currentBoot

        if writeResult == .ok && verify.isKnownOff {
            sessionState.appManagedSleepDisabled = false
            sessionState.priorExternalSleepDisabled = nil
            store.saveSessionState(sessionState)
            addIssue(.leftoverRecovered)
            let msg = L10n.notifyLeftoverRecovered(lang)
            lastStatusMessage = msg
            sendThrottledNotification(key: "leftover-recovered", body: msg)
        } else {
            // Keep appManagedSleepDisabled = true so we do not lose track of the unsafe leftover state.
            sessionState.appManagedSleepDisabled = true
            store.saveSessionState(sessionState)
            if writeResult == .grantMissing {
                grantRevokedHalted = true
                disableRetryExhaustedOrHalted = true
                addIssue(.grantRevoked)
            }
            addIssue(.leftoverRecoveryFailed(describeCommandFailure(writeResult, verify: verify)))
            let msg = L10n.notifyLeftoverRecoveryFailed(lang)
            lastStatusMessage = msg
            sendThrottledNotification(key: "leftover-recovery-failed", body: msg)
        }
    }

    private func attemptAutoRestoreAtLogin(priorSession: PersistedSessionState) {
        let lang = resolvedLanguage
        let now = clock.now

        // Check persisted deadline first (timezone-independent UTC Date).
        if let deadline = priorSession.persistedTimerDeadline {
            if now >= deadline {
                // Timer expired while offline/rebooting: NEVER re-enable!
                sessionState.lastExplicitEnableIntent = false
                sessionState.lastIntentSource = .timerExpired
                sessionState.persistedTimerDeadline = nil
                sessionState.persistedTimerSource = .none
                store.saveSessionState(sessionState)
                let msg = L10n.notifyAutoRestoreSkippedExpired(lang)
                lastStatusMessage = msg
                sendThrottledNotification(key: "auto-restore-expired", body: msg)
                return
            }
        }

        // Check all safety gates before calling pmset.
        if let blockReason = evaluateAutoRestoreSafetyGate() {
            sessionState.lastExplicitEnableIntent = false
            sessionState.lastIntentSource = .safetyAutoOff(blockReason)
            sessionState.persistedTimerDeadline = nil
            sessionState.persistedTimerSource = .none
            store.saveSessionState(sessionState)
            let reasonText = L10n.safetyBlockMessage(blockReason, floor: settings.batteryFloorPercent, lang: lang)
            let msg = L10n.notifyAutoRestoreBlocked(reason: reasonText, lang: lang)
            lastStatusMessage = msg
            sendThrottledNotification(key: "auto-restore-blocked", body: msg)
            return
        }

        // Attempt non-interactive privileged enable (never bypasses login or pops unauthorized prompts).
        let writeResult = powerManager.setDisableSleep(true)
        let verify = powerManager.readSleepDisabled()
        updateObservedState(from: verify)

        guard writeResult == .ok else {
            let failureReason: FailureReason = (writeResult == .grantMissing) ? .grantMissing : .commandFailed
            sessionState.lastExplicitEnableIntent = false
            sessionState.lastIntentSource = .failure(failureReason)
            sessionState.persistedTimerDeadline = nil
            sessionState.persistedTimerSource = .none
            store.saveSessionState(sessionState)
            if writeResult == .grantMissing {
                addIssue(.grantMissing)
            } else {
                addIssue(.commandFailed(describeCommandFailure(writeResult, verify: verify)))
            }
            let detail = writeResult == .grantMissing
                ? L10n.notifyGrantMissing(lang)
                : describeCommandFailure(writeResult, verify: verify)
            let msg = L10n.notifyAutoRestoreBlocked(reason: detail, lang: lang)
            lastStatusMessage = msg
            sendThrottledNotification(key: "auto-restore-failed", body: msg)
            return
        }

        guard verify.isKnownOn else {
            sessionState.lastExplicitEnableIntent = false
            sessionState.lastIntentSource = .failure(.stateMismatch)
            sessionState.persistedTimerDeadline = nil
            sessionState.persistedTimerSource = .none
            store.saveSessionState(sessionState)
            addIssue(.stateMismatch(expectedOn: true, observed: verify))
            let msg = L10n.notifyStateMismatch(lang)
            lastStatusMessage = msg
            sendThrottledNotification(key: "auto-restore-mismatch", body: msg)
            return
        }

        // Restored safely!
        sessionState.appManagedSleepDisabled = true
        sessionState.priorExternalSleepDisabled = false
        sessionState.lastExplicitEnableIntent = true
        sessionState.lastIntentSource = .userEnabled

        // Re-arm remaining timer if one was persisted, or arm unplug timed policy if on battery.
        if let deadline = priorSession.persistedTimerDeadline, deadline > now {
            timerDeadline = deadline
            timerSource = priorSession.persistedTimerSource == .none ? .manual : priorSession.persistedTimerSource
            let remainingMinutes = max(1, Int(ceil(deadline.timeIntervalSince(now) / 60.0)))
            activeTimerPreset = .custom(minutes: remainingMinutes)
        } else if lastBattery.isOnBattery, case .timed(let minutes) = settings.unplugPolicy {
            armTimer(minutes: minutes, source: .unplugPolicy)
        }
        sessionState.persistedTimerDeadline = timerDeadline
        sessionState.persistedTimerSource = timerSource
        store.saveSessionState(sessionState)

        let msg = L10n.notifyAutoRestoreSucceeded(lang)
        lastStatusMessage = msg
        sendThrottledNotification(key: "auto-restore-ok", body: msg)
    }

    private func evaluateAutoRestoreSafetyGate() -> SafetyStopReason? {
        if lastThermalLevel == .critical { return .thermalCritical }
        if lastThermalLevel == .serious { return .thermalSerious }

        if lastBattery.isOnBattery {
            if settings.unplugPolicy == .restoreSleep {
                return .unpluggedRestoreSleep
            }
            guard let pct = lastBattery.percent else {
                return .unknownBattery
            }
            if pct <= settings.batteryFloorPercent {
                return .batteryFloor
            }
            if lastLowPowerMode {
                return .lowPowerMode
            }
        } else if lastBattery.isPercentUnknownWhileOnBattery {
            return .unknownBattery
        }
        return nil
    }

    // MARK: - User Toggle

    @discardableResult
    public func userToggle(wantOn: Bool) -> UserToggleOutcome {
        let lang = resolvedLanguage
        sampleSystemMetrics()
        let beforeRead = powerManager.readSleepDisabled()
        updateObservedState(from: beforeRead)

        if wantOn {
            if beforeRead.isUnknown {
                let reason = L10n.captionUnknown(reason: describeReadResult(beforeRead), lang: lang)
                lastStatusMessage = reason
                return .failed(reason: reason)
            }

            // Hard safety gates before enabling.
            if lastThermalLevel == .critical {
                addIssue(.thermalStopped(.critical))
                let msg = L10n.safetyBlockMessage(.thermalCritical, floor: settings.batteryFloorPercent, lang: lang)
                lastStatusMessage = msg
                sendThrottledNotification(key: "block-thermal-critical", body: msg)
                return .blockedBySafety(reason: .thermalCritical)
            }
            if lastBattery.isOnBattery {
                if settings.unplugPolicy == .restoreSleep {
                    let msg = L10n.safetyBlockMessage(.unpluggedRestoreSleep, floor: settings.batteryFloorPercent, lang: lang)
                    lastStatusMessage = msg
                    sendThrottledNotification(key: "block-unplug-policy", body: msg)
                    return .blockedBySafety(reason: .unpluggedRestoreSleep)
                }
                guard let pct = lastBattery.percent else {
                    addIssue(.batteryUnknown)
                    let msg = L10n.safetyBlockMessage(.unknownBattery, floor: settings.batteryFloorPercent, lang: lang)
                    lastStatusMessage = msg
                    sendThrottledNotification(key: "block-unknown-battery", body: msg)
                    return .blockedBySafety(reason: .unknownBattery)
                }
                if pct <= settings.batteryFloorPercent {
                    let msg = L10n.safetyBlockMessage(.batteryFloor, floor: settings.batteryFloorPercent, lang: lang)
                    lastStatusMessage = msg
                    sendThrottledNotification(key: "block-battery-floor", body: msg)
                    return .blockedBySafety(reason: .batteryFloor)
                }
            } else if lastBattery.isPercentUnknownWhileOnBattery {
                addIssue(.batteryUnknown)
                let msg = L10n.safetyBlockMessage(.unknownBattery, floor: settings.batteryFloorPercent, lang: lang)
                lastStatusMessage = msg
                sendThrottledNotification(key: "block-unknown-battery", body: msg)
                return .blockedBySafety(reason: .unknownBattery)
            }

            // Refuse to claim or overwrite an externally owned SleepDisabled = 1 (e.g. Sleepless / AiShortVideo).
            if beforeRead.isKnownOn && !sessionState.appManagedSleepDisabled {
                sessionState.priorExternalSleepDisabled = true
                store.saveSessionState(sessionState)
                addIssue(.externalStatePreexisting)
                let msg = L10n.notifyExternalOwnershipConflict(lang)
                lastStatusMessage = msg
                sendThrottledNotification(key: "external-ownership-conflict", body: msg)
                return .blockedByExternalOwnership
            }

            let writeResult = powerManager.setDisableSleep(true)
            switch writeResult {
            case .grantMissing:
                addIssue(.grantMissing)
                let msg = L10n.notifyGrantMissing(lang)
                lastStatusMessage = msg
                return .needsGrantSetup
            case .failed(_, let detail):
                sessionState.lastExplicitEnableIntent = false
                sessionState.lastIntentSource = .failure(.commandFailed)
                store.saveSessionState(sessionState)
                addIssue(.commandFailed(detail))
                lastStatusMessage = detail
                return .failed(reason: detail)
            case .ok:
                break
            }

            let verify = powerManager.readSleepDisabled()
            updateObservedState(from: verify)
            guard verify.isKnownOn else {
                sessionState.lastExplicitEnableIntent = false
                sessionState.lastIntentSource = .failure(.stateMismatch)
                store.saveSessionState(sessionState)
                addIssue(.stateMismatch(expectedOn: true, observed: verify))
                let msg = L10n.notifyStateMismatch(lang)
                lastStatusMessage = msg
                sendThrottledNotification(key: "enable-mismatch", body: msg)
                return .failed(reason: msg)
            }

            // Succeeded and verified ON!
            clearTransientFailureIssues()
            removeIssue(matching: {
                switch $0 {
                case .externalStatePreexisting, .thermalStopped: return true
                default: return false
                }
            })
            grantRevokedHalted = false
            disableRetryExhaustedOrHalted = false
            disableRetryCount = 0
            nextAllowedDisableRetryAt = nil
            activeDisableRetry = nil
            exhaustedDisableContext = nil
            userForcedOn = true

            sessionState.priorExternalSleepDisabled = false
            sessionState.appManagedSleepDisabled = true
            sessionState.lastExplicitEnableIntent = true
            sessionState.lastIntentSource = .userEnabled
            sessionState.lastSessionBootID = metrics.bootSessionID()

            // Arm manual timer if selected, else apply unplug timed policy if already on battery.
            if activeTimerPreset.minutes > 0 {
                armTimer(minutes: activeTimerPreset.minutes, source: .manual)
            } else if lastBattery.isOnBattery, case .timed(let minutes) = settings.unplugPolicy {
                armTimer(minutes: minutes, source: .unplugPolicy)
            }
            sessionState.persistedTimerDeadline = timerDeadline
            sessionState.persistedTimerSource = timerSource
            store.saveSessionState(sessionState)

            // If currently in serious thermal state, start debounce clock immediately.
            if lastThermalLevel == .serious {
                seriousThermalSince = clock.now
                addIssue(.thermalSeriousPending)
            }

            lastStatusMessage = nil
            refreshFloorWarningIssue()
            return .succeeded(isOn: true)
        } else {
            // Do NOT silently clobber another tool's SleepDisabled = 1 when KeepWorking never owned it.
            if beforeRead.isKnownOn && !sessionState.appManagedSleepDisabled {
                sessionState.priorExternalSleepDisabled = true
                store.saveSessionState(sessionState)
                addIssue(.externalStatePreexisting)
                let msg = L10n.notifyExternalOwnershipConflict(lang)
                lastStatusMessage = msg
                sendThrottledNotification(key: "external-ownership-conflict", body: msg)
                return .blockedByExternalOwnership
            }

            // User explicitly turns OFF (also acts as explicit manual recovery after halted retries).
            userForcedOn = false
            clearTimer(resetPreset: false)
            sessionState.lastExplicitEnableIntent = false
            sessionState.lastIntentSource = .userDisabled
            sessionState.persistedTimerDeadline = nil
            sessionState.persistedTimerSource = .none

            let writeResult = powerManager.setDisableSleep(false)
            let verify = powerManager.readSleepDisabled()
            updateObservedState(from: verify)

            if writeResult == .ok && verify.isKnownOff {
                let recoveringContext = activeDisableRetry ?? exhaustedDisableContext
                sessionState.appManagedSleepDisabled = false
                sessionState.priorExternalSleepDisabled = nil
                store.saveSessionState(sessionState)
                clearTransientFailureIssues()
                grantRevokedHalted = false
                disableRetryExhaustedOrHalted = false
                disableRetryCount = 0
                nextAllowedDisableRetryAt = nil
                activeDisableRetry = nil
                exhaustedDisableContext = nil
                if let ctx = recoveringContext {
                    if let level = ctx.thermalLevel {
                        addIssue(.thermalStopped(level))
                    }
                    lastStatusMessage = L10n.notifySafetyRestoreRecovered(reason: ctx.safetyReason, lang: lang)
                } else {
                    lastStatusMessage = nil
                }
                return .succeeded(isOn: false)
            }

            store.saveSessionState(sessionState)
            if writeResult == .grantMissing {
                grantRevokedHalted = true
                disableRetryExhaustedOrHalted = true
                activeDisableRetry = nil
                nextAllowedDisableRetryAt = nil
                addIssue(.grantRevoked)
                let msg = L10n.notifyGrantRevoked(lang)
                lastStatusMessage = msg
                sendThrottledNotification(key: "grant-revoked", body: msg)
                return .failed(reason: msg)
            }
            let detail = describeCommandFailure(writeResult, verify: verify)
            if writeResult == .ok {
                addIssue(.stateMismatch(expectedOn: false, observed: verify))
            } else {
                addIssue(.commandFailed(detail))
            }
            lastStatusMessage = detail
            return .failed(reason: detail)
        }
    }

    // MARK: - Polling, Safety Guards & Controlled Retry

    public func poll() {
        sampleSystemMetrics()
        let readResult = powerManager.readSleepDisabled()
        updateObservedState(from: readResult)

        // 1. Retry a previously failed safety/timer disable with bounded exponential backoff.
        if let pending = activeDisableRetry {
            attemptBoundedDisableRetry(context: pending, currentRead: readResult)
            refreshOptionalMonitors()
            refreshFloorWarningIssue()
            return
        }

        // 2. If auto-disable retries were halted (budget exhausted or grant revoked), NEVER re-fire
        //    unbounded automatic writes and NEVER overwrite the failure warning — only recover once
        //    live readback genuinely confirms OFF.
        if disableRetryExhaustedOrHalted {
            if readResult.isKnownOff {
                completeVerifiedRecovery(context: exhaustedDisableContext)
            }
            refreshOptionalMonitors()
            refreshFloorWarningIssue()
            return
        }

        // 3. Detect external turn-off while KeepWorking thought it was managing ON.
        if sessionState.appManagedSleepDisabled && readResult.isKnownOff {
            sessionState.appManagedSleepDisabled = false
            sessionState.priorExternalSleepDisabled = nil
            sessionState.lastExplicitEnableIntent = false
            sessionState.lastIntentSource = .userDisabled
            sessionState.persistedTimerDeadline = nil
            sessionState.persistedTimerSource = .none
            store.saveSessionState(sessionState)
            userForcedOn = false
            clearTimer(resetPreset: false)
            addIssue(.externalStateDisabled)
            let msg = L10n.notifyExternalDisabled(resolvedLanguage)
            lastStatusMessage = msg
            sendThrottledNotification(key: "external-disabled", body: msg)
            refreshOptionalMonitors()
            refreshFloorWarningIssue()
            return
        }

        // 4. Detect mid-session external ON (Sleepless / AiShortVideo / manual pmset) without claiming it.
        if !sessionState.appManagedSleepDisabled && readResult.isKnownOn {
            if sessionState.priorExternalSleepDisabled != true {
                sessionState.priorExternalSleepDisabled = true
                store.saveSessionState(sessionState)
            }
            addIssue(.externalStatePreexisting)
            let msg = L10n.notifyExternalOwnershipConflict(resolvedLanguage)
            lastStatusMessage = msg
            sendThrottledNotification(key: "external-ownership-conflict", body: msg)
            seriousThermalSince = nil
            removeIssue(matching: { if case .thermalSeriousPending = $0 { return true }; return false })
            refreshOptionalMonitors()
            refreshFloorWarningIssue()
            return
        }

        // 5. External tool turned SleepDisabled back OFF: clear conflict marker cleanly.
        if !sessionState.appManagedSleepDisabled && readResult.isKnownOff && sessionState.priorExternalSleepDisabled == true {
            sessionState.priorExternalSleepDisabled = nil
            store.saveSessionState(sessionState)
            removeIssue(matching: { if case .externalStatePreexisting = $0 { return true }; return false })
        }

        // 6. Evaluate active safety protections ONLY when KeepWorking owns SleepDisabled,
        //    including when readback is .unknown (never silently skip safety guards while managing ON!).
        if shouldEnforceSafetyGuards {
            evaluateTimerExpiryIfNeeded()
            if shouldEnforceSafetyGuards && activeDisableRetry == nil && !disableRetryExhaustedOrHalted {
                evaluateThermalGuard()
            }
            if shouldEnforceSafetyGuards && activeDisableRetry == nil && !disableRetryExhaustedOrHalted {
                evaluatePowerTransitionAndBatteryGuards()
            }
        } else {
            // Reset thermal debounce timer when inactive or not managed by KeepWorking.
            seriousThermalSince = nil
            removeIssue(matching: { if case .thermalSeriousPending = $0 { return true }; return false })
        }

        refreshOptionalMonitors()
        refreshFloorWarningIssue()
    }

    public func handleThermalStateChanged(_ newLevel: ThermalLevel) {
        lastThermalLevel = newLevel

        // Never bypass bounded backoff or retry halt with repeated automatic writes,
        // and never overwrite an existing thermalCritical failure detail or spam notifications.
        if activeDisableRetry != nil || disableRetryExhaustedOrHalted {
            let currentContext = activeDisableRetry ?? exhaustedDisableContext
            if newLevel == .critical
                && sessionState.appManagedSleepDisabled
                && currentContext?.safetyReason != .thermalCritical
            {
                let lang = resolvedLanguage
                let detail = "critical thermal pressure while earlier sleep restore is still pending/failed"
                addIssue(.safetyRestoreFailed(reason: .thermalCritical, detail: detail))
                let msg = grantRevokedHalted
                    ? L10n.notifySafetyRestoreGrantRevoked(reason: .thermalCritical, lang: lang)
                    : L10n.notifyThermalRestoreFailed(level: .critical, detail: detail, lang: lang)
                lastStatusMessage = msg
                let notifKey = grantRevokedHalted ? "grant-revoked-thermal-critical" : "disable-failed-thermal-critical"
                sendThrottledNotification(key: notifKey, body: msg)
            }
            return
        }

        if shouldEnforceSafetyGuards {
            evaluateThermalGuard()
        } else if newLevel == .critical && observedState.isOn && !sessionState.appManagedSleepDisabled {
            // Externally owned SleepDisabled = 1: warn user urgently WITHOUT modifying another app's switch.
            addIssue(.externalStatePreexisting)
            let msg = L10n.notifyExternalThermalWarning(resolvedLanguage)
            lastStatusMessage = msg
            sendThrottledNotification(key: "external-thermal-critical", body: msg)
        } else if newLevel == .critical {
            addIssue(.thermalStopped(.critical))
        }
    }

    public func handleNetworkStatusChanged(_ status: NetworkStatusSnapshot) {
        guard settings.networkMonitoringEnabled else { return }
        processNetworkSnapshot(status)
    }

    // MARK: - Timer Controls (Requirement 7)

    public func selectTimerPreset(_ preset: TimerPreset) {
        activeTimerPreset = preset
        if preset.minutes <= 0 {
            clearTimer(resetPreset: true)
            sessionState.persistedTimerDeadline = nil
            sessionState.persistedTimerSource = .none
            store.saveSessionState(sessionState)
            return
        }
        if shouldEnforceSafetyGuards {
            armTimer(minutes: preset.minutes, source: .manual)
            sessionState.persistedTimerDeadline = timerDeadline
            sessionState.persistedTimerSource = timerSource
            store.saveSessionState(sessionState)
        }
    }

    public func setCustomTimer(input: String) -> Result<Int, TimerValidationError> {
        let parsed = KeepWorkingParsers.parseCustomTimerMinutes(input)
        switch parsed {
        case .success(let minutes):
            selectTimerPreset(.custom(minutes: minutes))
            return .success(minutes)
        case .failure(let error):
            lastStatusMessage = L10n.timerValidationMessage(error, lang: resolvedLanguage)
            return .failure(error)
        }
    }

    public func remainingTimerSeconds() -> Int? {
        guard shouldEnforceSafetyGuards, let deadline = timerDeadline else { return nil }
        return max(0, Int(ceil(deadline.timeIntervalSince(clock.now))))
    }

    public func timerFired() {
        guard shouldEnforceSafetyGuards, activeDisableRetry == nil, !disableRetryExhaustedOrHalted else { return }
        evaluateTimerExpiryIfNeeded(forceIfDeadlineSet: true)
    }

    private func armTimer(minutes: Int, source: TimerSource) {
        let clamped = min(
            max(minutes, KeepWorkingConstants.customTimerMinMinutes),
            KeepWorkingConstants.customTimerMaxMinutes
        )
        timerDeadline = clock.now.addingTimeInterval(TimeInterval(clamped * 60))
        timerSource = source
    }

    private func clearTimer(resetPreset: Bool) {
        timerDeadline = nil
        timerSource = .none
        savedManualTimerDeadline = nil
        if resetPreset {
            activeTimerPreset = .off
        }
    }

    private func evaluateTimerExpiryIfNeeded(forceIfDeadlineSet: Bool = false) {
        guard let deadline = timerDeadline else { return }
        guard forceIfDeadlineSet || clock.now >= deadline else { return }

        let lang = resolvedLanguage
        let context = PendingDisableContext(
            retryKey: "timer-expiry",
            safetyReason: nil,
            thermalLevel: nil
        )
        let success = performSafetyDisable(
            context: context,
            intentSource: .timerExpired,
            onSuccessNotificationKey: "timer-expired",
            onSuccessMessage: L10n.notifyTimerExpired(lang),
            onFailureIssue: { .timerExpiryRestoreFailed($0) },
            onFailureMessage: { _ in L10n.notifyTimerExpireFailed(lang) }
        )
        if success {
            clearTimer(resetPreset: true)
        } else {
            // Keep deadline cleared from persisted intent so reboot won't re-arm,
            // while activeDisableRetry drives bounded retry.
            timerDeadline = nil
            timerSource = .none
            activeTimerPreset = .off
        }
    }

    // MARK: - Thermal Guard (Requirement 4)

    private func evaluateThermalGuard() {
        let lang = resolvedLanguage
        switch lastThermalLevel {
        case .nominal, .fair:
            seriousThermalSince = nil
            removeIssue(matching: { if case .thermalSeriousPending = $0 { return true }; return false })
        case .critical:
            seriousThermalSince = nil
            removeIssue(matching: { if case .thermalSeriousPending = $0 { return true }; return false })
            let context = PendingDisableContext(
                retryKey: "thermal-critical",
                safetyReason: .thermalCritical,
                thermalLevel: .critical
            )
            let restored = performSafetyDisable(
                context: context,
                intentSource: .safetyAutoOff(.thermalCritical),
                onSuccessNotificationKey: "thermal-critical",
                onSuccessMessage: L10n.notifyThermalStopped(level: .critical, lang: lang),
                onFailureIssue: { .safetyRestoreFailed(reason: .thermalCritical, detail: $0) },
                onFailureMessage: { detail in
                    L10n.notifyThermalRestoreFailed(level: .critical, detail: detail, lang: lang)
                }
            )
            if restored {
                addIssue(.thermalStopped(.critical))
            }
        case .serious:
            let now = clock.now
            if seriousThermalSince == nil {
                seriousThermalSince = now
                addIssue(.thermalSeriousPending)
            }
            if let started = seriousThermalSince,
               now.timeIntervalSince(started) >= settings.seriousThermalDebounceSeconds
            {
                seriousThermalSince = nil
                removeIssue(matching: { if case .thermalSeriousPending = $0 { return true }; return false })
                let context = PendingDisableContext(
                    retryKey: "thermal-serious",
                    safetyReason: .thermalSerious,
                    thermalLevel: .serious
                )
                let restored = performSafetyDisable(
                    context: context,
                    intentSource: .safetyAutoOff(.thermalSerious),
                    onSuccessNotificationKey: "thermal-serious",
                    onSuccessMessage: L10n.notifyThermalStopped(level: .serious, lang: lang),
                    onFailureIssue: { .safetyRestoreFailed(reason: .thermalSerious, detail: $0) },
                    onFailureMessage: { detail in
                        L10n.notifyThermalRestoreFailed(level: .serious, detail: detail, lang: lang)
                    }
                )
                if restored {
                    addIssue(.thermalStopped(.serious))
                }
            }
        }
    }

    // MARK: - Power Transitions, Battery Floor & Low Power Mode (Requirement 5)

    private func evaluatePowerTransitionAndBatteryGuards() {
        let lang = resolvedLanguage
        let currentSource = lastBattery.powerSource

        // Handle AC -> Battery transition.
        if previousPowerSource == .acPower && currentSource == .batteryPower {
            switch settings.unplugPolicy {
            case .restoreSleep:
                let context = PendingDisableContext(
                    retryKey: "unplug-restore",
                    safetyReason: .unpluggedRestoreSleep,
                    thermalLevel: nil
                )
                _ = performSafetyDisable(
                    context: context,
                    intentSource: .safetyAutoOff(.unpluggedRestoreSleep),
                    onSuccessNotificationKey: "unplug-restore",
                    onSuccessMessage: L10n.notifyUnplugRestoreSleep(lang),
                    onFailureIssue: { .safetyRestoreFailed(reason: .unpluggedRestoreSleep, detail: $0) },
                    onFailureMessage: { detail in
                        L10n.notifySafetyRestoreFailed(reason: .unpluggedRestoreSleep, detail: detail, lang: lang)
                    }
                )
                return
            case .timed(let minutes):
                let unplugDeadline = clock.now.addingTimeInterval(TimeInterval(minutes * 60))
                if let existing = timerDeadline, timerSource == .manual, unplugDeadline < existing {
                    savedManualTimerDeadline = existing
                    timerDeadline = unplugDeadline
                    timerSource = .unplugPolicy
                    sessionState.persistedTimerDeadline = timerDeadline
                    sessionState.persistedTimerSource = timerSource
                    store.saveSessionState(sessionState)
                    sendThrottledNotification(
                        key: "unplug-timed",
                        body: L10n.notifyUnplugTimed(minutes: minutes, lang: lang)
                    )
                } else if timerDeadline == nil {
                    timerDeadline = unplugDeadline
                    timerSource = .unplugPolicy
                    sessionState.persistedTimerDeadline = timerDeadline
                    sessionState.persistedTimerSource = timerSource
                    store.saveSessionState(sessionState)
                    sendThrottledNotification(
                        key: "unplug-timed",
                        body: L10n.notifyUnplugTimed(minutes: minutes, lang: lang)
                    )
                }
            case .continueOnBattery:
                break
            }
        }

        // Handle Battery -> AC transition: cancel temporary unplug timer, preserve/restore manual timer.
        if previousPowerSource == .batteryPower && currentSource == .acPower {
            if timerSource == .unplugPolicy {
                if let savedManual = savedManualTimerDeadline, savedManual > clock.now {
                    timerDeadline = savedManual
                    timerSource = .manual
                    savedManualTimerDeadline = nil
                } else {
                    clearTimer(resetPreset: false)
                }
                sessionState.persistedTimerDeadline = timerDeadline
                sessionState.persistedTimerSource = timerSource
                store.saveSessionState(sessionState)
            }
            consecutiveUnknownBatteryReads = 0
            removeIssue(matching: { if case .batteryUnknown = $0 { return true }; return false })
        }

        // Desktop / AC without battery -> healthy, no battery floor evaluation needed.
        if lastBattery.isDesktopNoBattery || lastBattery.isOnAC {
            consecutiveUnknownBatteryReads = 0
            removeIssue(matching: { if case .batteryUnknown = $0 { return true }; return false })
            return
        }

        // On battery or completely unknown power/battery state: NEVER assume 100%!
        guard let percent = lastBattery.percent else {
            consecutiveUnknownBatteryReads += 1
            addIssue(.batteryUnknown)
            if consecutiveUnknownBatteryReads >= settings.unknownBatteryCutoffThreshold {
                let context = PendingDisableContext(
                    retryKey: "unknown-battery",
                    safetyReason: .unknownBattery,
                    thermalLevel: nil
                )
                _ = performSafetyDisable(
                    context: context,
                    intentSource: .safetyAutoOff(.unknownBattery),
                    onSuccessNotificationKey: "unknown-battery-cutoff",
                    onSuccessMessage: L10n.notifyUnknownBatteryCutoff(lang),
                    onFailureIssue: { .safetyRestoreFailed(reason: .unknownBattery, detail: $0) },
                    onFailureMessage: { detail in
                        L10n.notifySafetyRestoreFailed(reason: .unknownBattery, detail: detail, lang: lang)
                    }
                )
            }
            return
        }

        consecutiveUnknownBatteryReads = 0
        removeIssue(matching: { if case .batteryUnknown = $0 { return true }; return false })

        // Only enforce battery discharging protections when on battery power.
        guard lastBattery.isOnBattery else { return }

        // Hard battery floor ALWAYS wins — even over userForcedOn!
        if percent <= settings.batteryFloorPercent {
            let context = PendingDisableContext(
                retryKey: "battery-floor",
                safetyReason: .batteryFloor,
                thermalLevel: nil
            )
            _ = performSafetyDisable(
                context: context,
                intentSource: .safetyAutoOff(.batteryFloor),
                onSuccessNotificationKey: "battery-floor",
                onSuccessMessage: L10n.notifyBatteryFloor(
                    percent: percent,
                    floor: settings.batteryFloorPercent,
                    lang: lang
                ),
                onFailureIssue: { .safetyRestoreFailed(reason: .batteryFloor, detail: $0) },
                onFailureMessage: { detail in
                    L10n.notifySafetyRestoreFailed(reason: .batteryFloor, detail: detail, lang: lang)
                }
            )
            return
        }

        // Low Power Mode auto-off on battery (unless user explicitly forced ON above floor).
        if lastLowPowerMode && !userForcedOn {
            let context = PendingDisableContext(
                retryKey: "low-power-mode",
                safetyReason: .lowPowerMode,
                thermalLevel: nil
            )
            _ = performSafetyDisable(
                context: context,
                intentSource: .safetyAutoOff(.lowPowerMode),
                onSuccessNotificationKey: "low-power-mode",
                onSuccessMessage: L10n.notifyLowPowerMode(lang),
                onFailureIssue: { .safetyRestoreFailed(reason: .lowPowerMode, detail: $0) },
                onFailureMessage: { detail in
                    L10n.notifySafetyRestoreFailed(reason: .lowPowerMode, detail: detail, lang: lang)
                }
            )
        }
    }

    // MARK: - Safe Disable & Controlled Retry / Throttle

    @discardableResult
    private func performSafetyDisable(
        context: PendingDisableContext,
        intentSource: EnableIntentSource,
        onSuccessNotificationKey: String,
        onSuccessMessage: String,
        onFailureIssue: (String) -> HealthIssue,
        onFailureMessage: (String) -> String
    ) -> Bool {
        userForcedOn = false
        clearTimer(resetPreset: false)
        sessionState.lastExplicitEnableIntent = false
        sessionState.lastIntentSource = intentSource
        sessionState.persistedTimerDeadline = nil
        sessionState.persistedTimerSource = .none

        let writeResult = powerManager.setDisableSleep(false)
        let verify = powerManager.readSleepDisabled()
        updateObservedState(from: verify)

        if writeResult == .ok && verify.isKnownOff {
            sessionState.appManagedSleepDisabled = false
            sessionState.priorExternalSleepDisabled = nil
            store.saveSessionState(sessionState)
            clearTransientFailureIssues()
            disableRetryCount = 0
            nextAllowedDisableRetryAt = nil
            activeDisableRetry = nil
            exhaustedDisableContext = nil
            disableRetryExhaustedOrHalted = false
            lastStatusMessage = onSuccessMessage
            sendThrottledNotification(key: onSuccessNotificationKey, body: onSuccessMessage)
            return true
        }

        // Restoration did NOT succeed/verify OFF: keep appManagedSleepDisabled = true and NEVER claim success!
        store.saveSessionState(sessionState)

        if writeResult == .grantMissing {
            // Do NOT retry when grant is revoked — halt immediately and alert clearly.
            grantRevokedHalted = true
            disableRetryExhaustedOrHalted = true
            activeDisableRetry = nil
            exhaustedDisableContext = context
            nextAllowedDisableRetryAt = nil
            addIssue(.grantRevoked)
            let detail = describeCommandFailure(writeResult, verify: verify)
            addIssue(onFailureIssue(detail))
            let msg = L10n.notifySafetyRestoreGrantRevoked(reason: context.safetyReason, lang: resolvedLanguage)
            lastStatusMessage = msg
            sendThrottledNotification(key: "grant-revoked-\(context.retryKey)", body: msg)
            return false
        }

        let detail = describeCommandFailure(writeResult, verify: verify)
        addIssue(onFailureIssue(detail))
        if writeResult == .ok {
            addIssue(.stateMismatch(expectedOn: false, observed: verify))
        } else {
            addIssue(.commandFailed(detail))
        }
        scheduleNextDisableRetry(context: context)
        let failureMsg = onFailureMessage(detail)
        lastStatusMessage = failureMsg
        sendThrottledNotification(key: "disable-failed-\(context.retryKey)", body: failureMsg)
        return false
    }

    private func scheduleNextDisableRetry(context: PendingDisableContext) {
        guard !grantRevokedHalted else {
            activeDisableRetry = nil
            exhaustedDisableContext = context
            disableRetryExhaustedOrHalted = true
            nextAllowedDisableRetryAt = nil
            return
        }
        if disableRetryCount < settings.maxRetryAttempts {
            let multiplier = pow(2.0, Double(disableRetryCount))
            let backoff = settings.retryBaseBackoffSeconds * multiplier
            activeDisableRetry = context
            exhaustedDisableContext = nil
            disableRetryExhaustedOrHalted = false
            nextAllowedDisableRetryAt = clock.now.addingTimeInterval(backoff)
        } else {
            // Retry budget exhausted — halt automatic retries to prevent infinite loops while preserving failure alert.
            activeDisableRetry = nil
            exhaustedDisableContext = context
            disableRetryExhaustedOrHalted = true
            nextAllowedDisableRetryAt = nil
        }
    }

    private func attemptBoundedDisableRetry(context: PendingDisableContext, currentRead: SleepDisabledReadResult) {
        if currentRead.isKnownOff {
            completeVerifiedRecovery(context: context)
            return
        }
        guard !grantRevokedHalted else {
            activeDisableRetry = nil
            exhaustedDisableContext = context
            disableRetryExhaustedOrHalted = true
            nextAllowedDisableRetryAt = nil
            return
        }
        guard let nextRetry = nextAllowedDisableRetryAt, clock.now >= nextRetry else {
            return
        }
        guard disableRetryCount < settings.maxRetryAttempts else {
            activeDisableRetry = nil
            exhaustedDisableContext = context
            disableRetryExhaustedOrHalted = true
            nextAllowedDisableRetryAt = nil
            return
        }

        disableRetryCount += 1
        let writeResult = powerManager.setDisableSleep(false)
        let verify = powerManager.readSleepDisabled()
        updateObservedState(from: verify)

        if writeResult == .ok && verify.isKnownOff {
            completeVerifiedRecovery(context: context)
            return
        }

        if writeResult == .grantMissing {
            grantRevokedHalted = true
            disableRetryExhaustedOrHalted = true
            activeDisableRetry = nil
            exhaustedDisableContext = context
            nextAllowedDisableRetryAt = nil
            addIssue(.grantRevoked)
            let msg = L10n.notifySafetyRestoreGrantRevoked(reason: context.safetyReason, lang: resolvedLanguage)
            lastStatusMessage = msg
            sendThrottledNotification(key: "grant-revoked-\(context.retryKey)", body: msg)
            return
        }

        let detail = describeCommandFailure(writeResult, verify: verify)
        if writeResult == .ok {
            addIssue(.stateMismatch(expectedOn: false, observed: verify))
        } else {
            addIssue(.commandFailed(detail))
        }
        scheduleNextDisableRetry(context: context)
    }

    private func completeVerifiedRecovery(context: PendingDisableContext?) {
        let lang = resolvedLanguage
        sessionState.appManagedSleepDisabled = false
        sessionState.priorExternalSleepDisabled = nil
        store.saveSessionState(sessionState)
        disableRetryCount = 0
        nextAllowedDisableRetryAt = nil
        activeDisableRetry = nil
        exhaustedDisableContext = nil
        disableRetryExhaustedOrHalted = false
        grantRevokedHalted = false
        clearTransientFailureIssues()
        if let level = context?.thermalLevel {
            addIssue(.thermalStopped(level))
        }
        let msg = L10n.notifySafetyRestoreRecovered(reason: context?.safetyReason, lang: lang)
        lastStatusMessage = msg
        let key = "disable-recovered-\(context?.retryKey ?? "general")"
        sendThrottledNotification(key: key, body: msg)
    }

    // MARK: - Exit Safety (Requirement 3)

    /// Called on normal user-initiated Quit. Clears user intent so next launch will NOT
    /// auto-restore, stops timers, restores prior real sleep state, and verifies the result.
    public func prepareForUserQuit() -> ExitCleanupOutcome {
        clearTimer(resetPreset: false)
        userForcedOn = false
        sessionState.lastExplicitEnableIntent = false
        sessionState.lastIntentSource = .userQuit
        sessionState.persistedTimerDeadline = nil
        sessionState.persistedTimerSource = .none

        return restoreOnExitIfManaged()
    }

    /// Called on OS logout/reboot (`NSWorkspace.willPowerOffNotification`). Restores runtime
    /// sleep safely while preserving explicit user intent & timer deadline for optional login auto-restore.
    public func prepareForSystemShutdown() -> ExitCleanupOutcome {
        // Preserve lastExplicitEnableIntent, lastIntentSource, and persistedTimerDeadline.
        sessionState.persistedTimerDeadline = timerDeadline
        sessionState.persistedTimerSource = timerSource
        return restoreOnExitIfManaged()
    }

    private func restoreOnExitIfManaged() -> ExitCleanupOutcome {
        // Do NOT clobber third-party settings that existed before KeepWorking enabled sleep prevention.
        if sessionState.priorExternalSleepDisabled == true || !sessionState.appManagedSleepDisabled {
            store.saveSessionState(sessionState)
            return .cleanNoChangeNeeded
        }

        let writeResult = powerManager.setDisableSleep(false)
        let verify = powerManager.readSleepDisabled()
        updateObservedState(from: verify)

        if writeResult == .ok && verify.isKnownOff {
            sessionState.appManagedSleepDisabled = false
            sessionState.priorExternalSleepDisabled = nil
            store.saveSessionState(sessionState)
            return .cleanRestored
        }

        // Failure: NEVER pretend success. Keep appManagedSleepDisabled = true so next launch recovers it.
        sessionState.appManagedSleepDisabled = true
        store.saveSessionState(sessionState)
        let reason = describeCommandFailure(writeResult, verify: verify)
        if writeResult == .grantMissing {
            addIssue(.grantRevoked)
        }
        addIssue(.exitRestoreFailed(reason))
        return .failedToRestore(
            reason: reason,
            observed: verify,
            manualCommand: KeepWorkingConstants.manualRestoreCommand
        )
    }

    // MARK: - Optional Read-Only Network & AI App Monitors (Requirement 6)

    public func refreshOptionalMonitors() {
        guard let provider = monitorProvider else { return }

        if settings.networkMonitoringEnabled {
            processNetworkSnapshot(provider.currentNetworkStatus())
        } else {
            lastNetworkStatus = nil
            lastAlertedNetworkOnline = nil
            removeIssue(matching: { if case .networkOffline = $0 { return true }; return false })
        }

        if settings.appMonitoringEnabled {
            let processes = provider.runningProcesses()
            processWatchedApps(running: processes)
        } else {
            watchedAppStatuses = []
            lastKnownAppRunning = [:]
            removeIssue(matching: { if case .watchedAppStopped = $0 { return true }; return false })
        }
    }

    private func processNetworkSnapshot(_ status: NetworkStatusSnapshot) {
        let lang = resolvedLanguage
        lastNetworkStatus = status
        let isOnline = status.isOnline

        if isOnline {
            removeIssue(matching: { if case .networkOffline = $0 { return true }; return false })
            if lastAlertedNetworkOnline == false {
                sendThrottledNotification(key: "network-restored", body: L10n.notifyNetworkRestored(lang))
            }
            lastAlertedNetworkOnline = true
        } else if status.state == .unsatisfied || status.state == .requiresConnection {
            addIssue(.networkOffline)
            if lastAlertedNetworkOnline != false {
                sendThrottledNotification(key: "network-offline", body: L10n.notifyNetworkOffline(lang))
            }
            lastAlertedNetworkOnline = false
        }
    }

    private func processWatchedApps(running: [RunningProcessEntry]) {
        let lang = resolvedLanguage
        let enabledSpecs = settings.watchedApps.filter(\.enabled)
        var statuses: [WatchedAppStatus] = []

        for spec in enabledSpecs {
            let isRunning = isSpecRunning(spec, in: running)
            statuses.append(WatchedAppStatus(spec: spec, isRunning: isRunning))

            let safeName = KeepWorkingParsers.sanitizeProcessName(spec.displayName)
            let displayName = safeName.isEmpty ? spec.id : safeName
            let previous = lastKnownAppRunning[spec.id]

            if previous == true && !isRunning {
                addIssue(.watchedAppStopped(name: displayName))
                sendThrottledNotification(
                    key: "app-stopped-\(spec.id)",
                    body: L10n.notifyWatchedAppStopped(appName: displayName, lang: lang)
                )
            } else if isRunning {
                removeIssue(matching: {
                    if case .watchedAppStopped(let name) = $0 { return name == displayName }
                    return false
                })
            }
            lastKnownAppRunning[spec.id] = isRunning
        }

        watchedAppStatuses = statuses
    }

    private func isSpecRunning(_ spec: WatchedAppSpec, in running: [RunningProcessEntry]) -> Bool {
        let targetBundle = spec.bundleIdentifier?.lowercased()
        let targetNames = Set(spec.processNames.map { KeepWorkingParsers.sanitizeProcessName($0).lowercased() }.filter { !$0.isEmpty })

        for proc in running {
            if let targetBundle = targetBundle,
               let procBundle = proc.bundleIdentifier?.lowercased(),
               procBundle == targetBundle
            {
                return true
            }
            let procName = KeepWorkingParsers.sanitizeProcessName(proc.name).lowercased()
            if !procName.isEmpty && targetNames.contains(procName) {
                return true
            }
        }
        return false
    }

    // MARK: - Settings Mutators & Explicit Sleepless Migration (Requirements 5, 6, 8)

    public func setBatteryFloor(_ percent: Int) {
        let clamped = min(max(percent, KeepWorkingConstants.batteryFloorMin), KeepWorkingConstants.batteryFloorMax)
        settings.batteryFloorPercent = clamped
        store.saveSettings(settings)
        refreshFloorWarningIssue()
    }

    public func setUnplugPolicy(_ policy: UnplugPolicy) {
        settings.unplugPolicy = policy.sanitized
        store.saveSettings(settings)
    }

    public func setAutoRestoreAtLogin(_ enabled: Bool) {
        settings.autoRestoreAtLogin = enabled
        store.saveSettings(settings)
    }

    public func setLanguage(_ language: AppLanguage) {
        settings.language = language
        store.saveSettings(settings)
    }

    public func setNetworkMonitoring(_ enabled: Bool) {
        settings.networkMonitoringEnabled = enabled
        store.saveSettings(settings)
        refreshOptionalMonitors()
    }

    public func setAppMonitoring(_ enabled: Bool) {
        settings.appMonitoringEnabled = enabled
        store.saveSettings(settings)
        refreshOptionalMonitors()
    }

    public func setWatchedAppEnabled(id: String, enabled: Bool) {
        guard let idx = settings.watchedApps.firstIndex(where: { $0.id == id }) else { return }
        settings.watchedApps[idx].enabled = enabled
        if !enabled {
            lastKnownAppRunning.removeValue(forKey: id)
        }
        store.saveSettings(settings)
        refreshOptionalMonitors()
    }

    @discardableResult
    public func addCustomWatchedApp(rawName: String) -> WatchedAppSpec? {
        let sanitized = KeepWorkingParsers.sanitizeProcessName(rawName)
        guard !sanitized.isEmpty else { return nil }
        let id = "custom-\(sanitized.lowercased())"
        if let existingIdx = settings.watchedApps.firstIndex(where: { $0.id == id }) {
            settings.watchedApps[existingIdx].enabled = true
            store.saveSettings(settings)
            refreshOptionalMonitors()
            return settings.watchedApps[existingIdx]
        }
        let spec = WatchedAppSpec(
            id: id,
            displayName: sanitized,
            bundleIdentifier: nil,
            processNames: [sanitized],
            enabled: true
        )
        settings.watchedApps.append(spec)
        store.saveSettings(settings)
        refreshOptionalMonitors()
        return spec
    }

    public func removeWatchedApp(id: String) {
        settings.watchedApps.removeAll(where: { $0.id == id })
        lastKnownAppRunning.removeValue(forKey: id)
        store.saveSettings(settings)
        refreshOptionalMonitors()
    }

    /// Explicitly opt-in migration from original Sleepless settings.
    /// NEVER reads other software data unless `userConfirmed == true`.
    public func migrateFromSleepless(userConfirmed: Bool) -> MigrationOutcome {
        let lang = resolvedLanguage
        guard userConfirmed else {
            return MigrationOutcome(
                migrated: false,
                appliedFloorPercent: nil,
                safetyWarning: false,
                message: L10n.migrationNotConfirmed(lang)
            )
        }
        guard let legacy = legacyReader?.readLegacySleeplessSettings(),
              let legacyFloor = legacy.batteryFloorPercent
        else {
            return MigrationOutcome(
                migrated: false,
                appliedFloorPercent: nil,
                safetyWarning: false,
                message: L10n.migrationNoData(lang)
            )
        }
        let clamped = min(max(legacyFloor, KeepWorkingConstants.batteryFloorMin), KeepWorkingConstants.batteryFloorMax)
        settings.batteryFloorPercent = clamped
        store.saveSettings(settings)
        refreshFloorWarningIssue()
        let warn = clamped < KeepWorkingConstants.batteryFloorLowWarningThreshold
        let msg = L10n.migrationSucceeded(floor: clamped, warning: warn, lang: lang)
        lastStatusMessage = msg
        return MigrationOutcome(
            migrated: true,
            appliedFloorPercent: clamped,
            safetyWarning: warn,
            message: msg
        )
    }

    // MARK: - Internal Helpers

    private func sampleSystemMetrics() {
        let newBattery = metrics.readBattery()
        if lastBattery.powerSource != .unknown {
            previousPowerSource = lastBattery.powerSource
        } else if previousPowerSource == nil {
            previousPowerSource = newBattery.powerSource
        }
        lastBattery = newBattery
        lastLowPowerMode = metrics.isLowPowerModeEnabled()
        lastThermalLevel = metrics.thermalLevel()
    }

    private func updateObservedState(from result: SleepDisabledReadResult) {
        removeIssue(matching: {
            switch $0 {
            case .pmsetReadFailed, .pmsetParseError: return true
            default: return false
            }
        })
        switch result {
        case .enabled:
            observedState = .on
        case .disabled, .absent:
            observedState = .off
        case .parseError(let detail):
            observedState = .unknown(reason: detail)
            addIssue(.pmsetParseError(detail))
        case .commandFailed(let code, let stderr):
            let reason = "exit \(code): \(stderr)"
            observedState = .unknown(reason: reason)
            addIssue(.pmsetReadFailed(reason))
        }
    }

    private func computeGlyph() -> MenuBarGlyphState {
        if observedState.isUnknown || hasSevereHealthIssue() {
            return .warning
        }
        guard observedState.isOn else { return .off }
        if lastBattery.isOnBattery && (lastBattery.isDischarging || lastBattery.percent != nil) {
            return .armed
        }
        return .on
    }

    private func hasSevereHealthIssue() -> Bool {
        for issue in healthIssues {
            switch issue {
            case .pmsetReadFailed, .pmsetParseError, .grantRevoked, .stateMismatch,
                 .externalStatePreexisting, .batteryUnknown, .thermalSeriousPending,
                 .thermalStopped, .safetyRestoreFailed, .timerExpiryRestoreFailed,
                 .leftoverRecoveryFailed, .exitRestoreFailed:
                return true
            default:
                continue
            }
        }
        return false
    }

    private func refreshFloorWarningIssue() {
        removeIssue(matching: { if case .lowFloorWarning = $0 { return true }; return false })
        if settings.batteryFloorPercent < KeepWorkingConstants.batteryFloorLowWarningThreshold {
            addIssue(.lowFloorWarning(percent: settings.batteryFloorPercent))
        }
    }

    private func clearTransientFailureIssues() {
        removeIssue(matching: {
            switch $0 {
            case .grantMissing, .grantRevoked, .commandFailed, .stateMismatch,
                 .externalStateDisabled, .safetyRestoreFailed, .timerExpiryRestoreFailed,
                 .exitRestoreFailed:
                return true
            default:
                return false
            }
        })
    }

    private func addIssue(_ issue: HealthIssue) {
        if !healthIssues.contains(issue) {
            healthIssues.append(issue)
        }
    }

    private func removeIssue(matching predicate: (HealthIssue) -> Bool) {
        healthIssues.removeAll(where: predicate)
    }

    private func describeReadResult(_ result: SleepDisabledReadResult) -> String {
        switch result {
        case .enabled: return "enabled"
        case .disabled: return "disabled"
        case .absent: return "absent"
        case .parseError(let detail): return "parse error: \(detail)"
        case .commandFailed(let code, let stderr): return "exit \(code): \(stderr)"
        }
    }

    private func describeCommandFailure(_ write: PrivilegedCommandResult, verify: SleepDisabledReadResult) -> String {
        switch write {
        case .grantMissing:
            return "passwordless grant missing"
        case .failed(let code, let message):
            return "sudo/pmset failed (\(code)): \(message)"
        case .ok:
            return "verification mismatch (observed: \(describeReadResult(verify)))"
        }
    }

    private func sendThrottledNotification(key: String, body: String) {
        let now = clock.now
        if let lastSent = lastNotificationTimes[key],
           now.timeIntervalSince(lastSent) < settings.anomalyNotificationCooldownSeconds
        {
            return
        }
        lastNotificationTimes[key] = now
        notifications.notify(title: KeepWorkingConstants.appName, body: body)
    }
}
