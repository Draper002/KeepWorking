// Localization.swift — Complete Simplified Chinese (zh-Hans) and English (en) strings.

import Foundation

public enum L10n {
    public static func resolveLanguage(
        _ preference: AppLanguage,
        systemPreferredLanguages: [String] = Locale.preferredLanguages
    ) -> ResolvedLanguage {
        switch preference {
        case .en:
            return .en
        case .zhHans:
            return .zhHans
        case .system:
            if let first = systemPreferredLanguages.first?.lowercased(), first.hasPrefix("zh") {
                return .zhHans
            }
            return .en
        }
    }

    public static func appTitle(_ lang: ResolvedLanguage) -> String {
        "KeepWorking"
    }

    public static func keepAwakeToggleLabel(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "合盖保持唤醒" : "Keep awake with lid closed"
    }

    public static func captionOff(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "合盖后按 macOS 默认策略正常休眠。"
            : "Sleeps normally when you close the lid."
    }

    public static func captionOn(floorPercent: Int, policy: UnplugPolicy, lang: ResolvedLanguage) -> String {
        let policyDesc = unplugPolicyShortLabel(policy, lang: lang)
        if lang == .zhHans {
            return "合盖保持运行（不要求屏幕常亮）。拔电策略：\(policyDesc)；电池下限 \(floorPercent)% 及温控保护生效。"
        }
        return "Stays awake with lid closed (display can stay off). On unplug: \(policyDesc). Floor \(floorPercent)% + thermal guard active."
    }

    public static func captionUnknown(reason: String, lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "状态未知（读取 pmset 失败）：\(reason)。请勿假定已开启或已关闭。"
            : "State unknown (pmset read failed): \(reason). Do not assume on or off."
    }

    public static func captionExternalOn(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "检测到其他程序（如 Sleepless / AiShortVideo 或手动 pmset）已开启防休眠，非 KeepWorking 管理；为避免冲突不会自动修改他人开关。"
            : "Sleep prevention is already ON via another tool (e.g., Sleepless / AiShortVideo / manual pmset). KeepWorking is not managing it and will not modify it automatically."
    }

    public static func tooltipOff(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "KeepWorking：已关闭，正常休眠。" : "KeepWorking: off. Sleeps normally."
    }

    public static func tooltipOn(floorPercent: Int, armed: Bool, lang: ResolvedLanguage) -> String {
        if armed {
            return lang == .zhHans
                ? "KeepWorking：电池供电保持唤醒中（下限 \(floorPercent)%、低耗电与温控保护生效）。"
                : "KeepWorking: on (battery). Auto-off at \(floorPercent)%, Low Power Mode, or thermal limit."
        }
        return lang == .zhHans
            ? "KeepWorking：已开启，合盖保持运行（受电源与温控保护）。"
            : "KeepWorking: on. Stays awake with lid closed (power & thermal guards active)."
    }

    public static func tooltipWarning(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "KeepWorking：检测到状态异常或保护告警，点击查看详情。"
            : "KeepWorking: health warning or state anomaly detected. Click for details."
    }

    public static func timerSectionLabel(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "自动关闭定时" : "Auto-off timer"
    }

    public static func timerPresetLabel(_ preset: TimerPreset, lang: ResolvedLanguage) -> String {
        switch preset {
        case .off: return lang == .zhHans ? "关闭" : "Off"
        case .minutes30: return "30m"
        case .hours1: return "1h"
        case .hours2: return "2h"
        case .hours4: return "4h"
        case .hours8: return "8h"
        case .custom(let m): return lang == .zhHans ? "\(m)分钟" : "\(m)m"
        }
    }

    public static func customTimerPlaceholder(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "自定义 (如 45m / 1h30m)" : "Custom (e.g. 45m / 1h30m)"
    }

    public static func applyButton(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "应用" : "Apply"
    }

    public static func countdownText(formatted: String, source: TimerSource, lang: ResolvedLanguage) -> String {
        if source == .unplugPolicy {
            return lang == .zhHans
                ? "拔电定时：剩余 \(formatted) 后恢复休眠"
                : "Battery timer: auto-off in \(formatted)"
        }
        return lang == .zhHans
            ? "定时倒计时：剩余 \(formatted) 后恢复休眠"
            : "Auto-off in \(formatted)"
    }

    public static func timerValidationMessage(_ error: TimerValidationError, lang: ResolvedLanguage) -> String {
        switch error {
        case .empty:
            return lang == .zhHans ? "请输入定时时长（1–1440 分钟）。" : "Enter a duration (1–1440 minutes)."
        case .invalidFormat:
            return lang == .zhHans ? "格式无效，请使用如 45、90m、1.5h 或 1h30m。" : "Invalid format. Use e.g. 45, 90m, 1.5h, or 1h30m."
        case .belowMinimum(let min):
            return lang == .zhHans ? "定时不能少于 \(min) 分钟。" : "Duration must be at least \(min) minute."
        case .aboveMaximum(let max):
            return lang == .zhHans ? "定时不能超过 \(max) 分钟（24 小时）。" : "Duration cannot exceed \(max) minutes (24h)."
        }
    }

    public static func powerSectionLabel(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "电源与电量保护" : "Power & Battery Guard"
    }

    public static func unplugPolicyLabel(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "拔掉电源时" : "When unplugged"
    }

    public static func unplugPolicyShortLabel(_ policy: UnplugPolicy, lang: ResolvedLanguage) -> String {
        switch policy {
        case .restoreSleep:
            return lang == .zhHans ? "恢复休眠" : "Restore sleep"
        case .timed(let minutes):
            return lang == .zhHans ? "定时 \(minutes) 分钟" : "Timer \(minutes)m"
        case .continueOnBattery:
            return lang == .zhHans ? "继续运行" : "Continue"
        }
    }

    public static func batteryFloorLabel(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "低电量硬底线" : "Hard battery floor"
    }

    public static func lowFloorSafetyHint(percent: Int, lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "安全提示：当前电量底线为 \(percent)%（低于 15%），建议调至 20% 以避免深度放电。"
            : "Safety note: battery floor is \(percent)% (<15%). 20% is recommended to avoid deep discharge."
    }

    public static func powerSummary(battery: BatterySnapshot, isLPM: Bool, lang: ResolvedLanguage) -> String {
        let sourcePart: String
        switch (battery.powerSource, battery.presence) {
        case (.acPower, .noBattery):
            sourcePart = lang == .zhHans ? "电源：外接供电（无电池）" : "Power: AC (no battery)"
        case (.acPower, .present(let pct, _)):
            if let pct = pct {
                sourcePart = lang == .zhHans ? "电源：外接供电（电量 \(pct)%）" : "Power: AC (\(pct)%)"
            } else {
                sourcePart = lang == .zhHans ? "电源：外接供电（电量未知）" : "Power: AC (battery % unknown)"
            }
        case (.batteryPower, .present(let pct, _)):
            if let pct = pct {
                sourcePart = lang == .zhHans ? "电源：电池供电（\(pct)%）" : "Power: Battery (\(pct)%)"
            } else {
                sourcePart = lang == .zhHans ? "电源：电池供电（电量未知）" : "Power: Battery (level unknown)"
            }
        default:
            sourcePart = lang == .zhHans ? "电源：状态未知" : "Power: Unknown"
        }
        if isLPM {
            return lang == .zhHans ? "\(sourcePart) · 低耗电模式已开启" : "\(sourcePart) · Low Power Mode ON"
        }
        return sourcePart
    }

    public static func thermalStatusLabel(_ level: ThermalLevel, lang: ResolvedLanguage) -> String {
        switch level {
        case .nominal:
            return lang == .zhHans ? "温度：正常" : "Thermal: Nominal"
        case .fair:
            return lang == .zhHans ? "温度：温热" : "Thermal: Fair"
        case .serious:
            return lang == .zhHans ? "温度：严重预警（持续将自动退出）" : "Thermal: Serious (will auto-stop if sustained)"
        case .critical:
            return lang == .zhHans ? "温度：临界过热（已禁止保持唤醒）" : "Thermal: Critical (keep-awake blocked)"
        }
    }

    public static func thermalBagDisclaimer(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "请勿合盖后装在包内高负载运行；温控保护无法避免所有过热情况。"
            : "Do not run heavy loads lid-closed inside a bag; thermal guard cannot prevent all overheating."
    }

    public static func startupSectionLabel(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "启动与持久化" : "Startup & Persistence"
    }

    public static func launchAtLoginLabel(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "登录时启动" : "Launch at login"
    }

    public static func autoRestoreLabel(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "登录后按上次意图自动恢复（默认关闭）" : "Auto-restore after login (off by default)"
    }

    public static func monitorsSectionLabel(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "只读本机监控（选配，默认关闭）" : "Read-Only Local Monitors (Opt-in)"
    }

    public static func networkMonitorLabel(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "监听本机网络路径状态" : "Monitor local network path"
    }

    public static func appMonitorLabel(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "监听指定 AI 应用运行状态" : "Monitor selected AI apps"
    }

    public static func networkStatusText(_ status: NetworkStatusSnapshot?, enabled: Bool, lang: ResolvedLanguage) -> String {
        guard enabled else {
            return lang == .zhHans ? "网络监控：已关闭" : "Network monitor: Off"
        }
        guard let status = status else {
            return lang == .zhHans ? "网络：等待状态…" : "Network: Waiting…"
        }
        switch status.state {
        case .satisfied:
            let iface: String
            switch status.interfaceKind {
            case .wifi: iface = "Wi-Fi"
            case .wired: iface = lang == .zhHans ? "有线" : "Ethernet"
            case .cellular: iface = lang == .zhHans ? "蜂窝" : "Cellular"
            case .other: iface = lang == .zhHans ? "其他" : "Other"
            case .none: iface = ""
            }
            if iface.isEmpty {
                return lang == .zhHans ? "网络：在线" : "Network: Online"
            }
            return lang == .zhHans ? "网络：在线（\(iface)）" : "Network: Online (\(iface))"
        case .unsatisfied:
            return lang == .zhHans ? "网络：离线" : "Network: Offline"
        case .requiresConnection:
            return lang == .zhHans ? "网络：需要连接" : "Network: Requires connection"
        case .unknown:
            return lang == .zhHans ? "网络：未知" : "Network: Unknown"
        }
    }

    public static func watchedAppStateText(name: String, running: Bool, lang: ResolvedLanguage) -> String {
        if lang == .zhHans {
            return "\(name)：\(running ? "运行中" : "未运行")"
        }
        return "\(name): \(running ? "Running" : "Not running")"
    }

    public static func customAppPlaceholder(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "添加应用或进程名" : "Add app or process name"
    }

    public static func languageLabel(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "界面语言" : "Language"
    }

    public static func languageOptionLabel(_ opt: AppLanguage, lang: ResolvedLanguage) -> String {
        switch opt {
        case .system: return lang == .zhHans ? "跟随系统" : "System"
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }

    public static func migrateSleeplessButton(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "迁移 Sleepless 设置…" : "Import Sleepless Settings…"
    }

    public static func quitButton(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "退出 KeepWorking" : "Quit KeepWorking"
    }

    // MARK: - Alerts & Notifications

    public static func notifyTimerExpired(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "定时结束，已安全恢复系统正常休眠。"
            : "Auto-off timer ended. Normal sleep restored."
    }

    public static func notifyTimerExpireFailed(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "警告：定时已到期，但尚未恢复正常休眠！请打开盖子、停止高负载任务，检查授权或手动执行：\(KeepWorkingConstants.manualRestoreCommand)"
            : "WARNING: Timer expired, but normal sleep has NOT been restored! Open the lid, stop heavy workloads, check your grant, or run: \(KeepWorkingConstants.manualRestoreCommand)"
    }

    public static func notifyBatteryFloor(percent: Int, floor: Int, lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "电量降至 \(percent)%（底线 \(floor)%），已自动关闭保持唤醒并恢复正常休眠。"
            : "Battery reached \(percent)% (floor \(floor)%). KeepWorking restored normal sleep."
    }

    public static func notifyUnknownBatteryCutoff(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "电池电量持续无法读取，为安全起见已自动关闭保持唤醒。"
            : "Battery percentage could not be read reliably. KeepWorking turned off for safety."
    }

    public static func notifyLowPowerMode(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "电池供电下检测到低耗电模式，已自动恢复正常休眠。"
            : "Low Power Mode active on battery. KeepWorking restored normal sleep."
    }

    public static func notifyUnplugRestoreSleep(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "已拔掉外接电源，按电源策略自动恢复正常休眠。"
            : "Unplugged from AC power. Restored normal sleep per power mode."
    }

    public static func notifyUnplugTimed(minutes: Int, lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "已切换至电池供电，自动启动 \(minutes) 分钟保护定时。"
            : "Switched to battery power. Auto-off timer armed for \(minutes)m."
    }

    public static func notifyThermalStopped(level: ThermalLevel, lang: ResolvedLanguage) -> String {
        let levelWord: String
        if level == .critical {
            levelWord = lang == .zhHans ? "临界过热（critical）" : "critical thermal pressure"
        } else {
            levelWord = lang == .zhHans ? "持续严重过热预警（serious）" : "sustained serious thermal pressure"
        }
        return lang == .zhHans
            ? "检测到\(levelWord)，已安全退出防休眠并确认恢复正常休眠（不会自动重启）。请保持散热通风。"
            : "Detected \(levelWord). Normal sleep restored and verified; KeepWorking will not auto-restart."
    }

    public static func safetyTriggerName(_ reason: SafetyStopReason?, lang: ResolvedLanguage) -> String {
        guard let reason = reason else {
            return lang == .zhHans ? "定时到期" : "timer expiry"
        }
        switch reason {
        case .thermalCritical:
            return lang == .zhHans ? "临界过热（critical）" : "critical thermal pressure"
        case .thermalSerious:
            return lang == .zhHans ? "持续严重过热预警（serious）" : "sustained serious thermal pressure"
        case .batteryFloor:
            return lang == .zhHans ? "低电量硬底线" : "hard battery floor"
        case .unknownBattery:
            return lang == .zhHans ? "电池电量未知" : "unknown battery level"
        case .lowPowerMode:
            return lang == .zhHans ? "低耗电模式" : "Low Power Mode"
        case .unpluggedRestoreSleep:
            return lang == .zhHans ? "拔掉外接电源" : "AC power unplugged"
        }
    }

    public static func notifyThermalRestoreFailed(level: ThermalLevel, detail: String, lang: ResolvedLanguage) -> String {
        let reason: SafetyStopReason = (level == .critical) ? .thermalCritical : .thermalSerious
        return notifySafetyRestoreFailed(reason: reason, detail: detail, lang: lang)
    }

    public static func notifySafetyRestoreFailed(reason: SafetyStopReason, detail: String, lang: ResolvedLanguage) -> String {
        let trigger = safetyTriggerName(reason, lang: lang)
        if lang == .zhHans {
            return "警告：触发\(trigger)保护，但尚未恢复正常休眠（\(detail)）！请立即打开盖子、停止高负载任务，检查免密授权或手动执行：\(KeepWorkingConstants.manualRestoreCommand)"
        }
        return "WARNING: \(trigger) guard triggered, but normal sleep has NOT been restored (\(detail))! Open the lid, stop heavy workloads, check your pmset grant, or run: \(KeepWorkingConstants.manualRestoreCommand)"
    }

    public static func notifySafetyRestoreGrantRevoked(reason: SafetyStopReason?, lang: ResolvedLanguage) -> String {
        let trigger = safetyTriggerName(reason, lang: lang)
        if lang == .zhHans {
            return "紧急警告：触发\(trigger)保护，但 pmset 免密授权已失效，尚未恢复正常休眠！请立即打开盖子、停止高负载任务，并手动执行：\(KeepWorkingConstants.manualRestoreCommand)"
        }
        return "URGENT: \(trigger) guard triggered, but the pmset grant was revoked — normal sleep has NOT been restored! Open the lid, stop heavy workloads, and run: \(KeepWorkingConstants.manualRestoreCommand)"
    }

    public static func notifySafetyRestoreRecovered(reason: SafetyStopReason?, lang: ResolvedLanguage) -> String {
        let trigger = safetyTriggerName(reason, lang: lang)
        if lang == .zhHans {
            return "恢复确认：此前因\(trigger)保护未能立即关闭的防休眠现已回读确认为关闭，系统正常休眠已恢复。"
        }
        return "Recovery confirmed: after earlier \(trigger) restore failure, readback now confirms normal sleep is restored."
    }

    public static func notifyExternalOwnershipConflict(_ lang: ResolvedLanguage) -> String {
        if lang == .zhHans {
            return "检测到机级 SleepDisabled 已被其他程序（如 Sleepless / AiShortVideo 或手动 pmset）开启，KeepWorking 未接管也不会擅自更改他人开关。请先停止其他防休眠工具并确认基线为关闭后再启用 KeepWorking。"
        }
        return "Machine-wide SleepDisabled is already ON via another tool (e.g., Sleepless, AiShortVideo, or manual pmset). KeepWorking will not claim or alter another tool's switch. Isolate other keep-awake tools and verify an OFF baseline first."
    }

    public static func notifyExternalThermalWarning(_ lang: ResolvedLanguage) -> String {
        if lang == .zhHans {
            return "警告：检测到临界过热，但当前防休眠由其他程序开启（非 KeepWorking 管理），KeepWorking 未擅自修改他人开关。请立即打开盖子、停止高负载并关闭对应防休眠工具，或手动执行：\(KeepWorkingConstants.manualRestoreCommand)"
        }
        return "WARNING: Critical thermal pressure detected while sleep prevention is owned by another tool. KeepWorking did not alter another tool's switch — open the lid, stop heavy workloads, disable that tool, or run: \(KeepWorkingConstants.manualRestoreCommand)"
    }

    public static func notifyGrantMissing(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "未检测到免密 pmset 授权，请先完成一次性授权。"
            : "Passwordless pmset grant is not installed. Complete one-time setup first."
    }

    public static func notifyGrantRevoked(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "pmset 授权已失效，无法自动恢复休眠！请手动执行：\(KeepWorkingConstants.manualRestoreCommand)"
            : "pmset grant was revoked; cannot restore sleep automatically! Run: \(KeepWorkingConstants.manualRestoreCommand)"
    }

    public static func notifyStateMismatch(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "pmset 执行结果与实际系统状态不一致，已暂停自动切换，请检查授权与电源状态。"
            : "pmset result did not match live system state. Auto-switching paused; check grant and power state."
    }

    public static func notifyExternalDisabled(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "检测到系统休眠设置已被外部关闭，KeepWorking 已同步为关闭状态。"
            : "Sleep prevention was turned off externally. KeepWorking synced to Off."
    }

    public static func notifyLeftoverRecovered(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "检测到上次异常退出遗留的防休眠状态，已自动恢复系统正常休眠。"
            : "Detected leftover keep-awake state from an unexpected exit; normal sleep has been restored."
    }

    public static func notifyLeftoverRecoveryFailed(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "检测到上次异常退出遗留的防休眠状态，但自动恢复失败。请手动执行：\(KeepWorkingConstants.manualRestoreCommand)"
            : "Detected leftover keep-awake state, but auto-recovery failed. Run: \(KeepWorkingConstants.manualRestoreCommand)"
    }

    public static func notifyAutoRestoreSucceeded(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "已按您的登录自动恢复设置重新开启合盖防休眠。"
            : "Automatically restored lid-closed keep-awake per your login setting."
    }

    public static func notifyAutoRestoreSkippedExpired(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "上次定时已在重启/离线期间到期，未自动开启防休眠。"
            : "Previous timer expired while offline; keep-awake was not re-enabled."
    }

    public static func notifyAutoRestoreBlocked(reason: String, lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "登录自动恢复未开启：\(reason)"
            : "Auto-restore at login skipped: \(reason)"
    }

    public static func notifyNetworkOffline(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "本机网络连接已断开（仅提示，不修改网络设置）。"
            : "Local network connection lost (read-only alert)."
    }

    public static func notifyNetworkRestored(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "本机网络连接已恢复。"
            : "Local network connection restored."
    }

    public static func notifyWatchedAppStopped(appName: String, lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "受监控应用「\(appName)」已退出运行（不会自动重启）。"
            : "Watched app '\(appName)' is no longer running (not auto-restarted)."
    }

    public static func safetyBlockMessage(_ reason: SafetyStopReason, floor: Int, lang: ResolvedLanguage) -> String {
        switch reason {
        case .batteryFloor:
            return lang == .zhHans
                ? "当前电量已达到或低于底线（\(floor)%），无法开启。"
                : "Battery is at or below the \(floor)% hard floor; cannot enable."
        case .unknownBattery:
            return lang == .zhHans
                ? "电池电量未知，为安全起见无法在电池供电下开启。"
                : "Battery level is unknown; refusing to enable on battery for safety."
        case .lowPowerMode:
            return lang == .zhHans
                ? "低耗电模式下已暂停自动恢复。"
                : "Blocked while Low Power Mode is active on battery."
        case .thermalSerious:
            return lang == .zhHans
                ? "当前设备处于严重温度预警状态，已暂停开启。"
                : "Device is under serious thermal pressure; blocked for safety."
        case .thermalCritical:
            return lang == .zhHans
                ? "设备处于临界过热状态，禁止开启防休眠。"
                : "Device is in critical thermal state; keep-awake is disabled for safety."
        case .unpluggedRestoreSleep:
            return lang == .zhHans
                ? "当前电源模式为「拔电恢复休眠」，请接通外接电源或调整拔电策略。"
                : "Power mode is set to 'Restore sleep when unplugged'. Connect AC or change power mode."
        }
    }

    public static func grantPromptTitle(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "启用合盖保持唤醒授权" : "Enable keeping your Mac awake"
    }

    public static func grantPromptBody(_ lang: ResolvedLanguage) -> String {
        if lang == .zhHans {
            return "KeepWorking 需要一次性安装最小权限 sudoers 规则（仅允许两条精确的 pmset disablesleep 0/1 命令，不会触碰您现有的 Sleepless 配置）。授权后即可免密切换。"
        }
        return "KeepWorking needs a one-time, minimal sudoers grant (strictly two exact pmset disablesleep 0/1 commands; existing Sleepless files are never touched). After that, toggling requires no password."
    }

    public static func grantPromptEnable(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "授权启用" : "Enable"
    }

    public static func grantPromptCancel(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "暂不" : "Not now"
    }

    public static func exitFailureAlertTitle(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "退出前未能恢复正常休眠" : "Could Not Restore Normal Sleep Before Quitting"
    }

    public static func exitFailureAlertBody(reason: String, manualCommand: String, lang: ResolvedLanguage) -> String {
        if lang == .zhHans {
            return "KeepWorking 退出时尝试恢复系统休眠失败（\(reason)）。若直接退出，Mac 可能仍处于防休眠状态。\n\n手动安全恢复命令：\n\(manualCommand)\n或重启 Mac。"
        }
        return "KeepWorking failed to restore normal sleep while quitting (\(reason)). If you quit anyway, your Mac may stay unable to sleep.\n\nManual recovery command:\n\(manualCommand)\nOr reboot your Mac."
    }

    public static func exitAlertRetry(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "重试恢复" : "Retry Restore"
    }

    public static func exitAlertCancel(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "取消退出" : "Cancel Quit"
    }

    public static func exitAlertQuitAnyway(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "仍然退出" : "Quit Anyway"
    }

    public static func migrationNoData(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "未发现可迁移的 Sleepless 设置（未修改任何 Sleepless 数据）。"
            : "No Sleepless settings found to import (Sleepless data untouched)."
    }

    public static func migrationNotConfirmed(_ lang: ResolvedLanguage) -> String {
        lang == .zhHans
            ? "已取消迁移，未读取任何 Sleepless 设置。"
            : "Migration cancelled; no Sleepless settings were read."
    }

    public static func migrationSucceeded(floor: Int, warning: Bool, lang: ResolvedLanguage) -> String {
        if warning {
            return lang == .zhHans
                ? "已导入原 Sleepless 电量底线 \(floor)%。安全提示：该值低于 15%，建议调整至 20%。"
                : "Imported Sleepless battery floor (\(floor)%). Safety warning: below 15%; 20% is recommended."
        }
        return lang == .zhHans
            ? "已导入原 Sleepless 电量底线 \(floor)%（原 Sleepless 配置未改动）。"
            : "Imported Sleepless battery floor (\(floor)%). Original Sleepless settings were left untouched."
    }
}
