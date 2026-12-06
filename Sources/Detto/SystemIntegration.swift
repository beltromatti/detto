import AppKit
import ApplicationServices
import Carbon
import ServiceManagement

enum Shortcut: String, CaseIterable, Identifiable {
    case function, controlOptionSpace, commandShiftSpace, controlShiftSpace, optionD, f8, f9
    var id: String { rawValue }
    var title: String {
        switch self {
        case .function: "Fn 🌐"
        case .controlOptionSpace: L10n.tr("shortcut.controlOptionSpace")
        case .commandShiftSpace: L10n.tr("shortcut.commandShiftSpace")
        case .controlShiftSpace: L10n.tr("shortcut.controlShiftSpace")
        case .optionD: "⌥ D"
        case .f8: "F8"
        case .f9: "F9"
        }
    }

    var binding: (key: Int, modifiers: Int) {
        switch self {
        case .function, .controlOptionSpace: (kVK_Space, controlKey | optionKey)
        case .commandShiftSpace: (kVK_Space, cmdKey | shiftKey)
        case .controlShiftSpace: (kVK_Space, controlKey | shiftKey)
        case .optionD: (kVK_ANSI_D, optionKey)
        case .f8: (kVK_F8, 0)
        case .f9: (kVK_F9, 0)
        }
    }
}

@MainActor
final class Hotkeys {
    private static let signature: OSType = 0x4454544F // DTTO
    private var handler: EventHandlerRef?
    private var primary: EventHotKeyRef?
    private var escape: EventHotKeyRef?
    private var globe = GlobeGesture()
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var functionEnabled = false
    private var registeredShortcut: Shortcut?
    var onFunctionSeen: () -> Void = {}
    var usingEventTap: Bool { tap != nil }
    var onInterrupt: () -> Void = {}
    var onPress: () -> Void = {}
    var onRelease: () -> Void = {}
    var onCancel: () -> Void = {}

    init() {
        let events = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var identity = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &identity)
            guard status == noErr, identity.signature == Hotkeys.signature else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<Hotkeys>.fromOpaque(userData).takeUnretainedValue()
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            MainActor.assumeIsolated {
                if identity.id == 1 {
                    if pressed { owner.onPress() } else { owner.onRelease() }
                } else if pressed {
                    owner.onCancel()
                }
            }
            return noErr
        }, events.count, events, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func register(_ shortcut: Shortcut) -> Bool {
        guard handler != nil else { return false }
        let binding = shortcut.binding
        if let registeredShortcut, primary != nil, registeredShortcut.binding == binding {
            functionEnabled = shortcut == .function
            self.registeredShortcut = shortcut
            if functionEnabled { refreshFunctionMonitoring() }
            else { stopFunctionMonitoring() }
            return true
        }
        let oldPrimary = primary
        var newPrimary: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(binding.key), UInt32(binding.modifiers),
                                         EventHotKeyID(signature: Self.signature, id: 1),
                                         GetApplicationEventTarget(), 0, &newPrimary)
        guard status == noErr, let newPrimary else { return false }
        if let oldPrimary { UnregisterEventHotKey(oldPrimary) }
        primary = newPrimary
        registeredShortcut = shortcut
        functionEnabled = shortcut == .function
        if functionEnabled { refreshFunctionMonitoring() }
        else { stopFunctionMonitoring() }
        return true
    }

    func refreshFunctionMonitoring() {
        guard functionEnabled, tap == nil else { return }
        let events = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        if let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(events), callback: { _, kind, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
                let code = event.getIntegerValueField(.keyboardEventKeycode)
                let flags = event.flags
                MainActor.assumeIsolated {
                    if kind == .tapDisabledByTimeout || kind == .tapDisabledByUserInput {
                        if let tap = owner.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                        owner.interruptGlobe()
                    } else {
                        owner.handleGlobe(isFlags: kind == .flagsChanged, code: Int(code),
                                          fnDown: flags.contains(.maskSecondaryFn),
                                          otherModifiers: !flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty)
                    }
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) {
            removeAppKitMonitors()
            self.tap = tap
            if let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) {
                tapSource = source
                CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            }
            return
        }
        guard localMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handleAppKitGlobe(event) }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handleAppKitGlobe(event) }
        }
    }

    private func handleAppKitGlobe(_ event: NSEvent) {
        handleGlobe(isFlags: event.type == .flagsChanged, code: Int(event.keyCode),
                    fnDown: event.modifierFlags.contains(.function),
                    otherModifiers: !event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty)
    }

    private func handleGlobe(isFlags: Bool, code: Int, fnDown: Bool, otherModifiers: Bool) {
        guard functionEnabled else { return }
        switch globe.receive(isFlags: isFlags, isGlobe: code == kVK_Function,
                             fnDown: fnDown, otherModifiers: otherModifiers) {
        case .press: DispatchQueue.main.async { [weak self] in self?.onFunctionSeen(); self?.onPress() }
        case .release: DispatchQueue.main.async { [weak self] in self?.onRelease() }
        case .interrupt: DispatchQueue.main.async { [weak self] in self?.onInterrupt() }
        case nil: break
        }
    }

    private func interruptGlobe() {
        if globe.active { onInterrupt() }
        globe = GlobeGesture()
    }

    private func removeAppKitMonitors() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
    }

    private func stopFunctionMonitoring() {
        interruptGlobe()
        removeAppKitMonitors()
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tapSource = nil
        tap = nil
    }

    func captureEscape(_ active: Bool) {
        if active, escape == nil {
            RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: Self.signature, id: 2),
                                GetApplicationEventTarget(), 0, &escape)
        } else if !active, let escape {
            UnregisterEventHotKey(escape)
            self.escape = nil
        }
    }
}

struct GlobeGesture {
    enum Action { case press, release, interrupt }
    private(set) var active = false

    mutating func receive(isFlags: Bool, isGlobe: Bool, fnDown: Bool, otherModifiers: Bool) -> Action? {
        if isFlags && isGlobe {
            if !fnDown && active {
                active = false
                return .release
            }
            if fnDown && !otherModifiers && !active {
                active = true
                return .press
            }
        } else if active && (!isFlags || otherModifiers) {
            active = false
            return .interrupt
        }
        return nil
    }
}

@MainActor
enum TextTarget {
    struct Location {
        let app: NSRunningApplication
        let element: AXUIElement?
        let selection: CFTypeRef?
        var bundle: String { app.bundleIdentifier ?? "" }
        var name: String { app.localizedName ?? L10n.tr("fallback.app") }
        var caret: CGRect? {
            guard let element, let selection, CFGetTypeID(selection) == AXValueGetTypeID() else { return nil }
            let selectedRange = selection as! AXValue
            var range = CFRange()
            guard AXValueGetValue(selectedRange, .cfRange, &range) else { return nil }
            var end = CFRange(location: range.location + range.length, length: 0)
            guard let argument = AXValueCreate(.cfRange, &end) else { return nil }
            var found: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                              argument, &found) == .success,
                  let found, CFGetTypeID(found) == AXValueGetTypeID() else { return nil }
            var bounds = CGRect.zero
            guard AXValueGetValue(found as! AXValue, .cgRect, &bounds), !bounds.isNull,
                  bounds.width.isFinite, bounds.height.isFinite, bounds.height > 0 else { return nil }
            return bounds
        }
    }
    enum Delivery { case pasted, kept }
    private static var pendingClipboard: (snapshot: ClipboardSnapshot, count: Int)?
    private static var clipboardRestore: Task<Void, Never>?

    static var authorized: Bool { AXIsProcessTrusted() }

    static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func focus(of app: NSRunningApplication) -> AXUIElement? {
        guard authorized else { return nil }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.15)
        let system = AXUIElementCreateSystemWide()
        guard let value = attribute(kAXFocusedUIElementAttribute, of: application)
                    ?? attribute(kAXFocusedUIElementAttribute, of: system),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid == app.processIdentifier else { return nil }
        return element
    }

    static func location(for app: NSRunningApplication) -> Location {
        let element = focus(of: app)
        return Location(app: app, element: element,
                        selection: element.flatMap { attribute(kAXSelectedTextRangeAttribute, of: $0) })
    }

    static func isSecure(_ element: AXUIElement?) -> Bool {
        if IsSecureEventInputEnabled() { return true }
        guard let element else { return false }
        return (attribute(kAXSubroleAttribute, of: element) as? String) == "AXSecureTextField"
    }

    static func showPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func selectedText(at target: Location?) -> String? {
        guard let target, let previous = target.element, let selection = target.selection,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == target.app.processIdentifier,
              !IsSecureEventInputEnabled(), let now = focus(of: target.app), CFEqual(now, previous),
              !isSecure(now), let range = attribute(kAXSelectedTextRangeAttribute, of: now), CFEqual(range, selection),
              let selected = attribute(kAXSelectedTextAttribute, of: now) as? String,
              !TextEditing.trim(selected).isEmpty, selected.count <= 4_000 else { return nil }
        return selected
    }

    static func deliver(_ text: String, to target: Location?, autoPaste: Bool, replacing expected: String? = nil) -> Delivery {
        guard autoPaste, authorized, let target, !target.app.isTerminated,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == target.app.processIdentifier,
              !IsSecureEventInputEnabled(), let now = focus(of: target.app), !isSecure(now),
              let previous = target.element, CFEqual(now, previous),
              target.selection.map({ selection in
                  attribute(kAXSelectedTextRangeAttribute, of: now).map { CFEqual($0, selection) } ?? false
              }) ?? true
        else { return .kept }

        if let expected, (attribute(kAXSelectedTextAttribute, of: now) as? String) != expected { return .kept }

        // Native text controls can replace the selected range without touching the clipboard.
        var writable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(now, kAXSelectedTextAttribute as CFString, &writable) == .success,
           writable.boolValue,
           AXUIElementSetAttributeValue(now, kAXSelectedTextAttribute as CFString, text as CFString) == .success {
            return .pasted
        }

        guard let keyDown = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return .kept }

        let board = NSPasteboard.general
        let snapshot: ClipboardSnapshot
        if let pendingClipboard, board.changeCount == pendingClipboard.count {
            snapshot = pendingClipboard.snapshot
        } else {
            guard let captured = ClipboardSnapshot.capture(board) else { return .kept }
            snapshot = captured
        }
        clipboardRestore?.cancel()
        pendingClipboard = nil
        board.clearContents()
        guard board.setString(text, forType: .string) else {
            snapshot.restore(to: board)
            return .kept
        }
        board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pendingClipboard = (snapshot, board.changeCount)
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.postToPid(target.app.processIdentifier)
        keyUp.postToPid(target.app.processIdentifier)
        clipboardRestore = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { restoreClipboard() }
        }
        return .pasted
    }

    static func restoreClipboard() {
        clipboardRestore?.cancel()
        clipboardRestore = nil
        if let pendingClipboard, NSPasteboard.general.changeCount == pendingClipboard.count {
            pendingClipboard.snapshot.restore(to: .general)
        }
        pendingClipboard = nil
    }

    @discardableResult
    static func copy(_ text: String) -> Bool {
        let board = NSPasteboard.general
        board.clearContents()
        return board.setString(text, forType: .string)
    }
}

@MainActor
private struct ClipboardSnapshot {
    let items: [NSPasteboardItem]

    static func capture(_ board: NSPasteboard) -> Self? {
        var bytes = 0
        var items: [NSPasteboardItem] = []
        let version = board.changeCount
        for source in board.pasteboardItems ?? [] {
            let item = NSPasteboardItem()
            for type in source.types {
                // Leave file promises and concealed clipboard content exactly as they are.
                let name = type.rawValue.lowercased()
                guard !name.contains("promise"), !name.contains("concealed"),
                      let data = source.data(forType: type) else { return nil }
                bytes += data.count
                guard bytes <= 32_000_000, item.setData(data, forType: type) else { return nil }
            }
            items.append(item)
        }
        guard version == board.changeCount else { return nil }
        return Self(items: items)
    }

    func restore(to board: NSPasteboard) {
        board.clearContents()
        if !items.isEmpty { board.writeObjects(items) }
    }
}
