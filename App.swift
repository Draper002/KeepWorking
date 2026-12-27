// App.swift — KeepWorking macOS AppKit shell and system adapters.
// Derived from Sleepless (MIT License, Copyright (c) 2026 Adam Boudjemaa,
// https://github.com/Aboudjem/Sleepless, baseline 2a690e50724ffc17440ef58e5e0c9f69c82452fa).
// KeepWorking modifications Copyright (c) 2026 Draper (https://github.com/Draper002/KeepWorking).
//
// Core state machine, parsers, localization, and safety invariants live in
// Sources/KeepWorkingCore/*.swift so they can be verified by unprivileged automated tests.
// This file provides thin macOS adapters (pmset/sudo, ProcessInfo thermal & LPM,
// NWPathMonitor, NSWorkspace, UserDefaults, SMAppService) and the native menu-bar popover UI.
//
// Build (Command Line Tools `swiftc`, no Xcode project required):
//   swiftc -O -parse-as-library -target arm64-apple-macos26.0 \
//          -framework AppKit -framework ServiceManagement -framework Network \
//          Sources/KeepWorkingCore/*.swift App.swift -o KeepWorking

import AppKit
import Foundation
import Network
import ServiceManagement

// MARK: - Tunables
private let pollIntervalSeconds: TimeInterval = 30

// MARK: - Safe Subprocess Runner (argv array only, never shell strings)
private enum MacProcessRunner {
    static func runCapture(
        _ launchPath: String,
        _ args: [String]
    ) -> (exit: Int32, out: String, err: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"
        env["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
        process.environment = env
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            NSLog("KeepWorking: failed to launch %@: %@", launchPath, error.localizedDescription)
            return (-1, "", "launch failed: \(error.localizedDescription)")
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (
            process.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    }
}

// MARK: - macOS Dependency Adapters

private final class MacPowerManager: PowerManagerProtocol {
    func readSleepDisabled() -> SleepDisabledReadResult {
        let res = MacProcessRunner.runCapture("/usr/bin/pmset", ["-g"])
        return KeepWorkingParsers.parseSleepDisabled(
            exitCode: res.exit,
            stdout: res.out,
            stderr: res.err
        )
    }

    func setDisableSleep(_ enabled: Bool) -> PrivilegedCommandResult {
        // Strictly matches the two-command NOPASSWD sudoers drop-in. Never prompts on TTY.
        let res = MacProcessRunner.runCapture(
            "/usr/bin/sudo",
            ["-n", "/usr/bin/pmset", "-a", "disablesleep", enabled ? "1" : "0"]
        )
        return KeepWorkingParsers.classifySudoResult(exitCode: res.exit, stderr: res.err)
    }
}

private final class MacSystemMetrics: SystemMetricsProtocol {
    func readBattery() -> BatterySnapshot {
        let res = MacProcessRunner.runCapture("/usr/bin/pmset", ["-g", "batt"])
        return KeepWorkingParsers.parseBatteryStatus(
            exitCode: res.exit,
            stdout: res.out,
            stderr: res.err
        )
    }

    func isLowPowerModeEnabled() -> Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    func thermalLevel() -> ThermalLevel {
        MacSystemMetrics.mapThermalState(ProcessInfo.processInfo.thermalState)
    }

    func bootSessionID() -> String? {
        let res = MacProcessRunner.runCapture("/usr/sbin/sysctl", ["-n", "kern.bootsessionuuid"])
        guard res.exit == 0 else { return nil }
        let trimmed = res.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func mapThermalState(_ state: ProcessInfo.ThermalState) -> ThermalLevel {
        switch state {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .serious
        }
    }
}

private final class MacMonitorProvider: @unchecked Sendable, MonitorProviderProtocol {
    private let lock = NSLock()
    private var pathMonitor: NWPathMonitor?
    private var latestNetwork: NetworkStatusSnapshot = .unknown
    private let monitorQueue = DispatchQueue(label: "com.draper002.KeepWorking.network-monitor")
    var onNetworkUpdate: (@Sendable (NetworkStatusSnapshot) -> Void)?

    func setNetworkMonitoringActive(_ active: Bool) {
        lock.lock()
        let currentlyRunning = (pathMonitor != nil)
        if active && !currentlyRunning {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                let snap = MacMonitorProvider.snapshot(from: path)
                self?.updateNetworkSnapshot(snap)
            }
            pathMonitor = monitor
            lock.unlock()
            monitor.start(queue: monitorQueue)
        } else if !active && currentlyRunning {
            let existing = pathMonitor
            pathMonitor = nil
            latestNetwork = .unknown
            lock.unlock()
            existing?.cancel()
        } else {
            lock.unlock()
        }
    }

    func stopAll() {
        setNetworkMonitoringActive(false)
    }

    private func updateNetworkSnapshot(_ snap: NetworkStatusSnapshot) {
        lock.lock()
        latestNetwork = snap
        let callback = onNetworkUpdate
        lock.unlock()
        callback?(snap)
    }

    func currentNetworkStatus() -> NetworkStatusSnapshot {
        lock.lock()
        let snap = latestNetwork
        lock.unlock()
        return snap
    }

    /// Read-only local app/process existence check. Uses NSWorkspace + `ps -axo comm=`
    /// (executable basename only — NEVER reads command-line arguments, env, or credentials).
    func runningProcesses() -> [RunningProcessEntry] {
        var entries: [RunningProcessEntry] = []
        for app in NSWorkspace.shared.runningApplications {
            let name = KeepWorkingParsers.sanitizeProcessName(app.localizedName ?? "")
            if !name.isEmpty || app.bundleIdentifier != nil {
                entries.append(RunningProcessEntry(name: name, bundleIdentifier: app.bundleIdentifier))
            }
        }
        let ps = MacProcessRunner.runCapture("/bin/ps", ["-axo", "comm="])
        if ps.exit == 0 {
            for line in ps.out.split(whereSeparator: \.isNewline) {
                let safe = KeepWorkingParsers.sanitizeProcessName(String(line))
                if !safe.isEmpty {
                    entries.append(RunningProcessEntry(name: safe, bundleIdentifier: nil))
                }
            }
        }
        return entries
    }

    private static func snapshot(from path: NWPath) -> NetworkStatusSnapshot {
        let state: NetworkPathState
        switch path.status {
        case .satisfied: state = .satisfied
        case .unsatisfied: state = .unsatisfied
        case .requiresConnection: state = .requiresConnection
        @unknown default: state = .unknown
        }

        let iface: NetworkInterfaceKind
        if path.usesInterfaceType(.wiredEthernet) {
            iface = .wired
        } else if path.usesInterfaceType(.wifi) {
            iface = .wifi
        } else if path.usesInterfaceType(.cellular) {
            iface = .cellular
        } else if state == .satisfied {
            iface = .other
        } else {
            iface = .none
        }

        return NetworkStatusSnapshot(
            state: state,
            interfaceKind: iface,
            isConstrained: path.isConstrained,
            isExpensive: path.isExpensive
        )
    }
}

private final class UserDefaultsStateStore: StateStoreProtocol {
    private let defaults: UserDefaults
    private let settingsKey = "keepworking.settings.v1"
    private let sessionKey = "keepworking.session.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func loadSettings() -> KeepWorkingSettings {
        guard let data = defaults.data(forKey: settingsKey),
              let decoded = try? JSONDecoder().decode(KeepWorkingSettings.self, from: data)
        else {
            return KeepWorkingSettings()
        }
        return decoded
    }

    func saveSettings(_ settings: KeepWorkingSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: settingsKey)
        }
    }

    func loadSessionState() -> PersistedSessionState {
        guard let data = defaults.data(forKey: sessionKey),
              let decoded = try? JSONDecoder().decode(PersistedSessionState.self, from: data)
        else {
            return PersistedSessionState()
        }
        return decoded
    }

    func saveSessionState(_ state: PersistedSessionState) {
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: sessionKey)
        }
    }
}

private final class MacLegacySleeplessReader: LegacySettingsReaderProtocol {
    /// Strictly read-only, invoked ONLY after explicit user consent.
    func readLegacySleeplessSettings() -> LegacySleeplessSettings? {
        guard let suite = UserDefaults(suiteName: KeepWorkingConstants.legacySleeplessBundleIdentifier) else {
            return nil
        }
        guard let floor = suite.object(forKey: KeepWorkingConstants.legacyBatteryFloorKey) as? Int else {
            return nil
        }
        return LegacySleeplessSettings(batteryFloorPercent: floor)
    }
}

private final class MacNotificationSink: NotificationSinkProtocol {
    func notify(title: String, body: String) {
        let safeTitle = KeepWorkingParsers.escapeForAppleScript(title)
        let safeBody = KeepWorkingParsers.escapeForAppleScript(body)
        let script = "display notification \"\(safeBody)\" with title \"\(safeTitle)\" sound name \"Tink\""
        _ = MacProcessRunner.runCapture("/usr/bin/osascript", ["-e", script])
    }
}

// MARK: - Menu-Bar Coffee Cup Glyph (Monochrome Template SF Symbols)

private func makeCupGlyph(_ glyph: MenuBarGlyphState) -> NSImage {
    let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular).applying(.init(scale: .medium))
    let baseName: String
    switch glyph {
    case .off: baseName = "cup.and.saucer"
    case .on, .armed: baseName = "cup.and.heat.waves.fill"
    case .warning: baseName = "cup.and.saucer"
    }
    let base = NSImage(systemSymbolName: baseName, accessibilityDescription: KeepWorkingConstants.appName)?
        .withSymbolConfiguration(cfg)
        ?? NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: KeepWorkingConstants.appName)
        ?? NSImage()

    guard glyph == .armed || glyph == .warning else {
        base.isTemplate = true
        return base
    }

    let size = base.size
    guard size.width > 0, size.height > 0 else {
        base.isTemplate = true
        return base
    }

    let composed = NSImage(size: size)
    composed.lockFocus()
    base.draw(in: NSRect(origin: .zero, size: size))
    let d = max(size.height * 0.28, 4.5)
    let badgeRect = NSRect(x: size.width - d, y: size.height - d, width: d, height: d)
    if glyph == .armed {
        let dot = NSBezierPath(ovalIn: badgeRect)
        NSColor.black.setFill()
        dot.fill()
    } else {
        // Subtle warning triangle badge top-right while keeping the coffee-cup silhouette.
        let tri = NSBezierPath()
        tri.move(to: NSPoint(x: badgeRect.midX, y: badgeRect.maxY))
        tri.line(to: NSPoint(x: badgeRect.maxX, y: badgeRect.minY))
        tri.line(to: NSPoint(x: badgeRect.minX, y: badgeRect.minY))
        tri.close()
        NSColor.black.setFill()
        tri.fill()
    }
    composed.unlockFocus()
    composed.isTemplate = true
    return composed
}

// MARK: - Native Glass & Card Views

private final class FlippedView: NSView { override var isFlipped: Bool { true } }
private final class GlassView: NSVisualEffectView { override var isFlipped: Bool { true } }

private let brandAccent = NSColor(srgbRed: 139/255.0, green: 92/255.0, blue: 246/255.0, alpha: 1)
private let brandAccentSoft = NSColor(srgbRed: 167/255.0, green: 139/255.0, blue: 250/255.0, alpha: 1)

private final class CardView: NSView {
    var active = false { didSet { if active != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if active {
            layer?.backgroundColor = brandAccent.withAlphaComponent(dark ? 0.18 : 0.10).cgColor
            layer?.borderColor = brandAccent.withAlphaComponent(dark ? 0.60 : 0.45).cgColor
            layer?.borderWidth = 1
        } else {
            layer?.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.06)
                                           : NSColor.black.withAlphaComponent(0.045)).cgColor
            layer?.borderColor = (dark ? NSColor.white.withAlphaComponent(0.08)
                                       : NSColor.black.withAlphaComponent(0.06)).cgColor
            layer?.borderWidth = 1
        }
        layer?.cornerRadius = 11
        layer?.cornerCurve = .continuous
    }
}

// MARK: - AppDelegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var pollTimer: Timer?
    private var keepAwakeTimer: Timer?
    private var countdownTicker: Timer?
    private var clickMonitor: Any?
    private var thermalObserver: NSObjectProtocol?
    private var powerOffObserver: NSObjectProtocol?
    private var isSystemShuttingDown = false

    private let onGlyph = makeCupGlyph(.on)
    private let offGlyph = makeCupGlyph(.off)
    private let armedGlyph = makeCupGlyph(.armed)
    private let warningGlyph = makeCupGlyph(.warning)

    private let monitorProvider = MacMonitorProvider()
    private lazy var engine: KeepWorkingEngine = KeepWorkingEngine(
        clock: SystemClock(),
        powerManager: MacPowerManager(),
        metrics: MacSystemMetrics(),
        monitorProvider: monitorProvider,
        store: UserDefaultsStateStore(),
        legacyReader: MacLegacySleeplessReader(),
        notifications: MacNotificationSink()
    )

    // Popover & UI controls
    private let popover = NSPopover()
    private let popoverWidth: CGFloat = 368
    private let popoverHeight: CGFloat = 540

    private var headerMark: NSImageView!
    private var languageControl: NSSegmentedControl!
    private var mainCard: CardView!
    private var keepAwakeLabel: NSTextField!
    private var toggleSwitch: NSSwitch!
    private var captionLabel: NSTextField!
    private var powerSummaryLabel: NSTextField!
    private var thermalSummaryLabel: NSTextField!
    private var thermalDisclaimerLabel: NSTextField!
    private var statusBannerLabel: NSTextField!

    private var timerSectionLabel: NSTextField!
    private var timerPresetControl: NSSegmentedControl!
    private var customTimerField: NSTextField!
    private var customTimerApplyButton: NSButton!
    private var countdownLabel: NSTextField!

    private var powerSectionLabel: NSTextField!
    private var unplugPolicyLabel: NSTextField!
    private var unplugPolicyControl: NSSegmentedControl!
    private var floorLabel: NSTextField!
    private var floorValueLabel: NSTextField!
    private var floorSlider: NSSlider!
    private var floorWarningLabel: NSTextField!

    private var startupSectionLabel: NSTextField!
    private var loginLabel: NSTextField!
    private var loginSwitch: NSSwitch!
    private var autoRestoreLabel: NSTextField!
    private var autoRestoreSwitch: NSSwitch!

    private var monitorsSectionLabel: NSTextField!
    private var networkMonitorLabel: NSTextField!
    private var networkMonitorSwitch: NSSwitch!
    private var networkStatusLabel: NSTextField!
    private var appMonitorLabel: NSTextField!
    private var appMonitorSwitch: NSSwitch!
    private var watchedAppButtons: [String: NSButton] = [:]
    private var customAppField: NSTextField!
    private var customAppAddButton: NSButton!

    private var migrateButton: NSButton!
    private var quitButton: NSButton!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = offGlyph
            button.action = #selector(statusClicked)
            button.target = self
        }

        popover.behavior = .applicationDefined
        popover.animates = true
        popover.contentSize = NSSize(width: popoverWidth, height: popoverHeight)
        popover.contentViewController = makeContentController()

        monitorProvider.onNetworkUpdate = { [weak self] status in
            Task { @MainActor [weak self] in
                self?.engine.handleNetworkStatusChanged(status)
                self?.syncUI()
            }
        }

        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            let level = MacSystemMetrics.mapThermalState(ProcessInfo.processInfo.thermalState)
            Task { @MainActor [weak self] in
                self?.engine.handleThermalStateChanged(level)
                self?.rescheduleDeadlineTimer()
                self?.syncUI()
            }
        }

        powerOffObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isSystemShuttingDown = true
            }
        }

        monitorProvider.setNetworkMonitoringActive(engine.settings.networkMonitoringEnabled)
        engine.handleLaunch()
        rescheduleDeadlineTimer()
        syncUI()

        pollTimer = Timer.scheduledTimer(
            timeInterval: pollIntervalSeconds,
            target: self,
            selector: #selector(pollTick),
            userInfo: nil,
            repeats: true
        )
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        stopTimersAndMonitors()

        if isSystemShuttingDown {
            _ = engine.prepareForSystemShutdown()
            return .terminateNow
        }

        let outcome = engine.prepareForUserQuit()
        switch outcome {
        case .cleanRestored, .cleanNoChangeNeeded:
            return .terminateNow
        case .failedToRestore(let reason, _, let manualCommand):
            let lang = engine.resolvedLanguage
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = L10n.exitFailureAlertTitle(lang)
            alert.informativeText = L10n.exitFailureAlertBody(
                reason: reason,
                manualCommand: manualCommand,
                lang: lang
            )
            alert.addButton(withTitle: L10n.exitAlertRetry(lang))
            alert.addButton(withTitle: L10n.exitAlertCancel(lang))
            alert.addButton(withTitle: L10n.exitAlertQuitAnyway(lang))
            NSApp.activate(ignoringOtherApps: true)
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                let retryOutcome = engine.prepareForUserQuit()
                if case .failedToRestore = retryOutcome {
                    restartPollingAfterCancelledQuit()
                    syncUI()
                    return .terminateCancel
                }
                return .terminateNow
            } else if response == .alertSecondButtonReturn {
                restartPollingAfterCancelledQuit()
                syncUI()
                return .terminateCancel
            }
            return .terminateNow
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let obs = thermalObserver {
            NotificationCenter.default.removeObserver(obs)
            thermalObserver = nil
        }
        if let obs = powerOffObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            powerOffObserver = nil
        }
    }

    private func stopTimersAndMonitors() {
        pollTimer?.invalidate(); pollTimer = nil
        keepAwakeTimer?.invalidate(); keepAwakeTimer = nil
        countdownTicker?.invalidate(); countdownTicker = nil
        if let m = clickMonitor { NSEvent.removeMonitor(m); clickMonitor = nil }
        monitorProvider.stopAll()
    }

    private func restartPollingAfterCancelledQuit() {
        monitorProvider.setNetworkMonitoringActive(engine.settings.networkMonitoringEnabled)
        pollTimer = Timer.scheduledTimer(
            timeInterval: pollIntervalSeconds,
            target: self,
            selector: #selector(pollTick),
            userInfo: nil,
            repeats: true
        )
    }

    // MARK: - Popover Layout

    private func makeContentController() -> NSViewController {
        let W = popoverWidth
        let pad: CGFloat = 14
        let contentW = W - pad * 2
        let ci: CGFloat = 11
        let cw = contentW - ci * 2

        let root = GlassView(frame: NSRect(x: 0, y: 0, width: W, height: popoverHeight))
        root.material = .popover
        root.blendingMode = .behindWindow
        root.state = .followsWindowActiveState

        // Header bar (fixed at top)
        let mark = NSImageView(frame: NSRect(x: pad, y: 12, width: 18, height: 18))
        let headerCup = makeCupGlyph(.on)
        headerCup.isTemplate = true
        mark.image = headerCup
        mark.contentTintColor = .labelColor
        root.addSubview(mark)
        headerMark = mark

        let title = makeLabel(KeepWorkingConstants.appName, font: .systemFont(ofSize: 14, weight: .semibold), color: .labelColor)
        title.frame = NSRect(x: pad + 24, y: 12, width: 130, height: 20)
        root.addSubview(title)

        languageControl = NSSegmentedControl(
            labels: ["Sys", "中文", "EN"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(languageChanged(_:))
        )
        languageControl.controlSize = .small
        languageControl.segmentStyle = .automatic
        languageControl.sizeToFit()
        let lw = max(languageControl.frame.width, 132)
        languageControl.frame = NSRect(x: W - pad - lw, y: 11, width: lw, height: 22)
        root.addSubview(languageControl)

        // Scrollable cards container
        let scrollTop: CGFloat = 42
        let footerH: CGFloat = 42
        let scrollFrame = NSRect(x: 0, y: scrollTop, width: W, height: popoverHeight - scrollTop - footerH)
        let scrollView = NSScrollView(frame: scrollFrame)
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let doc = FlippedView(frame: NSRect(x: 0, y: 0, width: W, height: 760))
        let swProto = NSSwitch().intrinsicContentSize
        let swW = swProto.width > 0 ? swProto.width : 38
        let swH = swProto.height > 0 ? swProto.height : 21

        func makeCard(_ y: CGFloat, _ h: CGFloat) -> CardView {
            let c = CardView(frame: NSRect(x: pad, y: y, width: contentW, height: h))
            c.wantsLayer = true
            doc.addSubview(c)
            return c
        }

        var y: CGFloat = 4

        // CARD 1 — Main switch + power/thermal summary + health banner
        let c1H: CGFloat = 158
        let c1 = makeCard(y, c1H)
        mainCard = c1
        keepAwakeLabel = makeLabel("", font: .systemFont(ofSize: 13, weight: .medium), color: .labelColor)
        keepAwakeLabel.frame = NSRect(x: ci, y: ci, width: cw - swW - 8, height: 20)
        c1.addSubview(keepAwakeLabel)

        toggleSwitch = NSSwitch()
        toggleSwitch.target = self
        toggleSwitch.action = #selector(switchToggled(_:))
        toggleSwitch.frame = NSRect(x: contentW - ci - swW, y: ci, width: swW, height: swH)
        c1.addSubview(toggleSwitch)

        captionLabel = makeWrappingLabel("", font: .systemFont(ofSize: 11.5), color: .secondaryLabelColor, lines: 2)
        captionLabel.frame = NSRect(x: ci, y: ci + 26, width: cw, height: 32)
        c1.addSubview(captionLabel)

        powerSummaryLabel = makeLabel("", font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        powerSummaryLabel.frame = NSRect(x: ci, y: ci + 62, width: cw, height: 16)
        c1.addSubview(powerSummaryLabel)

        thermalSummaryLabel = makeLabel("", font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        thermalSummaryLabel.frame = NSRect(x: ci, y: ci + 80, width: cw, height: 16)
        c1.addSubview(thermalSummaryLabel)

        thermalDisclaimerLabel = makeWrappingLabel("", font: .systemFont(ofSize: 10), color: .tertiaryLabelColor, lines: 2)
        thermalDisclaimerLabel.frame = NSRect(x: ci, y: ci + 98, width: cw, height: 24)
        c1.addSubview(thermalDisclaimerLabel)

        statusBannerLabel = makeWrappingLabel("", font: .systemFont(ofSize: 10.5, weight: .medium), color: .systemOrange, lines: 2)
        statusBannerLabel.frame = NSRect(x: ci, y: ci + 124, width: cw, height: 26)
        c1.addSubview(statusBannerLabel)

        y += c1H + 10

        // CARD 2 — Timer presets + custom input + countdown
        let c2H: CGFloat = 112
        let c2 = makeCard(y, c2H)
        timerSectionLabel = makeLabel("", font: .systemFont(ofSize: 12.5, weight: .medium), color: .labelColor)
        timerSectionLabel.frame = NSRect(x: ci, y: ci, width: cw, height: 18)
        c2.addSubview(timerSectionLabel)

        timerPresetControl = NSSegmentedControl(
            labels: ["Off", "30m", "1h", "2h", "4h", "8h"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(timerPresetChanged(_:))
        )
        timerPresetControl.controlSize = .small
        timerPresetControl.segmentStyle = .automatic
        timerPresetControl.frame = NSRect(x: ci, y: ci + 24, width: cw, height: 22)
        c2.addSubview(timerPresetControl)

        customTimerField = NSTextField(frame: NSRect(x: ci, y: ci + 52, width: cw - 68, height: 22))
        customTimerField.controlSize = .small
        customTimerField.font = .systemFont(ofSize: 11.5)
        c2.addSubview(customTimerField)

        customTimerApplyButton = NSButton(title: "Apply", target: self, action: #selector(applyCustomTimer))
        customTimerApplyButton.controlSize = .small
        customTimerApplyButton.bezelStyle = .rounded
        customTimerApplyButton.frame = NSRect(x: contentW - ci - 62, y: ci + 52, width: 62, height: 22)
        c2.addSubview(customTimerApplyButton)

        countdownLabel = makeLabel("", font: .systemFont(ofSize: 11.5), color: .secondaryLabelColor)
        countdownLabel.frame = NSRect(x: ci, y: ci + 80, width: cw, height: 16)
        c2.addSubview(countdownLabel)

        y += c2H + 10

        // CARD 3 — Power mode & hard battery floor
        let c3H: CGFloat = 148
        let c3 = makeCard(y, c3H)
        powerSectionLabel = makeLabel("", font: .systemFont(ofSize: 12.5, weight: .medium), color: .labelColor)
        powerSectionLabel.frame = NSRect(x: ci, y: ci, width: cw, height: 18)
        c3.addSubview(powerSectionLabel)

        unplugPolicyLabel = makeLabel("", font: .systemFont(ofSize: 11.5), color: .secondaryLabelColor)
        unplugPolicyLabel.frame = NSRect(x: ci, y: ci + 22, width: cw, height: 16)
        c3.addSubview(unplugPolicyLabel)

        unplugPolicyControl = NSSegmentedControl(
            labels: ["Restore sleep", "Timer 60m", "Continue"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(unplugPolicyChanged(_:))
        )
        unplugPolicyControl.controlSize = .small
        unplugPolicyControl.segmentStyle = .automatic
        unplugPolicyControl.frame = NSRect(x: ci, y: ci + 42, width: cw, height: 22)
        c3.addSubview(unplugPolicyControl)

        floorLabel = makeLabel("", font: .systemFont(ofSize: 12), color: .labelColor)
        floorLabel.frame = NSRect(x: ci, y: ci + 72, width: cw - 52, height: 16)
        c3.addSubview(floorLabel)

        floorValueLabel = makeLabel("20%", font: .systemFont(ofSize: 12, weight: .semibold), color: .secondaryLabelColor)
        floorValueLabel.alignment = .right
        floorValueLabel.frame = NSRect(x: contentW - ci - 52, y: ci + 72, width: 52, height: 16)
        c3.addSubview(floorValueLabel)

        floorSlider = NSSlider(
            value: Double(engine.settings.batteryFloorPercent),
            minValue: Double(KeepWorkingConstants.batteryFloorMin),
            maxValue: Double(KeepWorkingConstants.batteryFloorMax),
            target: self,
            action: #selector(floorSliderChanged(_:))
        )
        floorSlider.isContinuous = true
        floorSlider.frame = NSRect(x: ci, y: ci + 92, width: cw, height: 20)
        c3.addSubview(floorSlider)

        floorWarningLabel = makeWrappingLabel("", font: .systemFont(ofSize: 10), color: .systemOrange, lines: 2)
        floorWarningLabel.frame = NSRect(x: ci, y: ci + 114, width: cw, height: 24)
        c3.addSubview(floorWarningLabel)

        y += c3H + 10

        // CARD 4 — Startup & Opt-In Auto-Restore
        let c4H: CGFloat = 92
        let c4 = makeCard(y, c4H)
        startupSectionLabel = makeLabel("", font: .systemFont(ofSize: 12.5, weight: .medium), color: .labelColor)
        startupSectionLabel.frame = NSRect(x: ci, y: ci, width: cw, height: 18)
        c4.addSubview(startupSectionLabel)

        loginLabel = makeLabel("", font: .systemFont(ofSize: 12), color: .labelColor)
        loginLabel.frame = NSRect(x: ci, y: ci + 24, width: cw - swW - 8, height: 20)
        c4.addSubview(loginLabel)

        loginSwitch = NSSwitch()
        loginSwitch.target = self
        loginSwitch.action = #selector(loginToggled(_:))
        loginSwitch.frame = NSRect(x: contentW - ci - swW, y: ci + 23, width: swW, height: swH)
        c4.addSubview(loginSwitch)

        autoRestoreLabel = makeLabel("", font: .systemFont(ofSize: 11.5), color: .labelColor)
        autoRestoreLabel.frame = NSRect(x: ci, y: ci + 54, width: cw - swW - 8, height: 20)
        c4.addSubview(autoRestoreLabel)

        autoRestoreSwitch = NSSwitch()
        autoRestoreSwitch.target = self
        autoRestoreSwitch.action = #selector(autoRestoreToggled(_:))
        autoRestoreSwitch.frame = NSRect(x: contentW - ci - swW, y: ci + 53, width: swW, height: swH)
        c4.addSubview(autoRestoreSwitch)

        y += c4H + 10

        // CARD 5 — Opt-in Read-Only Local Monitors
        let watchedCount = engine.settings.watchedApps.count
        let c5H: CGFloat = 126 + CGFloat(watchedCount) * 22
        let c5 = makeCard(y, c5H)
        monitorsSectionLabel = makeLabel("", font: .systemFont(ofSize: 12.5, weight: .medium), color: .labelColor)
        monitorsSectionLabel.frame = NSRect(x: ci, y: ci, width: cw, height: 18)
        c5.addSubview(monitorsSectionLabel)

        networkMonitorLabel = makeLabel("", font: .systemFont(ofSize: 12), color: .labelColor)
        networkMonitorLabel.frame = NSRect(x: ci, y: ci + 24, width: cw - swW - 8, height: 20)
        c5.addSubview(networkMonitorLabel)

        networkMonitorSwitch = NSSwitch()
        networkMonitorSwitch.target = self
        networkMonitorSwitch.action = #selector(networkMonitorToggled(_:))
        networkMonitorSwitch.frame = NSRect(x: contentW - ci - swW, y: ci + 23, width: swW, height: swH)
        c5.addSubview(networkMonitorSwitch)

        networkStatusLabel = makeLabel("", font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        networkStatusLabel.frame = NSRect(x: ci, y: ci + 46, width: cw, height: 16)
        c5.addSubview(networkStatusLabel)

        appMonitorLabel = makeLabel("", font: .systemFont(ofSize: 12), color: .labelColor)
        appMonitorLabel.frame = NSRect(x: ci, y: ci + 68, width: cw - swW - 8, height: 20)
        c5.addSubview(appMonitorLabel)

        appMonitorSwitch = NSSwitch()
        appMonitorSwitch.target = self
        appMonitorSwitch.action = #selector(appMonitorToggled(_:))
        appMonitorSwitch.frame = NSRect(x: contentW - ci - swW, y: ci + 67, width: swW, height: swH)
        c5.addSubview(appMonitorSwitch)

        var appY: CGFloat = ci + 92
        watchedAppButtons.removeAll()
        for spec in engine.settings.watchedApps {
            let cb = NSButton(checkboxWithTitle: spec.displayName, target: self, action: #selector(watchedAppCheckToggled(_:)))
            cb.controlSize = .small
            cb.font = .systemFont(ofSize: 11.5)
            cb.identifier = NSUserInterfaceItemIdentifier(spec.id)
            cb.frame = NSRect(x: ci + 4, y: appY, width: cw - 4, height: 18)
            c5.addSubview(cb)
            watchedAppButtons[spec.id] = cb
            appY += 22
        }

        customAppField = NSTextField(frame: NSRect(x: ci, y: appY + 4, width: cw - 68, height: 22))
        customAppField.controlSize = .small
        customAppField.font = .systemFont(ofSize: 11)
        customAppField.placeholderString = "App / process"
        c5.addSubview(customAppField)

        customAppAddButton = NSButton(title: "+", target: self, action: #selector(addCustomAppClicked))
        customAppAddButton.controlSize = .small
        customAppAddButton.bezelStyle = .rounded
        customAppAddButton.frame = NSRect(x: contentW - ci - 62, y: appY + 4, width: 62, height: 22)
        c5.addSubview(customAppAddButton)

        y += c5H + 12
        doc.frame = NSRect(x: 0, y: 0, width: W, height: y)
        scrollView.documentView = doc
        root.addSubview(scrollView)

        // Footer bar (fixed at bottom)
        let footerY = popoverHeight - footerH + 8
        migrateButton = NSButton(title: "", target: self, action: #selector(migrateSleeplessClicked))
        migrateButton.controlSize = .small
        migrateButton.bezelStyle = .rounded
        migrateButton.frame = NSRect(x: pad, y: footerY, width: 174, height: 24)
        root.addSubview(migrateButton)

        quitButton = NSButton(title: "", target: self, action: #selector(quitClicked))
        quitButton.controlSize = .regular
        quitButton.bezelStyle = .rounded
        quitButton.frame = NSRect(x: W - pad - 146, y: footerY - 1, width: 146, height: 26)
        root.addSubview(quitButton)

        let vc = NSViewController()
        vc.view = root
        return vc
    }

    private func makeLabel(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let t = NSTextField(labelWithString: text)
        t.font = font
        t.textColor = color
        t.isEditable = false
        t.isBordered = false
        t.drawsBackground = false
        return t
    }

    private func makeWrappingLabel(_ text: String, font: NSFont, color: NSColor, lines: Int) -> NSTextField {
        let t = makeLabel(text, font: font, color: color)
        t.usesSingleLineMode = false
        t.lineBreakMode = .byWordWrapping
        t.maximumNumberOfLines = lines
        t.cell?.wraps = true
        return t
    }

    // MARK: - Popover Open / Close

    @objc private func statusClicked() {
        if popover.isShown { closePopover() } else { openPopover() }
    }

    private func openPopover() {
        engine.poll()
        rescheduleDeadlineTimer()
        syncUI()
        guard let button = statusItem.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        if engine.timerDeadline != nil { startCountdownTicker() }
        updateCountdownLabel()
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }
    }

    private func closePopover() {
        popover.performClose(nil)
        countdownTicker?.invalidate(); countdownTicker = nil
        if let monitor = clickMonitor { NSEvent.removeMonitor(monitor); clickMonitor = nil }
    }

    // MARK: - Actions

    @objc private func pollTick() {
        engine.poll()
        rescheduleDeadlineTimer()
        syncUI()
    }

    @objc private func switchToggled(_ sender: NSSwitch) {
        let wantOn = (sender.state == .on)
        let outcome = engine.userToggle(wantOn: wantOn)
        if wantOn, outcome == .needsGrantSetup, installGrantViaAuth() {
            _ = engine.userToggle(wantOn: true)
        }
        rescheduleDeadlineTimer()
        syncUI()
    }

    @objc private func languageChanged(_ sender: NSSegmentedControl) {
        let pref: AppLanguage
        switch sender.selectedSegment {
        case 1: pref = .zhHans
        case 2: pref = .en
        default: pref = .system
        }
        engine.setLanguage(pref)
        syncUI()
    }

    @objc private func timerPresetChanged(_ sender: NSSegmentedControl) {
        let presets = TimerPreset.standardPresets
        let idx = sender.selectedSegment
        let chosen = (idx >= 0 && idx < presets.count) ? presets[idx] : .off
        engine.selectTimerPreset(chosen)
        rescheduleDeadlineTimer()
        syncUI()
    }

    @objc private func applyCustomTimer() {
        let text = customTimerField.stringValue
        let result = engine.setCustomTimer(input: text)
        if case .success = result {
            customTimerField.stringValue = ""
        }
        rescheduleDeadlineTimer()
        syncUI()
    }

    @objc private func unplugPolicyChanged(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case 1: engine.setUnplugPolicy(.timed(minutes: KeepWorkingConstants.defaultUnplugTimerMinutes))
        case 2: engine.setUnplugPolicy(.continueOnBattery)
        default: engine.setUnplugPolicy(.restoreSleep)
        }
        syncUI()
    }

    @objc private func floorSliderChanged(_ sender: NSSlider) {
        let value = Int(sender.doubleValue.rounded())
        engine.setBatteryFloor(value)
        syncUI()
    }

    @objc private func loginToggled(_ sender: NSSwitch) {
        do {
            if sender.state == .on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("KeepWorking: login item update failed: %@", error.localizedDescription)
        }
        syncUI()
    }

    @objc private func autoRestoreToggled(_ sender: NSSwitch) {
        engine.setAutoRestoreAtLogin(sender.state == .on)
        syncUI()
    }

    @objc private func networkMonitorToggled(_ sender: NSSwitch) {
        let enabled = (sender.state == .on)
        monitorProvider.setNetworkMonitoringActive(enabled)
        engine.setNetworkMonitoring(enabled)
        syncUI()
    }

    @objc private func appMonitorToggled(_ sender: NSSwitch) {
        engine.setAppMonitoring(sender.state == .on)
        syncUI()
    }

    @objc private func watchedAppCheckToggled(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        engine.setWatchedAppEnabled(id: id, enabled: sender.state == .on)
        syncUI()
    }

    @objc private func addCustomAppClicked() {
        let raw = customAppField.stringValue
        guard engine.addCustomWatchedApp(rawName: raw) != nil else { return }
        customAppField.stringValue = ""
        popover.contentViewController = makeContentController()
        syncUI()
    }

    @objc private func migrateSleeplessClicked() {
        let lang = engine.resolvedLanguage
        let confirm = NSAlert()
        confirm.alertStyle = .informational
        confirm.messageText = L10n.migrateSleeplessButton(lang)
        confirm.informativeText = lang == .zhHans
            ? "仅以只读方式读取原版 Sleepless 的电量底线设置（batteryFloorPercent），不会修改、替换或删除您现有的 Sleepless 应用和 sudoers 授权。是否继续？"
            : "Read-only import of the battery floor setting (batteryFloorPercent) from Sleepless. Your existing Sleepless app, settings, and sudoers grant will NOT be modified or removed. Continue?"
        confirm.addButton(withTitle: lang == .zhHans ? "导入" : "Import")
        confirm.addButton(withTitle: lang == .zhHans ? "取消" : "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        let confirmed = (confirm.runModal() == .alertFirstButtonReturn)
        let outcome = engine.migrateFromSleepless(userConfirmed: confirmed)
        let info = NSAlert()
        info.alertStyle = outcome.safetyWarning ? .warning : .informational
        info.messageText = KeepWorkingConstants.appName
        info.informativeText = outcome.message
        info.runModal()
        syncUI()
    }

    @objc private func quitClicked() {
        NSApp.terminate(nil)
    }

    // MARK: - One-Time Native Auth for Scoped Grant

    @discardableResult
    private func installGrantViaAuth() -> Bool {
        let lang = engine.resolvedLanguage
        let intro = NSAlert()
        intro.alertStyle = .informational
        intro.messageText = L10n.grantPromptTitle(lang)
        intro.informativeText = L10n.grantPromptBody(lang)
        intro.addButton(withTitle: L10n.grantPromptEnable(lang))
        intro.addButton(withTitle: L10n.grantPromptCancel(lang))
        NSApp.activate(ignoringOtherApps: true)
        guard intro.runModal() == .alertFirstButtonReturn else { return false }

        guard let res = Bundle.main.resourcePath else { return false }
        let grant = res + "/grant.sh"
        let safeUser = NSUserName().replacingOccurrences(of: "'", with: "'\\''")
        let safeGrant = grant.replacingOccurrences(of: "'", with: "'\\''")
        let shellCmd = "KEEPWORKING_USER='\(safeUser)' /bin/bash '\(safeGrant)' --yes"
        let escaped = KeepWorkingParsers.escapeForAppleScript(shellCmd)
        let osa = "do shell script \"\(escaped)\" with administrator privileges"
        let result = MacProcessRunner.runCapture("/usr/bin/osascript", ["-e", osa])
        return result.exit == 0
    }

    // MARK: - Deadline & Countdown Timers

    private func rescheduleDeadlineTimer() {
        keepAwakeTimer?.invalidate()
        keepAwakeTimer = nil

        guard let remaining = engine.remainingTimerSeconds() else {
            countdownTicker?.invalidate()
            countdownTicker = nil
            updateCountdownLabel()
            return
        }

        if remaining <= 0 {
            engine.timerFired()
            syncUI()
            return
        }

        keepAwakeTimer = Timer.scheduledTimer(
            timeInterval: TimeInterval(remaining),
            target: self,
            selector: #selector(deadlineTimerFired),
            userInfo: nil,
            repeats: false
        )
        if popover.isShown { startCountdownTicker() }
        updateCountdownLabel()
    }

    @objc private func deadlineTimerFired() {
        engine.timerFired()
        rescheduleDeadlineTimer()
        syncUI()
    }

    private func startCountdownTicker() {
        countdownTicker?.invalidate()
        countdownTicker = Timer.scheduledTimer(
            timeInterval: 1,
            target: self,
            selector: #selector(countdownTick),
            userInfo: nil,
            repeats: true
        )
    }

    @objc private func countdownTick() {
        updateCountdownLabel()
    }

    private func updateCountdownLabel() {
        guard let remaining = engine.remainingTimerSeconds(), remaining > 0 else {
            countdownLabel?.stringValue = ""
            return
        }
        let formatted = KeepWorkingParsers.formatCountdown(remainingSeconds: remaining)
        countdownLabel?.stringValue = L10n.countdownText(
            formatted: formatted,
            source: engine.timerSource,
            lang: engine.resolvedLanguage
        )
    }

    // MARK: - UI Synchronization from Engine Snapshot

    private func syncUI() {
        let snap = engine.snapshot
        let lang = snap.language

        // Menu-bar glyph + tooltip
        if let button = statusItem.button {
            let newImage: NSImage
            switch snap.glyph {
            case .off: newImage = offGlyph
            case .on: newImage = onGlyph
            case .armed: newImage = armedGlyph
            case .warning: newImage = warningGlyph
            }
            if button.image !== newImage {
                button.image = newImage
                pulseStatusItem()
            }
            switch snap.glyph {
            case .off:
                button.toolTip = L10n.tooltipOff(lang)
            case .on:
                button.toolTip = L10n.tooltipOn(floorPercent: snap.settings.batteryFloorPercent, armed: false, lang: lang)
            case .armed:
                button.toolTip = L10n.tooltipOn(floorPercent: snap.settings.batteryFloorPercent, armed: true, lang: lang)
            case .warning:
                button.toolTip = L10n.tooltipWarning(lang)
            }
        }

        // Language selector
        switch snap.settings.language {
        case .system: languageControl?.selectedSegment = 0
        case .zhHans: languageControl?.selectedSegment = 1
        case .en: languageControl?.selectedSegment = 2
        }
        languageControl?.setLabel(L10n.languageOptionLabel(.system, lang: lang), forSegment: 0)

        // Card 1
        mainCard?.active = snap.observedState.isOn
        headerMark?.contentTintColor = snap.observedState.isOn ? brandAccentSoft : .labelColor
        keepAwakeLabel?.stringValue = L10n.keepAwakeToggleLabel(lang)
        toggleSwitch?.state = snap.observedState.isOn ? .on : .off

        switch snap.observedState {
        case .off:
            captionLabel?.stringValue = L10n.captionOff(lang)
        case .on:
            if snap.isAppManagingSleep {
                captionLabel?.stringValue = L10n.captionOn(
                    floorPercent: snap.settings.batteryFloorPercent,
                    policy: snap.settings.unplugPolicy,
                    lang: lang
                )
            } else {
                captionLabel?.stringValue = L10n.captionExternalOn(lang)
            }
        case .unknown(let reason):
            captionLabel?.stringValue = L10n.captionUnknown(reason: reason, lang: lang)
        }

        powerSummaryLabel?.stringValue = L10n.powerSummary(
            battery: snap.battery,
            isLPM: snap.isLowPowerMode,
            lang: lang
        )
        thermalSummaryLabel?.stringValue = L10n.thermalStatusLabel(snap.thermalLevel, lang: lang)
        thermalDisclaimerLabel?.stringValue = L10n.thermalBagDisclaimer(lang)
        statusBannerLabel?.stringValue = snap.lastStatusMessage ?? ""

        // Card 2 — Timer
        timerSectionLabel?.stringValue = L10n.timerSectionLabel(lang)
        timerPresetControl?.setLabel(L10n.timerPresetLabel(.off, lang: lang), forSegment: 0)
        switch snap.activeTimerPreset {
        case .off: timerPresetControl?.selectedSegment = 0
        case .minutes30: timerPresetControl?.selectedSegment = 1
        case .hours1: timerPresetControl?.selectedSegment = 2
        case .hours2: timerPresetControl?.selectedSegment = 3
        case .hours4: timerPresetControl?.selectedSegment = 4
        case .hours8: timerPresetControl?.selectedSegment = 5
        case .custom: timerPresetControl?.selectedSegment = -1
        }
        customTimerField?.placeholderString = L10n.customTimerPlaceholder(lang)
        customTimerApplyButton?.title = L10n.applyButton(lang)
        updateCountdownLabel()

        // Card 3 — Power & Floor
        powerSectionLabel?.stringValue = L10n.powerSectionLabel(lang)
        unplugPolicyLabel?.stringValue = L10n.unplugPolicyLabel(lang)
        unplugPolicyControl?.setLabel(L10n.unplugPolicyShortLabel(.restoreSleep, lang: lang), forSegment: 0)
        unplugPolicyControl?.setLabel(
            L10n.unplugPolicyShortLabel(.timed(minutes: KeepWorkingConstants.defaultUnplugTimerMinutes), lang: lang),
            forSegment: 1
        )
        unplugPolicyControl?.setLabel(L10n.unplugPolicyShortLabel(.continueOnBattery, lang: lang), forSegment: 2)
        switch snap.settings.unplugPolicy {
        case .restoreSleep: unplugPolicyControl?.selectedSegment = 0
        case .timed: unplugPolicyControl?.selectedSegment = 1
        case .continueOnBattery: unplugPolicyControl?.selectedSegment = 2
        }

        floorLabel?.stringValue = L10n.batteryFloorLabel(lang)
        floorValueLabel?.stringValue = "\(snap.settings.batteryFloorPercent)%"
        floorSlider?.doubleValue = Double(snap.settings.batteryFloorPercent)
        if snap.settings.batteryFloorPercent < KeepWorkingConstants.batteryFloorLowWarningThreshold {
            floorWarningLabel?.stringValue = L10n.lowFloorSafetyHint(
                percent: snap.settings.batteryFloorPercent,
                lang: lang
            )
        } else {
            floorWarningLabel?.stringValue = ""
        }

        // Card 4 — Startup
        startupSectionLabel?.stringValue = L10n.startupSectionLabel(lang)
        loginLabel?.stringValue = L10n.launchAtLoginLabel(lang)
        loginSwitch?.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        autoRestoreLabel?.stringValue = L10n.autoRestoreLabel(lang)
        autoRestoreSwitch?.state = snap.settings.autoRestoreAtLogin ? .on : .off

        // Card 5 — Monitors
        monitorsSectionLabel?.stringValue = L10n.monitorsSectionLabel(lang)
        networkMonitorLabel?.stringValue = L10n.networkMonitorLabel(lang)
        networkMonitorSwitch?.state = snap.settings.networkMonitoringEnabled ? .on : .off
        networkStatusLabel?.stringValue = L10n.networkStatusText(
            snap.networkStatus,
            enabled: snap.settings.networkMonitoringEnabled,
            lang: lang
        )
        appMonitorLabel?.stringValue = L10n.appMonitorLabel(lang)
        appMonitorSwitch?.state = snap.settings.appMonitoringEnabled ? .on : .off
        customAppField?.placeholderString = L10n.customAppPlaceholder(lang)

        let runningByID = Dictionary(uniqueKeysWithValues: snap.watchedAppStatuses.map { ($0.spec.id, $0.isRunning) })
        for spec in snap.settings.watchedApps {
            if let btn = watchedAppButtons[spec.id] {
                btn.state = spec.enabled ? .on : .off
                btn.isEnabled = snap.settings.appMonitoringEnabled
                if snap.settings.appMonitoringEnabled, spec.enabled, let isRunning = runningByID[spec.id] {
                    btn.title = L10n.watchedAppStateText(name: spec.displayName, running: isRunning, lang: lang)
                } else {
                    btn.title = spec.displayName
                }
            }
        }

        // Footer
        migrateButton?.title = L10n.migrateSleeplessButton(lang)
        quitButton?.title = L10n.quitButton(lang)
    }

    private func pulseStatusItem() {
        guard let b = statusItem.button else { return }
        b.wantsLayer = true
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.3
        pulse.toValue = 1.0
        pulse.duration = 0.34
        pulse.timingFunction = CAMediaTimingFunction(name: .easeOut)
        b.layer?.add(pulse, forKey: "statePulse")
    }
}

@main
enum KeepWorkingApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        objc_setAssociatedObject(app, &delegateKey, delegate, .OBJC_ASSOCIATION_RETAIN)
        app.run()
    }
}

nonisolated(unsafe) private var delegateKey = 0
