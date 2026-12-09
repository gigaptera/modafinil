import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let preventer = SleepPreventer()
    private var batteryMonitor: BatteryMonitor?

    private var keepDisplayAwake: Bool {
        get { UserDefaults.standard.bool(forKey: "keepDisplayAwake") }
        set { UserDefaults.standard.set(newValue, forKey: "keepDisplayAwake") }
    }

    private var stopOnLowBattery: Bool {
        get { UserDefaults.standard.bool(forKey: "stopOnLowBattery") }
        set { UserDefaults.standard.set(newValue, forKey: "stopOnLowBattery") }
    }

    private var savedDuration: SleepDuration {
        SleepDuration(rawValue: UserDefaults.standard.string(forKey: "duration") ?? "") ?? .unlimited
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["stopOnLowBattery": true])
        preventer.setStopOnLowBattery(stopOnLowBattery)

        // Clear any stale `disablesleep` flag before handling launch URLs so a cold-launch
        // `modafinil://hold` or `modafinil://on` event is not clobbered afterward.
        HelperManager.shared.cleanUpOnLaunch()

        // Handle GURL Apple Events directly so SwiftUI's empty Settings scene never
        // intercepts URLs or opens a blank window.
        registerURLHandler()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        registerURLHandler()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem?.button else { return }

        updateIcon()
        button.action = #selector(handleClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.target = self

        let monitor = BatteryMonitor { [weak self] in
            self?.preventer.evaluateBatteryState()
        }
        monitor.start()
        batteryMonitor = monitor
        preventer.evaluateBatteryState()

        observeActive()
    }

    private func registerURLHandler() {
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    @objc private func handleGetURLEvent(
        _ event: NSAppleEventDescriptor,
        withReplyEvent replyEvent: NSAppleEventDescriptor
    ) {
        guard let urlString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: urlString) else {
            return
        }
        handleURL(url)
    }

    private func handleURL(_ url: URL) {
        guard let command = ModafinilURLCommand.parse(url) else { return }

        switch command {
        case .on(let durationParam, let displayOverride):
            let duration: TimeInterval?
            switch durationParam {
            case .useSaved:
                duration = savedDuration.seconds
            case .unlimited:
                duration = nil
            case .seconds(let seconds):
                duration = seconds
            }
            let display = displayOverride ?? keepDisplayAwake
            preventer.activateManual(duration: duration, keepDisplayAwake: display)

        case .off:
            preventer.deactivateAll()

        case .toggle:
            preventer.toggle(duration: savedDuration.seconds, keepDisplayAwake: keepDisplayAwake)

        case .hold(let id, let ttl, let pid):
            preventer.hold(id: id, ttl: ttl, pid: pid, keepDisplayAwake: keepDisplayAwake)

        case .release(let id, let grace):
            preventer.release(id: id, grace: grace)
        }
    }

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp {
            showMenu(sender)
        } else {
            preventer.toggle(duration: savedDuration.seconds, keepDisplayAwake: keepDisplayAwake)
        }
    }

    private func showMenu(_ sender: NSStatusBarButton) {
        preventer.sweepExpiredHolds()

        // Helper approval is async with no completion callback, so the helper can become
        // enabled after prevention is already on, leaving SleepDisabled unset. Reconcile the
        // flag to the current prevention state on every menu open (no-op while not enabled).
        HelperManager.shared.setDisableSleep(preventer.isActive)

        let menu = NSMenu()

        if preventer.isActive {
            if preventer.isManualActive {
                if let rem = preventer.remainingTime {
                    let h = Int(rem) / 3600
                    let m = Int(rem) % 3600 / 60
                    let title = h > 0
                        ? L.string("remaining_hm", h, m)
                        : L.string("remaining_m", m)
                    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                    item.isEnabled = false
                    menu.addItem(item)
                }
            } else if preventer.activeHoldCount > 0 {
                let count = preventer.activeHoldCount
                let key = count == 1 ? "active_agent_one" : "active_agent_many"
                let item = NSMenuItem(title: L.string(key, count), action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            } else if preventer.isInGracePeriod {
                let item = NSMenuItem(title: L.string("stopping_soon"), action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            }
            menu.addItem(NSMenuItem(title: L.string("stop"), action: #selector(stop), keyEquivalent: ""))
            menu.addItem(.separator())
        }

        let current = savedDuration
        for d in SleepDuration.allCases {
            let item = NSMenuItem(title: d.label, action: #selector(selectDuration(_:)), keyEquivalent: "")
            item.representedObject = d.rawValue
            item.state = d == current ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())
        menu.addItem(lidModeItem())

        let displayItem = NSMenuItem(title: L.string("keep_display_awake"), action: #selector(toggleKeepDisplayAwake), keyEquivalent: "")
        displayItem.state = keepDisplayAwake ? .on : .off
        menu.addItem(displayItem)

        let batteryItem = NSMenuItem(title: L.string("stop_low_battery"), action: #selector(toggleStopOnLowBattery), keyEquivalent: "")
        batteryItem.state = stopOnLowBattery ? .on : .off
        menu.addItem(batteryItem)

        menu.addItem(.separator())

        let loginItem = NSMenuItem(title: L.string("launch_at_login"), action: #selector(toggleLogin), keyEquivalent: "")
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L.string("quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    private func lidModeItem() -> NSMenuItem {
        switch HelperManager.shared.status {
        case .enabled:
            let item = NSMenuItem(title: L.string("lid_on"), action: #selector(disableLidMode), keyEquivalent: "")
            item.state = .on
            return item
        case .requiresApproval:
            return NSMenuItem(title: L.string("lid_approve"), action: #selector(enableLidMode), keyEquivalent: "")
        default:
            return NSMenuItem(title: L.string("lid_enable"), action: #selector(enableLidMode), keyEquivalent: "")
        }
    }

    @objc private func enableLidMode() {
        if HelperManager.shared.register() == .enabled, preventer.isActive {
            HelperManager.shared.setDisableSleep(true)
        }
    }

    @objc private func disableLidMode() {
        HelperManager.shared.setDisableSleep(false)
        HelperManager.shared.unregister()
    }

    @objc private func toggleKeepDisplayAwake() {
        keepDisplayAwake.toggle()
        preventer.setKeepDisplayAwake(keepDisplayAwake)
    }

    @objc private func toggleStopOnLowBattery() {
        stopOnLowBattery.toggle()
        preventer.setStopOnLowBattery(stopOnLowBattery)
    }

    @objc private func stop() { preventer.deactivateAll() }

    @objc private func selectDuration(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String else { return }
        UserDefaults.standard.set(raw, forKey: "duration")
    }

    @objc private func toggleLogin() {
        let svc = SMAppService.mainApp
        try? svc.status == .enabled ? svc.unregister() : svc.register()
    }

    private func observeActive() {
        withObservationTracking {
            _ = preventer.isActive
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.updateIcon()
                self?.observeActive()
            }
        }
    }

    private func updateIcon() {
        statusItem?.button?.image = preventer.isActive ? .pillOn : .pillOff
    }

    // Ensure assertions are released and disablesleep reverted if user quits while active
    func applicationWillTerminate(_ notification: Notification) {
        NSAppleEventManager.shared().removeEventHandler(
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
        batteryMonitor?.stop()
        batteryMonitor = nil
        if preventer.isActive {
            preventer.deactivateAll()
        }
    }
}
