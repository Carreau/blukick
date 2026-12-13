import AppKit
import IOBluetooth
import ServiceManagement
import BlukickCore

/// Menu bar app that keeps chosen Bluetooth devices paired but disconnected.
///
/// macOS reconnects paired audio devices on its own, so instead of polling we
/// subscribe to IOBluetooth connect notifications and close the connection of
/// any "guarded" device as soon as it shows up. A slow timer sweeps as a safety
/// net in case a notification is missed (e.g. after sleep).
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var connectNotification: IOBluetoothUserNotification?
    private var sweepTimer: Timer?
    private let defaults = UserDefaults.standard

    private var lastError: String?
    /// Addresses with a disconnect sequence in progress, so the notification and
    /// the sweep don't start two sequences for the same connection.
    private var inFlight: Set<String> = []
    private let history = History()
    /// Guarded devices the user chose to connect from Blukick: left alone until
    /// they next disconnect, then guarded again.
    private var inUse: Set<String> = []
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]

    /// Addresses (normalized, e.g. "4C:87:5D:50:1B:0B") of devices to keep disconnected.
    private var guarded: Set<String> {
        get { Set(defaults.stringArray(forKey: "guarded") ?? []) }
        set { defaults.set(newValue.sorted(), forKey: "guarded") }
    }

    /// When paused, guarded devices may connect (to use the headset on the Mac).
    private var paused: Bool {
        get { defaults.bool(forKey: "paused") }
        set {
            defaults.set(newValue, forKey: "paused")
            updateIcon()
            if !newValue { sweep() }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()
        Log.write("launched")

        // The first IOBluetooth call initialises a coordinator that blocks until
        // the main loop signals it, so making it on the main thread during launch
        // hangs on semaphore_wait_trap (no icon, nothing logged). Warm it up from
        // a background thread; afterwards main-thread calls return immediately.
        DispatchQueue.global().async {
            _ = IOBluetoothDevice.pairedDevices()
            DispatchQueue.main.async { [weak self] in self?.startWatching() }
        }
    }

    private func startWatching() {
        // Callbacks are delivered on the main run loop, so register from main.
        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(deviceConnected(_:device:))
        )
        sweepTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.sweep()
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake(_:)),
            name: NSWorkspace.didWakeNotification, object: nil
        )
        Log.write("watching; guarded=\(guarded.sorted()) paused=\(paused)")
        sweep()
    }

    // MARK: - Watching

    @objc private func deviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard guarded.contains(address(device)) else { return }
        // isIncoming = the headset initiated the link. Logged to learn whether it
        // tells auto-reconnects apart from a click in Control Center (not relied on).
        Log.write("connected: \(displayName(device)) [\(address(device))] incoming=\(device.isIncoming())")
        if inUse.contains(address(device)) { return }  // our own "Connect now"
        if paused {
            history.add(device: displayName(device), outcome: .allowed)
            return
        }
        // Let macOS finish bringing the link up: closing it mid-setup is sometimes ignored.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.startKick(device)
        }
    }

    @objc private func didWake(_ note: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.sweep() }
    }

    private func sweep() {
        for device in pairedDevices() where device.isConnected() && isGuarded(device) {
            startKick(device)
        }
    }

    private func startKick(_ device: IOBluetoothDevice) {
        let addr = address(device)
        guard isGuarded(device), device.isConnected(), !inFlight.contains(addr) else { return }
        inFlight.insert(addr)
        kick(device, attempt: 1)
    }

    /// Closes the link, then checks 2s later whether it actually went down:
    /// success is judged by the device state, not closeConnection's return
    /// code, since some headsets reconnect straight away.
    private func kick(_ device: IOBluetoothDevice, attempt: Int) {
        let name = displayName(device)
        let result = device.closeConnection()
        if result != kIOReturnSuccess {
            Log.write("attempt \(attempt): \(name): closeConnection returned \(hexCode(result))")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self else { return }
            switch KickPolicy.next(
                stillConnected: device.isConnected(),
                stillGuarded: self.isGuarded(device),
                attempt: attempt,
                lastCode: result == kIOReturnSuccess ? nil : hexCode(result)
            ) {
            case .retry: self.kick(device, attempt: attempt + 1)
            case .done(let outcome): self.finish(device, outcome: outcome)
            }
        }
    }

    private func finish(_ device: IOBluetoothDevice, outcome: History.Outcome) {
        inFlight.remove(address(device))
        history.add(device: displayName(device), outcome: outcome)
        if case .failed = outcome {
            lastError = "\(displayName(device)): \(outcome.text)"
        } else {
            lastError = nil
        }
        Log.write("\(displayName(device)): \(outcome.text)")
    }

    // MARK: - Devices

    private func pairedDevices() -> [IOBluetoothDevice] {
        (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [])
            .sorted { displayName($0).localizedCaseInsensitiveCompare(displayName($1)) == .orderedAscending }
    }

    private func isGuarded(_ device: IOBluetoothDevice) -> Bool {
        let addr = address(device)
        return !paused && guarded.contains(addr) && !inUse.contains(addr)
    }

    // MARK: - Manual connection

    @objc private func connectNow(_ sender: NSMenuItem) {
        guard let addr = sender.representedObject as? String,
              let device = IOBluetoothDevice(addressString: addr) else { return }
        inUse.insert(addr)
        inFlight.remove(addr)
        Log.write("connect now: \(displayName(device))")
        let result = device.openConnection(self)  // async: connectionComplete(_:status:)
        if result != kIOReturnSuccess {
            connectionComplete(device, status: result)
        }
    }

    @objc(connectionComplete:status:)
    func connectionComplete(_ device: IOBluetoothDevice, status: IOReturn) {
        let addr = address(device)
        if status == kIOReturnSuccess {
            history.add(device: displayName(device), outcome: .manual)
            lastError = nil
            Log.write("connected on request: \(displayName(device))")
            disconnectNotifications[addr]?.unregister()
            disconnectNotifications[addr] = device.register(
                forDisconnectNotification: self,
                selector: #selector(inUseDisconnected(_:device:))
            )
        } else {
            inUse.remove(addr)
            history.add(device: displayName(device), outcome: .connectFailed(code: hexCode(status)))
            lastError = "\(displayName(device)): could not connect (\(hexCode(status)))"
            Log.write(lastError!)
        }
    }

    @objc private func inUseDisconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let addr = address(device)
        note.unregister()
        disconnectNotifications[addr] = nil
        inUse.remove(addr)
        Log.write("\(displayName(device)) disconnected; guarding again")
    }

    @objc private func disconnectNow(_ sender: NSMenuItem) {
        guard let addr = sender.representedObject as? String,
              let device = IOBluetoothDevice(addressString: addr) else { return }
        device.closeConnection()  // inUseDisconnected re-arms guarding
    }

    private func address(_ device: IOBluetoothDevice) -> String {
        normalizeAddress(device.addressString ?? "")
    }

    private func displayName(_ device: IOBluetoothDevice) -> String {
        device.name ?? device.nameOrAddress ?? address(device)
    }

    // MARK: - Menu

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let image = NSImage(systemSymbolName: "headphones", accessibilityDescription: "Blukick")
        image?.isTemplate = true
        button.image = image
        button.appearsDisabled = paused
        button.toolTip = paused ? "Blukick (paused)" : "Blukick"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let header = NSMenuItem(title: "Keep paired but disconnected:", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        // Ticked devices stay in the main menu; the rest go in a submenu to keep it short.
        let devices = pairedDevices()
        let guardedNow = guarded
        let (ticked, others) = (devices.filter { guardedNow.contains(address($0)) },
                                devices.filter { !guardedNow.contains(address($0)) })
        if ticked.isEmpty {
            let none = NSMenuItem(title: "None (pick below)", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for device in ticked {
            menu.addItem(deviceToggleItem(device, on: true))
        }
        let more = NSMenuItem(title: ticked.isEmpty ? "Paired Devices" : "Other Paired Devices",
                              action: nil, keyEquivalent: "")
        let sub = NSMenu()
        if others.isEmpty {
            let none = NSMenuItem(title: "No other paired devices", action: nil, keyEquivalent: "")
            none.isEnabled = false
            sub.addItem(none)
        }
        for device in others {
            sub.addItem(deviceToggleItem(device, on: false))
        }
        more.submenu = sub
        menu.addItem(more)

        // Use a guarded headset on this Mac until it next disconnects.
        if !ticked.isEmpty {
            menu.addItem(.separator())
            for device in ticked {
                let addr = address(device)
                let inUseNow = inUse.contains(addr) && device.isConnected()
                let item = NSMenuItem(
                    title: inUseNow ? "Disconnect \(displayName(device))" : "Connect \(displayName(device)) Now",
                    action: inUseNow ? #selector(disconnectNow(_:)) : #selector(connectNow(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = addr
                item.toolTip = inUseNow ? nil : "Use it on this Mac until it disconnects, then keep it off again"
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        let pause = NSMenuItem(title: "Pause (allow connections)", action: #selector(togglePause(_:)), keyEquivalent: "")
        pause.target = self
        pause.state = paused ? .on : .off
        menu.addItem(pause)

        menu.addItem(recentMenuItem())
        if let lastError {
            let err = NSMenuItem(title: lastError, action: nil, keyEquivalent: "")
            err.isEnabled = false
            menu.addItem(err)
        }

        let log = NSMenuItem(title: "Show Log", action: #selector(showLog(_:)), keyEquivalent: "")
        log.target = self
        menu.addItem(log)

        menu.addItem(.separator())

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(versionItem())
        menu.addItem(NSMenuItem(title: "Quit Blukick", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func deviceToggleItem(_ device: IOBluetoothDevice, on: Bool) -> NSMenuItem {
        let title = displayName(device) + (device.isConnected() ? "  (connected)" : "")
        let item = NSMenuItem(title: title, action: #selector(toggleDevice(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = address(device)
        item.state = on ? .on : .off
        item.toolTip = address(device)
        return item
    }

    /// "Blukick 0.1 (abc1234)": the commit is stamped into Info.plist by build.sh.
    private func versionItem() -> NSMenuItem {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "dev"
        let commit = info["BlukickCommit"] as? String ?? "unknown commit"
        let item = NSMenuItem(title: "Blukick \(version) (\(commit))", action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    /// Read-only submenu: one line per connection of a guarded device in the last 24h.
    private func recentMenuItem() -> NSMenuItem {
        let events = history.recent()
        let item = NSMenuItem(title: "Recent (last 24h): \(events.count)", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        if events.isEmpty {
            let none = NSMenuItem(title: "No connections", action: nil, keyEquivalent: "")
            none.isEnabled = false
            sub.addItem(none)
        }
        let time = DateFormatter()
        time.timeStyle = .short
        for event in events.reversed() {  // newest first
            let line = NSMenuItem(title: event.menuLine(now: Date(), time: time), action: nil, keyEquivalent: "")
            line.isEnabled = false
            sub.addItem(line)
        }
        item.submenu = sub
        return item
    }

    @objc private func toggleDevice(_ sender: NSMenuItem) {
        guard let addr = sender.representedObject as? String else { return }
        var set = guarded
        if set.contains(addr) { set.remove(addr) } else { set.insert(addr) }
        guarded = set
        Log.write("guarded now: \(set.sorted())")
        sweep()
    }

    @objc private func togglePause(_ sender: NSMenuItem) {
        paused.toggle()
        Log.write(paused ? "paused" : "resumed")
    }

    @objc private func showLog(_ sender: NSMenuItem) {
        NSWorkspace.shared.open(Log.url)
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            lastError = "Launch at Login: \(error.localizedDescription)"
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
