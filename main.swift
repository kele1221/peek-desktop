import AppKit

func peekLog(_ message: String) {
    let line = "\(Date()) \(message)\n"
    guard let data = line.data(using: .utf8) else { return }
    let url = URL(fileURLWithPath: "/tmp/peek-desktop.log")
    if let handle = try? FileHandle(forWritingTo: url) {
        handle.seekToEndOfFile()
        handle.write(data)
        try? handle.close()
    } else {
        try? data.write(to: url)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var hotKeys: HotKeyManager!
    private var settings: SettingsWindowController!
    private var hiddenApps: [NSRunningApplication] = []
    private var originalFront: NSRunningApplication?
    private var peekedAt: Date?
    private var stateTimer: Timer?
    private var finderPeek = false
    private let selfPID = ProcessInfo.processInfo.processIdentifier

    private var isPeeking: Bool { !hiddenApps.isEmpty || finderPeek }

    func applicationDidFinishLaunching(_ notification: Notification) {
        terminateOtherInstances()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem.button?.setAccessibilityLabel("桌面速览")

        hotKeys = HotKeyManager()
        hotKeys.onTrigger = { [weak self] in self?.toggle() }
        settings = SettingsWindowController(hotKeys: hotKeys)
        peekLog("launch loginStatus=\(LoginItem.isEnabled)")
        registerStoredHotKey()

        stateTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.syncStateWithSystem()
        }
        updateIcon()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if isPeeking { restore() }
        hotKeys.unregister()
    }

    private func terminateOtherInstances() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.kewei.peekdesktop"
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != selfPID }
        if !others.isEmpty {
            NSApp.terminate(nil)
        }
    }

    // MARK: - Status item

    @objc private func statusItemClicked() {
        let type = NSApp.currentEvent?.type
        peekLog("statusItemClicked event=\(type.map(String.init(describing:)) ?? "nil")")
        if type == .rightMouseUp || type == .rightMouseDown {
            showMenu()
        } else {
            toggle()
        }
    }

    private func showMenu() {
        let menu = NSMenu()

        var toggleTitle = isPeeking ? "还原窗口" : "显示桌面"
        if Preferences.hotKeyEnabled,
           let hint = KeyFormat.display(keyCode: Preferences.hotKeyCode, modifiers: Preferences.hotKeyModifiers) {
            toggleTitle += "   \(hint)"
        }
        add(to: menu, toggleTitle, #selector(toggle))
        add(to: menu, "只隐藏最前面的应用", #selector(peekFrontOnly))
        menu.addItem(.separator())
        add(to: menu, "设置…", #selector(openSettings), key: ",")
        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: "退出桌面速览",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func add(to menu: NSMenu, _ title: String, _ action: Selector, key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    @objc private func openSettings() {
        peekLog("openSettings")
        settings.show()
    }

    // MARK: - Peek / restore

    @objc func toggle() {
        peekLog("toggle peeking=\(isPeeking)")
        isPeeking ? restore() : peek(frontOnly: Preferences.action == .front)
    }

    @objc private func peekFrontOnly() {
        guard !isPeeking else { return restore() }
        peek(frontOnly: true)
    }

    private func peek(frontOnly: Bool) {
        guard !isPeeking else { return }
        originalFront = NSWorkspace.shared.frontmostApplication
        if frontOnly, let front = originalFront,
           front.bundleIdentifier == "com.apple.finder" {
            startFinderOnlyPeek()
            return
        }
        let targets: [NSRunningApplication]
        if frontOnly {
            guard let front = originalFront, isPeekable(front) else { return }
            targets = [front]
        } else {
            targets = NSWorkspace.shared.runningApplications.filter(isPeekable)
        }
        guard !targets.isEmpty else { return }
        peekLog("peek frontOnly=\(frontOnly) targets=\(targets.count)")
        for app in targets { app.hide() }
        hiddenApps = targets
        peekedAt = Date()
        updateIcon()
        verifyHide(targets)
        minimizeFinderWindowsIfNeeded()
    }

    private func startFinderOnlyPeek() {
        guard FinderWindows.hasOpenWindows() else { return }
        finderPeek = true
        peekedAt = Date()
        updateIcon()
        FinderWindows.minimizeAll { [weak self] ok in
            guard let self, !ok else { return }
            self.finderPeek = false
            self.updateIcon()
        }
    }

    private func minimizeFinderWindowsIfNeeded() {
        guard FinderWindows.hasOpenWindows() else { return }
        finderPeek = true
        updateIcon()
        FinderWindows.minimizeAll { [weak self] ok in
            guard let self, !ok else { return }
            self.finderPeek = false
            self.updateIcon()
        }
    }

    private func restore() {
        let apps = hiddenApps
        peekLog("restore count=\(apps.count)")
        hiddenApps.removeAll()
        finderPeek = false
        peekedAt = nil
        FinderWindows.restoreAll()
        for app in apps.reversed() where !app.isTerminated { app.unhide() }
        if let front = originalFront, !front.isTerminated {
            front.activate(options: [.activateAllWindows])
        }
        updateIcon()
    }

    private func isPeekable(_ app: NSRunningApplication) -> Bool {
        app.activationPolicy == .regular
            && app.processIdentifier != selfPID
            && app.bundleIdentifier != "com.apple.finder"
            && !app.isHidden
            && !app.isTerminated
    }

    /// A full-screen app can absorb hide(). Fall back to leaving its Space first.
    private func verifyHide(_ targets: [NSRunningApplication]) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, !self.hiddenApps.isEmpty,
                  let front = self.originalFront,
                  !front.isTerminated, !front.isHidden else { return }
            self.activateFinder()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                for app in targets where self.isPeekable(app) { app.hide() }
            }
        }
    }

    private func activateFinder() {
        NSWorkspace.shared.runningApplications
            .first { $0.bundleIdentifier == "com.apple.finder" }?
            .activate(options: [.activateAllWindows])
    }

    /// User may restore windows manually; drop our state so the next click peeks again.
    private func syncStateWithSystem() {
        guard !finderPeek else { return }
        guard isPeeking, let at = peekedAt, Date().timeIntervalSince(at) > 1.2 else { return }
        let stillHidden = hiddenApps.contains { !$0.isTerminated && $0.isHidden }
        if !stillHidden {
            hiddenApps.removeAll()
            peekedAt = nil
            updateIcon()
        }
    }

    // MARK: - Shortcut

    private func registerStoredHotKey() {
        guard Preferences.hotKeyEnabled else {
            hotKeys.unregister()
            return
        }
        var status = hotKeys.register(
            keyCode: Preferences.hotKeyCode, modifiers: Preferences.hotKeyModifiers)
        guard status != noErr else { return }

        for fallback in [UInt32(35), UInt32(11)] {  // P, B
            status = hotKeys.register(keyCode: fallback, modifiers: Preferences.hotKeyModifiers)
            if status == noErr {
                Preferences.hotKeyCode = fallback
                return
            }
        }
        NSLog("PeekDesktop: hot key registration failed (\(status))")
    }

    private func updateIcon() {
        let symbol = isPeeking ? "rectangle.fill.on.rectangle.fill" : "rectangle.on.rectangle"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "桌面速览")
            ?? NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: "桌面速览")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = isPeeking ? "点击还原窗口" : "点击显示桌面"
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
