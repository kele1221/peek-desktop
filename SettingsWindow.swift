import AppKit

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let hotKeys: HotKeyManager
    private var recorder: ShortcutRecorder?
    private var statusLabel: NSTextField?
    private var lastGoodCode: UInt32 = 0
    private var lastGoodModifiers: UInt32 = 0

    init(hotKeys: HotKeyManager) {
        self.hotKeys = hotKeys
        super.init()
    }

    func show() {
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                NSApp.activate(ignoringOtherApps: true)
                window.orderFrontRegardless()
            }
            return
        }

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 330))
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
        ])

        let title = NSTextField(labelWithString: "桌面速览")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        stack.addArrangedSubview(title)

        let actionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        actionPopup.addItems(withTitles: ["显示桌面（隐藏全部应用）", "只隐藏最前面的应用"])
        actionPopup.selectItem(at: Preferences.action == .all ? 0 : 1)
        actionPopup.target = self
        actionPopup.action = #selector(actionChanged(_:))
        stack.addArrangedSubview(row("左键点击", actionPopup))

        let recorder = ShortcutRecorder()
        recorder.keyCode = Preferences.hotKeyCode
        recorder.modifiers = Preferences.hotKeyModifiers
        recorder.shortcutEnabled = Preferences.hotKeyEnabled
        lastGoodCode = Preferences.hotKeyCode
        lastGoodModifiers = Preferences.hotKeyModifiers
        recorder.onEditingChanged = { [weak self] editing in
            guard let self else { return }
            editing ? self.hotKeys.unregister() : self.reapplyHotKey()
        }
        recorder.onChange = { [weak self] keyCode, modifiers, enabled in
            guard let self else { return }
            Preferences.hotKeyCode = keyCode
            Preferences.hotKeyModifiers = modifiers
            Preferences.hotKeyEnabled = enabled
        }
        self.recorder = recorder
        stack.addArrangedSubview(row("全局快捷键", recorder))

        let status = NSTextField(labelWithString: "")
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        statusLabel = status
        stack.addArrangedSubview(padded(status))

        let login = NSButton(checkboxWithTitle: "登录时自动启动", target: self, action: #selector(loginToggled(_:)))
        login.state = LoginItem.isEnabled ? .on : .off
        stack.addArrangedSubview(login)

        let note = NSTextField(wrappingLabelWithString:
            "默认不申请任何系统权限。右键菜单可随时切换；快捷键在录制时会临时注销，避免误触发。")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 400
        stack.addArrangedSubview(note)

        let window = NSWindow(
            contentRect: content.frame,
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.title = "设置"
        window.contentView = content
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window

        refreshStatus()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            NSApp.activate(ignoringOtherApps: true)
            window.orderFrontRegardless()
        }
    }

    func windowWillClose(_ notification: Notification) {
        recorder?.cancelRecording()
        window = nil
    }

    private func row(_ title: String, _ control: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.widthAnchor.constraint(equalToConstant: 84).isActive = true
        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        return row
    }

    private func padded(_ view: NSView) -> NSView {
        let wrapper = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 96),
            view.trailingAnchor.constraint(lessThanOrEqualTo: wrapper.trailingAnchor),
            view.topAnchor.constraint(equalTo: wrapper.topAnchor),
            view.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
        ])
        return wrapper
    }

    @objc private func actionChanged(_ sender: NSPopUpButton) {
        Preferences.action = sender.indexOfSelectedItem == 0 ? .all : .front
    }

    @objc private func loginToggled(_ sender: NSButton) {
        let ok = LoginItem.setEnabled(sender.state == .on)
        peekLog("loginToggled on=\(sender.state == .on) ok=\(ok)")
        if !ok {
            sender.state = sender.state == .on ? .off : .on
            refreshStatus("登录时启动设置失败，请把 App 移到「应用程序」文件夹后重试")
        }
    }

    private func reapplyHotKey() {
        guard Preferences.hotKeyEnabled else {
            hotKeys.unregister()
            refreshStatus()
            return
        }
        let status = hotKeys.register(
            keyCode: Preferences.hotKeyCode, modifiers: Preferences.hotKeyModifiers)
        if status == noErr {
            lastGoodCode = Preferences.hotKeyCode
            lastGoodModifiers = Preferences.hotKeyModifiers
        } else {
            // Roll back to the last combo that actually registered.
            Preferences.hotKeyCode = lastGoodCode
            Preferences.hotKeyModifiers = lastGoodModifiers
            recorder?.keyCode = lastGoodCode
            recorder?.modifiers = lastGoodModifiers
            _ = hotKeys.register(keyCode: lastGoodCode, modifiers: lastGoodModifiers)
        }
        refreshStatus(status == noErr ? nil : "该快捷键已被系统或其他应用占用，请换一个")
    }

    private func refreshStatus(_ override: String? = nil) {
        guard let statusLabel else { return }
        if let override {
            statusLabel.stringValue = "⚠︎ " + override
            statusLabel.textColor = .systemOrange
            return
        }
        statusLabel.textColor = .secondaryLabelColor
        if !Preferences.hotKeyEnabled {
            statusLabel.stringValue = "快捷键已关闭，仅菜单栏图标可用"
        } else if hotKeys.isRegistered {
            statusLabel.stringValue = "快捷键已生效 · 无需辅助功能权限"
        } else {
            statusLabel.stringValue = "快捷键未生效（可能被占用）"
        }
    }
}

final class ShortcutRecorder: NSButton {
    var keyCode: UInt32 = 0 { didSet { refreshTitle() } }
    var modifiers: UInt32 = 0 { didSet { refreshTitle() } }
    var shortcutEnabled = true { didSet { refreshTitle() } }

    var onChange: ((UInt32, UInt32, Bool) -> Void)?
    var onEditingChanged: ((Bool) -> Void)?

    private var monitor: Any?
    private var editing = false

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(beginRecording)
        refreshTitle()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func beginRecording() {
        guard !editing else { return }
        peekLog("recorder begin")
        editing = true
        refreshTitle()
        onEditingChanged?(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event)
            return nil
        }
    }

    func cancelRecording() {
        guard editing else { return }
        stopRecording()
        refreshTitle()
        onEditingChanged?(false)
    }

    private func stopRecording() {
        editing = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func handle(_ event: NSEvent) {
        peekLog("recorder key keyCode=\(event.keyCode) flags=\(event.modifierFlags.rawValue)")
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53 {  // Esc
            stopRecording()
            refreshTitle()
            onEditingChanged?(false)
            return
        }
        if event.keyCode == 51 || event.keyCode == 117 {  // Delete
            keyCode = 0
            modifiers = 0
            shortcutEnabled = false
            stopRecording()
            refreshTitle()
            onChange?(0, 0, false)
            onEditingChanged?(false)
            return
        }
        guard flags.contains(.command) || flags.contains(.option) || flags.contains(.control) else {
            NSSound.beep()
            return
        }
        keyCode = UInt32(event.keyCode)
        modifiers = KeyFormat.carbonModifiers(flags)
        shortcutEnabled = true
        stopRecording()
        refreshTitle()
        onChange?(keyCode, modifiers, true)
        onEditingChanged?(false)
    }

    private func refreshTitle() {
        if editing {
            title = "请按下快捷键…（Esc 取消）"
            contentTintColor = .controlAccentColor
        } else if !shortcutEnabled {
            title = "点击录制…"
            contentTintColor = nil
        } else {
            title = KeyFormat.display(keyCode: keyCode, modifiers: modifiers) ?? "点击录制…"
            contentTintColor = nil
        }
    }
}
