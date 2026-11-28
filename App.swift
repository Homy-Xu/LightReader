import AppKit
import SwiftUI

final class QuickPanel: NSPanel {
    var onEscape: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, (firstResponder as? NSTextView)?.hasMarkedText() != true { onEscape(); return }
        super.keyDown(with: event)
    }
}
private final class MousePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let reader = Reader()
    let watcher = SelectionWatcher()
    private var shortcuts: Shortcuts!
    private var item: NSStatusItem!
    private var panel: QuickPanel!
    private var bar: NSPanel?
    private var localEvents: Any?
    private var barTimer: Timer?
    private var returnTo: NSRunningApplication?
    private var conflictMessage: String?
    private var selectionSerial = 0
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installMainMenu()
        createPanel()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform.bubble", accessibilityDescription: "轻译点读")
        item.button?.toolTip = "轻译点读"
        let statusMenu = NSMenu()
        statusMenu.delegate = self
        item.menu = statusMenu
        shortcuts = Shortcuts { [weak self] in self?.handle($0) }
        if !shortcuts.unavailable.isEmpty {
            conflictMessage = "快捷键 " + shortcuts.unavailable.joined(separator: "、") + " 被占用，可从菜单栏操作。"
        }
        watcher.hide = { [weak self] in self?.hideBar() }
        watcher.choose = { [weak self] text, point in
            guard let self else { return }
            switch watcher.mode {
            case .buttons: showBar(text, at: point)
            case .read: if Pair.detect(text) == .enzh { reader.read(text) }
            case .translate: showTranslation(text)
            case .off: break
            }
        }
        watcher.startWatching()
        localEvents = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] e in
            guard let self else { return e }
            if e.type == .leftMouseDown, e.window !== bar { hideBar() }
            if e.type == .keyDown, e.keyCode == 53, e.window === panel,
               (panel.firstResponder as? NSTextView)?.hasMarkedText() != true {
                closePanel(); return nil
            }
            return e
        }
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self, panel.isVisible else { return }
            let trusted = AXIsProcessTrusted()
            if reader.trusted != trusted { reader.trusted = trusted }
        }
        showInput()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showInput()
        return false
    }

    private func createPanel() {
        panel = QuickPanel(contentRect: NSRect(x: 0, y: 0, width: 470, height: 405),
                           styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        panel.title = "轻译点读"
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for control: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(control)?.isHidden = true
        }
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 410, height: 370)
        panel.onEscape = { [weak self] in self?.closePanel() }
        let view = ReaderView(reader: reader, permission: { [weak self] in self?.permission() },
                              dismiss: { [weak self] in self?.closePanel() })
        panel.contentView = NSHostingView(rootView: view)
        panel.setContentSize(NSSize(width: 470, height: 405))
        panel.setFrameAutosaveName("LightReader.QuickPanel")
    }

    private func installMainMenu() {
        let main = NSMenu()
        let appRoot = NSMenuItem()
        main.addItem(appRoot)
        let app = NSMenu()
        appRoot.submenu = app
        let services = NSMenu(title: "服务")
        app.addItem(withTitle: "服务", action: nil, keyEquivalent: "").submenu = services
        NSApp.servicesMenu = services
        app.addItem(withTitle: "收起窗口", action: #selector(closePanel), keyEquivalent: "w").target = self
        app.addItem(withTitle: "退出轻译点读", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "编辑")
        let root = NSMenuItem()
        main.addItem(root)
        root.submenu = edit
        for (title, selector, key) in [("撤销","undo:","z"),("重做","redo:","Z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        NSApp.mainMenu = main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ sel: Selector) -> NSMenuItem {
            let entry = menu.addItem(withTitle: title, action: sel, keyEquivalent: "")
            entry.target = self
            return entry
        }
        _ = add("打开翻译框　⌃⌥空格", #selector(showInput))
        _ = add("朗读选区　⌃⌥R", #selector(readSelection))
        _ = add("翻译选区　⌃⌥T", #selector(translateSelection))
        if reader.speaking { _ = add("停止朗读", #selector(stopReading)) }
        menu.addItem(.separator())
        let modes = menu.addItem(withTitle: "鼠标划词后", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for mode in SelectionMode.allCases {
            let opt = submenu.addItem(withTitle: mode.title, action: #selector(changeMode(_:)), keyEquivalent: "")
            opt.target = self; opt.representedObject = mode.rawValue
            opt.state = mode == watcher.mode ? .on : .off
        }
        modes.submenu = submenu
        add("翻译选区时朗读英文", #selector(toggleReading)).state = reader.autoRead ? .on : .off
        if !AXIsProcessTrusted() { _ = add("启用跨应用划词…", #selector(permission)) }
        if let conflictMessage { menu.addItem(withTitle: conflictMessage, action: nil, keyEquivalent: "") }
        menu.addItem(.separator())
        _ = add("退出轻译点读", #selector(quit))
    }

    @objc private func changeMode(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String, let mode = SelectionMode(rawValue: id) {
            watcher.mode = mode; watcher.invalidate()
        }
    }
    @objc private func toggleReading() { reader.autoRead.toggle() }
    @objc private func stopReading() { reader.stop() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc func permission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        reader.trusted = AXIsProcessTrustedWithOptions(options)
        if !reader.trusted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func present(focus: Bool) {
        watcher.invalidate()
        reader.trusted = AXIsProcessTrusted()
        if let foreground = NSWorkspace.shared.frontmostApplication, foreground.processIdentifier != getpid() { returnTo = foreground }
        let point = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        if !panel.isVisible, let area = screen?.visibleFrame {
            var frame = panel.frame
            if !UserDefaults.standard.bool(forKey: "positioned") || !area.contains(frame) {
                frame.origin = NSPoint(x: area.midX-frame.width/2, y: area.midY-frame.height/2+40)
                panel.setFrame(frame, display: false)
                UserDefaults.standard.set(true, forKey: "positioned")
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        if focus {
            DispatchQueue.main.async { [weak self] in
                guard let self, let editor = reader.editor else { return }
                panel.makeFirstResponder(editor)
                editor.selectAll(nil)
            }
        }
    }

    @objc func showInput() {
        selectionSerial &+= 1
        reader.stop()
        reader.setInput("")
        if let conflictMessage { reader.note = conflictMessage }
        present(focus: true)
    }
    func showTranslation(_ text: String) {
        selectionSerial &+= 1
        reader.stop()
        reader.setInput(text, selection: true)
        present(focus: false)
    }
    @objc func closePanel() {
        let active = NSApp.isActive
        if reader.busy { reader.setInput("") }
        reader.stop()
        panel.orderOut(nil)
        if active { returnTo?.activate(options: []) }
        returnTo = nil
    }

    private func hideBar() {
        barTimer?.invalidate(); barTimer = nil
        bar?.orderOut(nil)
        bar = nil
    }
    private func showBar(_ text: String, at point: NSPoint) {
        hideBar()
        let flyout = MousePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        flyout.isOpaque = false; flyout.backgroundColor = .clear; flyout.hasShadow = true
        flyout.level = .popUpMenu
        flyout.hidesOnDeactivate = false
        flyout.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let content = NSHostingView(rootView: SelectionBar(read: { [weak self] in
            self?.hideBar()
            if Pair.detect(text) == .enzh { self?.reader.read(text) }
            else { self?.showTranslationAndRead(text) }
        }, translate: { [weak self] in self?.showTranslation(text) }))
        flyout.contentView = content
        let size = content.fittingSize
        let area = (NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let x = min(max(point.x+6, area.minX+4), area.maxX-size.width-4)
        let y = point.y-size.height-8 >= area.minY ? point.y-size.height-8 : point.y+10
        flyout.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: false)
        bar = flyout
        flyout.orderFrontRegardless()
        barTimer = Timer.scheduledTimer(withTimeInterval: 9, repeats: false) { [weak self] _ in self?.hideBar() }
    }
    private func showTranslationAndRead(_ text: String) {
        // The explicit read command always speaks the English side.
        reader.stop()
        reader.setInput(text, selection: true, forceVoice: true)
        present(focus: false)
    }
    func handle(_ action: ReaderCommand) {
        if action == .input { showInput(); return }
        let apply: (String) -> Void = { [weak self] text in
            guard let self else { return }
            if action == .translate { showTranslation(text) }
            else if Pair.detect(text) == .enzh { reader.read(text) }
            else { showTranslationAndRead(text) }
        }
        if panel.isKeyWindow, NSApp.isActive, let field = panel.firstResponder as? NSTextView {
            let range = field.selectedRange()
            let text = range.length > 0 ? (field.string as NSString).substring(with: range) : reader.input
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { apply(text); return }
        }
        selectionSerial &+= 1
        let ticket = selectionSerial
        watcher.query(at: nil) { [weak self] found in
            guard let self, selectionSerial == ticket else { return }
            if let found { apply(found); return }
            showInput()
            reader.note = AXIsProcessTrusted()
                ? "未读到选区。可粘贴原文，或在原应用的「服务」菜单中选「轻译点读 · 翻译」。"
                : "跨应用划词需要辅助功能权限。也可以直接在上方输入或粘贴。"
        }
    }
    @objc private func readSelection() { handle(.read) }
    @objc private func translateSelection() { handle(.translate) }

    @objc func translateService(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        if let text = pboard.string(forType: .string), !text.isEmpty { showTranslation(text) }
    }
    @objc func readService(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        if let text = pboard.string(forType: .string), !text.isEmpty {
            if Pair.detect(text) == .enzh { reader.read(text) } else { showTranslationAndRead(text) }
        }
    }
}
