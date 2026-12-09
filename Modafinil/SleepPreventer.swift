import Darwin
import Foundation
import IOKit.ps
import IOKit.pwr_mgt

/// Simple localization helper (no .strings / lproj needed).
/// English is default. Japanese strings are used *only* when system locale is Japanese (ja).
enum L {
    static func string(_ key: String, _ args: CVarArg...) -> String {
        // Respect the user's preferred languages from System Settings.
        // This works even for apps without .lproj resources (unlike Locale.current in some cases).
        let useJapanese = Locale.preferredLanguages.first?.hasPrefix("ja") ?? false

        let strings = useJapanese ? ja : en
        guard let format = strings[key] else {
            return key
        }
        if args.isEmpty {
            return format
        }
        return String(format: format, arguments: args)
    }

    private static let en: [String: String] = [
        "duration_30m": "30 min",
        "duration_1h": "1 hour",
        "duration_2h": "2 hours",
        "duration_4h": "4 hours",
        "duration_8h": "8 hours",
        "duration_unlimited": "Unlimited",

        "stop": "Stop",
        "remaining_m": "%d min left",
        "remaining_hm": "%dh %dm left",
        "active_agent_one": "Active (%d agent)",
        "active_agent_many": "Active (%d agents)",
        "stopping_soon": "Stopping soon…",

        "lid_enable": "Keep awake with lid closed…",
        "lid_approve": "Approve helper in Settings…",
        "lid_on": "Awake with lid closed",
        "keep_display_awake": "Keep display awake",
        "stop_low_battery": "Stop below 20% battery",

        "launch_at_login": "Launch at login",
        "quit": "Quit Modafinil",
    ]

    private static let ja: [String: String] = [
        "duration_30m": "30分",
        "duration_1h": "1時間",
        "duration_2h": "2時間",
        "duration_4h": "4時間",
        "duration_8h": "8時間",
        "duration_unlimited": "無制限",

        "stop": "停止",
        "remaining_m": "残り %d 分",
        "remaining_hm": "残り %d時間%d分",
        "active_agent_one": "エージェント稼働中 (%d件)",
        "active_agent_many": "エージェント稼働中 (%d件)",
        "stopping_soon": "まもなく停止…",

        "lid_enable": "フタを閉じても継続…",
        "lid_approve": "設定でヘルパーを承認…",
        "lid_on": "フタを閉じても継続",
        "keep_display_awake": "画面もスリープしない",
        "stop_low_battery": "バッテリー20%以下で停止",

        "launch_at_login": "ログイン時に起動",
        "quit": "Modafinil を終了",
    ]
}

enum SleepDuration: String, CaseIterable {
    case thirtyMinutes = "30m"
    case oneHour       = "1h"
    case twoHours      = "2h"
    case fourHours     = "4h"
    case eightHours    = "8h"
    case unlimited     = "unlimited"

    var seconds: TimeInterval? {
        switch self {
        case .thirtyMinutes: return 1800
        case .oneHour:       return 3600
        case .twoHours:      return 7200
        case .fourHours:     return 14400
        case .eightHours:    return 28800
        case .unlimited:     return nil
        }
    }

    var label: String {
        switch self {
        case .thirtyMinutes: return L.string("duration_30m")
        case .oneHour:       return L.string("duration_1h")
        case .twoHours:      return L.string("duration_2h")
        case .fourHours:     return L.string("duration_4h")
        case .eightHours:    return L.string("duration_8h")
        case .unlimited:     return L.string("duration_unlimited")
        }
    }
}

enum ModafinilDurationParam: Equatable {
    case useSaved
    case unlimited
    case seconds(TimeInterval)
}

enum ModafinilURLCommand: Equatable {
    case on(duration: ModafinilDurationParam, keepDisplayAwake: Bool?)
    case off
    case toggle
    case hold(id: String, ttl: TimeInterval, pid: pid_t?)
    case release(id: String, grace: TimeInterval)

    static let defaultHoldID = "default"
    static let defaultTTL: TimeInterval = 7200
    static let minTTL: TimeInterval = 60
    static let maxTTL: TimeInterval = 86400
    static let defaultGrace: TimeInterval = 60
    static let minGrace: TimeInterval = 0
    static let maxGrace: TimeInterval = 600

    static func parse(_ url: URL) -> ModafinilURLCommand? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "modafinil" else {
            return nil
        }

        let rawAction: String
        if let host = components.host, !host.isEmpty {
            rawAction = host
        } else {
            rawAction = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        let action = rawAction.lowercased()
        guard !action.isEmpty else { return nil }

        var params: [String: String] = [:]
        if let queryItems = components.queryItems {
            for item in queryItems {
                if let value = item.value {
                    params[item.name.lowercased()] = value
                }
            }
        }

        switch action {
        case "on":
            let durationParam: ModafinilDurationParam
            if let rawDur = params["duration"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !rawDur.isEmpty {
                if let preset = SleepDuration(rawValue: rawDur) {
                    durationParam = preset.seconds.map { .seconds($0) } ?? .unlimited
                } else if let intSeconds = Int(rawDur), intSeconds > 0 {
                    durationParam = .seconds(TimeInterval(intSeconds))
                } else {
                    durationParam = .useSaved
                }
            } else {
                durationParam = .useSaved
            }

            let displayOverride: Bool?
            switch params["display"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true":
                displayOverride = true
            case "0", "false":
                displayOverride = false
            default:
                displayOverride = nil
            }

            return .on(duration: durationParam, keepDisplayAwake: displayOverride)

        case "off":
            return .off

        case "toggle":
            return .toggle

        case "hold":
            let id = normalizedID(params["id"])
            let ttl = parsedClampedInterval(
                params["ttl"],
                defaultValue: defaultTTL,
                min: minTTL,
                max: maxTTL
            )
            let pid: pid_t?
            if let rawPID = params["pid"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               let parsedPID = Int32(rawPID),
               parsedPID > 0 {
                pid = pid_t(parsedPID)
            } else {
                pid = nil
            }
            return .hold(id: id, ttl: ttl, pid: pid)

        case "release":
            let id = normalizedID(params["id"])
            let grace = parsedClampedInterval(
                params["grace"],
                defaultValue: defaultGrace,
                min: minGrace,
                max: maxGrace
            )
            return .release(id: id, grace: grace)

        default:
            return nil
        }
    }

    private static func normalizedID(_ raw: String?) -> String {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? defaultHoldID : trimmed
    }

    private static func parsedClampedInterval(
        _ raw: String?,
        defaultValue: TimeInterval,
        min: TimeInterval,
        max: TimeInterval
    ) -> TimeInterval {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              let value = Double(raw),
              value.isFinite else {
            return defaultValue
        }
        return Swift.min(Swift.max(value, min), max)
    }
}

final class BatteryMonitor {
    static let defaultThreshold = 20

    private var runLoopSource: CFRunLoopSource?
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    func start() {
        guard runLoopSource == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let monitor = Unmanaged<BatteryMonitor>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async { [weak monitor] in
                monitor?.onChange()
            }
        }, context)?.takeRetainedValue() else {
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        runLoopSource = source
    }

    func stop() {
        guard let source = runLoopSource else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFRunLoopSourceInvalidate(source)
        runLoopSource = nil
    }

    static func isCurrentlyLowBattery(threshold: Int = defaultThreshold) -> Bool {
        isLowBattery(powerSources: currentPowerSources(), threshold: threshold)
    }

    static func currentPowerSources() -> [[String: Any]] {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return []
        }
        return list.compactMap { source in
            IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
        }
    }

    static func isLowBattery(powerSources: [[String: Any]], threshold: Int = defaultThreshold) -> Bool {
        for desc in powerSources {
            guard (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else {
                continue
            }
            if let isPresent = desc[kIOPSIsPresentKey] as? Bool, !isPresent {
                continue
            }
            guard (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSBatteryPowerValue else {
                continue
            }
            if let isCharging = desc[kIOPSIsChargingKey] as? Bool, isCharging {
                continue
            }
            guard let current = desc[kIOPSCurrentCapacityKey] as? Int,
                  let maxCap = desc[kIOPSMaxCapacityKey] as? Int,
                  maxCap > 0,
                  current >= 0 else {
                continue
            }
            if Int64(current) * 100 <= Int64(threshold) * Int64(maxCap) {
                return true
            }
        }
        return false
    }
}

protocol SleepAssertionControlling: AnyObject {
    func acquireSystemAssertions(keepDisplayAwake: Bool) -> Bool
    func setKeepDisplayAwake(_ enabled: Bool)
    func releaseAllAssertions()
}

final class SystemSleepAssertionDriver: SleepAssertionControlling {
    private var systemAssertionID: IOPMAssertionID = 0
    private var idleAssertionID: IOPMAssertionID = 0
    private var displayAssertionID: IOPMAssertionID = 0   // for preventing display sleep / auto-lock

    func acquireSystemAssertions(keepDisplayAwake: Bool) -> Bool {
        if systemAssertionID != 0 {
            setKeepDisplayAwake(keepDisplayAwake)
            return true
        }

        // Use proper typed constants (more robust than string literals).
        // PreventSystemSleep is the primary one (what Amphetamine-style tools rely on).
        var sysID: IOPMAssertionID = 0
        let sysResult = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Modafinil: preventing system sleep" as CFString,
            &sysID
        )
        guard sysResult == kIOReturnSuccess else { return false }
        systemAssertionID = sysID

        // Secondary system idle assertion.
        var idleID: IOPMAssertionID = 0
        let idleResult = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Modafinil: preventing idle sleep" as CFString,
            &idleID
        )
        if idleResult == kIOReturnSuccess {
            idleAssertionID = idleID
        }

        // Display sleep is allowed by default; opt in via menu when needed.
        if keepDisplayAwake {
            acquireDisplayAssertion()
        }

        // Lid-closed (clamshell) sleep is only prevented by `pmset disablesleep`, which needs
        // root — delegated to the privileged helper. No-op if the helper isn't enabled yet.
        HelperManager.shared.setDisableSleep(true)
        return true
    }

    func setKeepDisplayAwake(_ enabled: Bool) {
        if enabled {
            acquireDisplayAssertion()
        } else {
            releaseDisplayAssertion()
        }
    }

    func releaseAllAssertions() {
        if systemAssertionID != 0 {
            IOPMAssertionRelease(systemAssertionID)
            systemAssertionID = 0
        }
        if idleAssertionID != 0 {
            IOPMAssertionRelease(idleAssertionID)
            idleAssertionID = 0
        }
        releaseDisplayAssertion()

        HelperManager.shared.setDisableSleep(false)
    }

    private func acquireDisplayAssertion() {
        guard displayAssertionID == 0 else { return }
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Modafinil: preventing display sleep / lock" as CFString,
            &id
        )
        if result == kIOReturnSuccess {
            displayAssertionID = id
        }
    }

    private func releaseDisplayAssertion() {
        guard displayAssertionID != 0 else { return }
        IOPMAssertionRelease(displayAssertionID)
        displayAssertionID = 0
    }
}

@Observable
final class SleepPreventer {
    private struct HoldEntry {
        var expiresAt: Date
        var pid: pid_t?
    }

    static let sweepInterval: TimeInterval = 30

    private(set) var isActive = false
    private(set) var isManualActive = false
    private(set) var activeHoldCount = 0
    private(set) var isInGracePeriod = false
    private(set) var stopOnLowBattery: Bool

    private let assertions: SleepAssertionControlling
    private let isLowBatteryProvider: () -> Bool
    private let nowProvider: () -> Date
    private let isProcessAliveProvider: (pid_t) -> Bool

    private var activeHolds: [String: HoldEntry] = [:]
    private var manualTimer: Timer?
    private var graceTimer: Timer?
    private var sweepTimer: Timer?

    init(
        stopOnLowBattery: Bool = true,
        assertions: SleepAssertionControlling = SystemSleepAssertionDriver(),
        isLowBatteryProvider: @escaping () -> Bool = { BatteryMonitor.isCurrentlyLowBattery() },
        nowProvider: @escaping () -> Date = { Date() },
        isProcessAliveProvider: @escaping (pid_t) -> Bool = { SleepPreventer.isProcessAlive($0) }
    ) {
        self.stopOnLowBattery = stopOnLowBattery
        self.assertions = assertions
        self.isLowBatteryProvider = isLowBatteryProvider
        self.nowProvider = nowProvider
        self.isProcessAliveProvider = isProcessAliveProvider
    }

    deinit {
        manualTimer?.invalidate()
        graceTimer?.invalidate()
        sweepTimer?.invalidate()
    }

    var remainingTime: TimeInterval? {
        guard isActive, isManualActive, let fireDate = manualTimer?.fireDate else { return nil }
        return max(0, fireDate.timeIntervalSince(nowProvider()))
    }

    static func isProcessAlive(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 {
            return true
        }
        return errno != ESRCH
    }

    func toggle(duration: TimeInterval?, keepDisplayAwake: Bool = false) {
        if isActive {
            deactivateAll()
        } else {
            activateManual(duration: duration, keepDisplayAwake: keepDisplayAwake)
        }
    }

    @discardableResult
    func activateManual(duration: TimeInterval?, keepDisplayAwake: Bool = false) -> Bool {
        if stopOnLowBattery && isLowBatteryProvider() {
            return false
        }

        cancelGraceTimer()

        if !isActive {
            guard assertions.acquireSystemAssertions(keepDisplayAwake: keepDisplayAwake) else {
                return false
            }
            isActive = true
        } else {
            assertions.setKeepDisplayAwake(keepDisplayAwake)
        }

        isManualActive = true

        manualTimer?.invalidate()
        manualTimer = nil
        if let d = duration, d > 0 {
            let timer = Timer(timeInterval: d, repeats: false) { [weak self] _ in
                self?.handleManualTimerExpired()
            }
            RunLoop.main.add(timer, forMode: .common)
            manualTimer = timer
        }

        return true
    }

    @discardableResult
    func hold(
        id: String = ModafinilURLCommand.defaultHoldID,
        ttl: TimeInterval = ModafinilURLCommand.defaultTTL,
        pid: pid_t? = nil,
        keepDisplayAwake: Bool = false
    ) -> Bool {
        if stopOnLowBattery && isLowBatteryProvider() {
            return false
        }

        let clampedTTL = min(max(ttl, ModafinilURLCommand.minTTL), ModafinilURLCommand.maxTTL)
        cancelGraceTimer()

        if !isActive {
            guard assertions.acquireSystemAssertions(keepDisplayAwake: keepDisplayAwake) else {
                return false
            }
            isActive = true
        }

        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedID = trimmed.isEmpty ? ModafinilURLCommand.defaultHoldID : trimmed
        activeHolds[normalizedID] = HoldEntry(
            expiresAt: nowProvider().addingTimeInterval(clampedTTL),
            pid: pid
        )
        activeHoldCount = activeHolds.count
        startSweepTimerIfNeeded()

        return true
    }

    func release(
        id: String = ModafinilURLCommand.defaultHoldID,
        grace: TimeInterval = ModafinilURLCommand.defaultGrace
    ) {
        let clampedGrace = min(max(grace, ModafinilURLCommand.minGrace), ModafinilURLCommand.maxGrace)
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedID = trimmed.isEmpty ? ModafinilURLCommand.defaultHoldID : trimmed

        let removedAny: Bool
        if normalizedID.lowercased() == "all" {
            removedAny = !activeHolds.isEmpty
            activeHolds.removeAll()
        } else {
            removedAny = activeHolds.removeValue(forKey: normalizedID) != nil
        }

        activeHoldCount = activeHolds.count
        if activeHolds.isEmpty {
            stopSweepTimer()
        }

        guard isActive, !isManualActive, activeHolds.isEmpty else { return }

        if clampedGrace == 0 {
            deactivateAll()
        } else if removedAny || graceTimer == nil {
            startGraceTimer(seconds: clampedGrace)
        }
    }

    func sweepExpiredHolds() {
        if activeHolds.isEmpty {
            stopSweepTimer()
            return
        }

        let now = nowProvider()
        var removedAny = false
        for (id, entry) in activeHolds {
            let expired = now >= entry.expiresAt
            let deadPID = entry.pid.map { !isProcessAliveProvider($0) } ?? false
            if expired || deadPID {
                activeHolds.removeValue(forKey: id)
                removedAny = true
            }
        }

        activeHoldCount = activeHolds.count
        if activeHolds.isEmpty {
            stopSweepTimer()
            if removedAny && isActive && !isManualActive && graceTimer == nil {
                startGraceTimer(seconds: ModafinilURLCommand.defaultGrace)
            }
        }
    }

    func setKeepDisplayAwake(_ enabled: Bool) {
        guard isActive else { return }
        assertions.setKeepDisplayAwake(enabled)
    }

    func setStopOnLowBattery(_ enabled: Bool) {
        stopOnLowBattery = enabled
        if enabled {
            evaluateBatteryState()
        }
    }

    func evaluateBatteryState() {
        guard stopOnLowBattery, isActive, isLowBatteryProvider() else { return }
        deactivateAll()
    }

    func deactivateAll() {
        manualTimer?.invalidate()
        manualTimer = nil
        cancelGraceTimer()
        stopSweepTimer()

        activeHolds.removeAll()
        activeHoldCount = 0
        isManualActive = false

        assertions.releaseAllAssertions()
        isActive = false
    }

    private func handleManualTimerExpired() {
        manualTimer?.invalidate()
        manualTimer = nil
        isManualActive = false
        sweepExpiredHolds()
        if activeHolds.isEmpty && graceTimer == nil {
            deactivateAll()
        }
    }

    private func startGraceTimer(seconds: TimeInterval) {
        cancelGraceTimer()
        isInGracePeriod = true
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            self?.deactivateAll()
        }
        RunLoop.main.add(timer, forMode: .common)
        graceTimer = timer
    }

    private func cancelGraceTimer() {
        graceTimer?.invalidate()
        graceTimer = nil
        isInGracePeriod = false
    }

    private func startSweepTimerIfNeeded() {
        guard sweepTimer == nil, !activeHolds.isEmpty else { return }
        let timer = Timer(timeInterval: Self.sweepInterval, repeats: true) { [weak self] _ in
            self?.sweepExpiredHolds()
        }
        RunLoop.main.add(timer, forMode: .common)
        sweepTimer = timer
    }

    private func stopSweepTimer() {
        sweepTimer?.invalidate()
        sweepTimer = nil
    }
}
