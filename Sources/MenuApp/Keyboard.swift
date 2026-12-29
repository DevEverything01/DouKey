@preconcurrency import ApplicationServices
import AppKit
import Carbon.HIToolbox
import RemoteCore

extension Shortcut {
    var keycaps: [String] {
        if standalone != nil {
            return [
                [
                    54: String(localized: "右 ⌘"), 55: String(localized: "左 ⌘"), 56: String(localized: "左 ⇧"),
                    58: String(localized: "左 ⌥"), 59: String(localized: "左 ⌃"),
                    60: String(localized: "右 ⇧"), 61: String(localized: "右 ⌥"), 62: String(localized: "右 ⌃"),
                    63: "fn",
                ][key] ?? "fn"
            ]
        }
        var caps: [String] = []
        if flags.contains(.maskControl) { caps.append("⌃") }
        if flags.contains(.maskAlternate) { caps.append("⌥") }
        if flags.contains(.maskShift) { caps.append("⇧") }
        if flags.contains(.maskCommand) { caps.append("⌘") }
        let symbols: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: String(localized: "空格"), 51: "⌫", 53: "Esc", 64: "F17", 71: "Clear", 76: "⌤",
            79: "F18", 80: "F19",
            90: "F20",
            96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11", 105: "F13", 106: "F16",
            107: "F14", 109: "F10", 111: "F12", 113: "F15", 114: "Help", 115: "↖", 116: "⇞", 117: "⌦",
            118: "F4", 119: "↘", 120: "F2", 121: "⇟", 122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑",
        ]
        return caps + [symbols[key] ?? translatedKey()]
    }

    /// VoiceOver should pronounce a shortcut even when its punctuation
    /// setting skips the modifier glyphs or the Return arrow.
    var spoken: String {
        let names: [Character: String] = [
            "⌃": "Control", "⌥": "Option", "⇧": "Shift", "⌘": "Command", "↩": "Return", "⌤": "Enter",
            "⇥": "Tab", "⌫": "Delete", "⌦": String(localized: "向前删除"), "↖": "Home", "↘": "End",
            "⇞": String(localized: "上一页"), "⇟": String(localized: "下一页"),
            "←": String(localized: "向左"), "→": String(localized: "向右"), "↓": String(localized: "向下"),
            "↑": String(localized: "向上"),
        ]
        return keycaps.map { cap in
            cap.map { names[$0] ?? String($0) }.joined()
        }.joined(separator: String(localized: "，", comment: "Separator between spoken shortcut keys"))
    }

    private func translatedKey() -> String {
        let fallback = String(localized: "键 \(String(key))")
        guard let input = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
            let raw = TISGetInputSourceProperty(input, kTISPropertyUnicodeKeyLayoutData)
        else { return fallback }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return fallback }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var state: UInt32 = 0
        var length = 0
        var result = [UniChar](repeating: 0, count: 8)
        let status = UCKeyTranslate(
            layout, key, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysMask), &state, result.count, &length, &result)
        guard status == noErr, length > 0 else { return fallback }
        return String(utf16CodeUnits: result, count: length).uppercased()
    }
}

/// This only holds object identities for one gesture. No value, selected text,
/// screen contents or clipboard is requested from any application.
struct Focus {
    let pid: pid_t
    let window: AXUIElement
    let element: AXUIElement

    // Counts and elapsed time only. No key codes or mouse coordinates.
    // This also catches edits inside one shared accessibility element.
    private let inputStamp: [UInt32]
    private static let interactions: [CGEventType] = [
        .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .keyUp, .flagsChanged, .scrollWheel,
    ]
    private static func activity() -> [UInt32] {
        interactions.map {
            CGEventSource.counterForEventType(.combinedSessionState, eventType: $0)
        }
    }

    // A button report may have been waiting behind a user interaction on
    // the main queue. Reject it even if both focus snapshots would match.
    static func quiet(since arrival: Int, now: Int, age: (CGEventType) -> TimeInterval) -> Bool {
        guard arrival >= 0, arrival <= now + 1, now - arrival < 170 else { return false }
        let elapsed = Double(max(0, now - arrival) + 1) / 1000
        return interactions.allSatisfy { age($0) > elapsed }
    }

    static var allowed: Bool {
        #if PRESSMIC_SDK_27_3 || (SWIFT_PACKAGE && compiler(>=6.4.4))
            if #available(macOS 27.3, *) {
                let scope = kAXTrustedCheckOptionTargetBundleIdentifier as String
                return AXIsProcessTrustedWithOptions([scope: kAXTrustedCheckTargetAllApplications] as CFDictionary)
                    || CGPreflightPostEventAccess()
            }
        #endif
        return AXIsProcessTrusted() || CGPreflightPostEventAccess()
    }

    static func request() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        var options: [String: Any] = [prompt: true]
        #if PRESSMIC_SDK_27_3 || (SWIFT_PACKAGE && compiler(>=6.4.4))
            if #available(macOS 27.3, *) {
                options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = kAXTrustedCheckTargetAllApplications
            }
        #endif
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    static func current(since arrival: Int? = nil) -> Focus? {
        let started = uptimeMS()
        guard allowed, !IsSecureEventInputEnabled(),
            let app = NSWorkspace.shared.frontmostApplication,
            app.processIdentifier != getpid(), !app.isTerminated,
            CGEventSource.flagsState(.combinedSessionState).intersection(Shortcut.mask.union(.maskSecondaryFn))
                .isEmpty
        else { return nil }
        let stamp = activity()
        if let arrival,
            !quiet(
                since: arrival, now: uptimeMS(),
                age: {
                    CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
                })
        {
            return nil
        }
        let target = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(target, 0.04)
        var trustworthy = true
        func identity(_ name: String) -> AXUIElement? {
            var ref: CFTypeRef?
            let code = AXUIElementCopyAttributeValue(target, name as CFString, &ref)
            if code == .apiDisabled || code == .cannotComplete || code == .invalidUIElement {
                trustworthy = false
            }
            guard code == .success, let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
            return (ref as! AXUIElement)
        }
        let window = identity(kAXFocusedWindowAttribute)
        let element = identity(kAXFocusedUIElementAttribute)
        guard trustworthy, let window, let element, stamp == activity(),
            uptimeMS() - started < 100,
            NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
        else { return nil }
        return Focus(pid: app.processIdentifier, window: window, element: element, inputStamp: stamp)
    }

    /// Construct the entire chord before posting anything, including releases.
    static func events(for shortcut: Shortcut) -> [CGEvent] {
        guard let source = CGEventSource(stateID: .privateState) else { return [] }
        var sequence: [CGEvent] = []
        for step in shortcut.strokes {
            guard
                let event = CGEvent(
                    keyboardEventSource: source, virtualKey: step.key,
                    keyDown: step.pressed)
            else { return [] }
            if step.modifier { event.type = .flagsChanged }
            event.flags = step.flags
            sequence.append(event)
        }
        return sequence
    }

    func send(_ shortcut: Shortcut) -> Bool {
        let started = uptimeMS()
        guard let end = Self.current(), pid == end.pid, window == end.window, element == end.element,
            inputStamp == end.inputStamp
        else { return false }
        let sequence = Self.events(for: shortcut)
        guard !sequence.isEmpty, Self.activity() == inputStamp,
            NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
            uptimeMS() - started < 100
        else { return false }
        for (index, event) in sequence.enumerated() {
            event.post(tap: .cghidEventTap)
            if shortcut == Shortcut(61), index == 0 {
                // Keep the modifier press and its release distinct for Doubao.
                usleep(30_000)
            }
        }
        return true
    }
}
