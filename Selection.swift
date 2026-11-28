import AppKit
import ApplicationServices
import Carbon

enum ReaderCommand: UInt32 { case input = 1, read, translate }
final class Shortcuts {
    private var handler: EventHandlerRef?
    private var keys = [EventHotKeyRef]()
    let perform: (ReaderCommand) -> Void
    private(set) var unavailable = [String]()

    init(_ perform: @escaping (ReaderCommand) -> Void) {
        self.perform = perform
        let signature: OSType = 0x4C525458 // LRTX
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, pointer in
            guard let event, let pointer else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, id.signature == 0x4C525458,
                let command = ReaderCommand(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Shortcuts>.fromOpaque(pointer).takeUnretainedValue().perform(command)
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let bindings: [(ReaderCommand, Int, String)] = [(.input, kVK_Space, "⌃⌥空格"), (.read, kVK_ANSI_R, "⌃⌥R"), (.translate, kVK_ANSI_T, "⌃⌥T")]
        for (command, code, label) in bindings {
            var key: EventHotKeyRef?
            let id = EventHotKeyID(signature: signature, id: command.rawValue)
            if result == noErr, RegisterEventHotKey(UInt32(code), UInt32(controlKey|optionKey), id, GetApplicationEventTarget(), 0, &key) == noErr, let key {
                keys.append(key)
            } else { unavailable.append(label) }
        }
    }
    deinit {
        for key in keys { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}

enum SelectionReader {
    private static func attribute(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &result) == .success else { return nil }
        return result
    }
    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    private static func secure(_ el: AXUIElement) -> Bool {
        (attribute(el, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole
    }
    private static func text(_ el: AXUIElement) -> String? {
        if let value = attribute(el, kAXSelectedTextAttribute) as? String, !value.isEmpty { return value }
        guard let boxed = attribute(el, kAXSelectedTextRangeAttribute),
              CFGetTypeID(boxed) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(boxed as! AXValue, .cfRange, &range), range.location >= 0, range.length > 0 else { return nil }
        var string: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString, boxed, &string) == .success,
           let value = string as? String, !value.isEmpty { return value }
        if let value = attribute(el, kAXValueAttribute) as? NSString,
           range.location <= value.length, range.length <= value.length - range.location {
            return value.substring(with: NSRange(location: range.location, length: range.length))
        }
        return nil
    }

    static func fetch(pid: pid_t, point: CGPoint?, chromium: Bool) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        if chromium { AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue) }
        let focused = element(attribute(app, kAXFocusedUIElementAttribute))
        if let focused, secure(focused) { return nil }
        var hit: AXUIElement?
        if let point { AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) }
        var visited = Set<CFHashCode>()
        for origin in [hit, focused] {
            var current = origin
            for _ in 0..<7 {
                guard let el = current, visited.insert(CFHash(el)).inserted else { break }
                AXUIElementSetMessagingTimeout(el, 0.25)
                if secure(el) { return nil }
                if let value = text(el)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty { return value }
                current = element(attribute(el, kAXParentAttribute))
            }
        }
        return nil
    }
}

enum SelectionMode: String, CaseIterable {
    case buttons, read, translate, off
    var title: String {
        switch self {
        case .buttons: return "显示朗读和翻译按钮"
        case .read: return "直接朗读英文"
        case .translate: return "直接显示译文"
        case .off: return "仅使用快捷键"
        }
    }
}

final class SelectionWatcher {
    var mode: SelectionMode {
        get { SelectionMode(rawValue: UserDefaults.standard.string(forKey: "selectionMode") ?? "") ?? .buttons }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "selectionMode") }
    }
    var hide: () -> Void = {}
    var choose: (String, NSPoint) -> Void = { _, _ in }
    private var monitor: Any?
    private var start: NSPoint?
    private var request = 0
    private let worker = DispatchQueue(label: "LightReader.selection", qos: .userInitiated)
    func startWatching() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .scrollWheel]) { [weak self] e in
            guard let self else { return }
            let location = NSEvent.mouseLocation
            if e.type != .leftMouseUp {
                request &+= 1
                hide()
                start = e.type == .leftMouseDown ? location : nil
                return
            }
            guard let start else { return }
            self.start = nil
            guard mode != .off, AXIsProcessTrusted(), e.clickCount >= 2 || hypot(start.x-location.x, start.y-location.y) > 4 else { return }
            let ticket = request
            DispatchQueue.main.asyncAfter(deadline: .now()+0.09) { [weak self] in
                guard let self, request == ticket else { return }
                query(at: location) { [weak self] text in
                    guard let self, request == ticket, let text else { return }
                    choose(text, location)
                }
            }
        }
    }
    func invalidate() { request &+= 1; hide() }
    func query(at point: NSPoint?, done: @escaping (String?) -> Void) {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { done(nil); return }
        let pid = app.processIdentifier
        let bundle = app.bundleIdentifier ?? ""
        let chromium = ["chrome","chromium","edge","brave","electron","cursor","vscode","arc"].contains { bundle.lowercased().contains($0) }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let quartz = point.map { CGPoint(x: $0.x, y: top - $0.y) }
        worker.async {
            let value = SelectionReader.fetch(pid: pid, point: quartz, chromium: chromium)
            DispatchQueue.main.async {
                done(NSWorkspace.shared.frontmostApplication?.processIdentifier == pid ? value : nil)
            }
        }
    }
    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
}
