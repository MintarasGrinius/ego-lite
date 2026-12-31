// Ego Keys: a small menu bar helper for the ego lite browser (macOS).
//   Control+1 … Control+9   go to that Space, in the order of the Space overview
//   Click the profile name  show the list of profiles instead of the full menu
// It only uses the macOS Accessibility API. It makes no network requests and stores nothing.
import AppKit
import ApplicationServices
import ServiceManagement

let egoID = "com.citrolabs.ego.lite"
let digitKeys: [Int64: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]

// MARK: Accessibility helpers

func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}
func str(_ e: AXUIElement, _ name: String) -> String { attr(e, name) as? String ?? "" }
func kids(_ e: AXUIElement) -> [AXUIElement] { attr(e, "AXChildren") as? [AXUIElement] ?? [] }
func classes(_ e: AXUIElement) -> [String] { attr(e, "AXDOMClassList") as? [String] ?? [] }
func element(_ v: CFTypeRef?) -> AXUIElement? {
    guard let v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
    return (v as! AXUIElement)
}
func frame(_ e: AXUIElement) -> CGRect {
    var r = CGRect.zero
    if let v = attr(e, "AXFrame"), CFGetTypeID(v) == AXValueGetTypeID() { AXValueGetValue(v as! AXValue, .cgRect, &r) }
    return r
}
@discardableResult func press(_ e: AXUIElement) -> Bool { AXUIElementPerformAction(e, "AXPress" as CFString) == .success }

/// All matching elements of the browser's own interface; page content is never read.
func findAll(_ e: AXUIElement, depth: Int = 0, _ match: (AXUIElement) -> Bool) -> [AXUIElement] {
    if depth > 28 || str(e, "AXRole") == "AXWebArea" { return [] }
    if match(e) { return [e] }
    return kids(e).flatMap { findAll($0, depth: depth + 1, match) }
}

func ego() -> (app: NSRunningApplication, ax: AXUIElement)? {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: egoID).first else { return nil }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 1)
    return (app, ax)
}

// MARK: Spaces

func spaceCards(_ window: AXUIElement) -> [AXUIElement] {
    let cards = findAll(window) { classes($0).contains("IslandThumbnailButton") }.map { ($0, frame($0)) }
    // Reading order: rows from top to bottom, then left to right.
    return cards.sorted { a, b in
        abs(a.1.midY - b.1.midY) > max(a.1.height, 1) / 2 ? a.1.midY < b.1.midY : a.1.minX < b.1.minX
    }.map(\.0)
}

/// Opens the Space overview, picks card number `n`, and closes the overview again if there is none.
func goToSpace(_ n: Int) {
    guard let (_, ax) = ego(), let window = element(attr(ax, "AXFocusedWindow")) else { return NSSound.beep() }
    var cards = spaceCards(window)
    let opener = findAll(window) { str($0, "AXRole") == "AXButton" && str($0, "AXTitle").hasPrefix("Open Space") }.first
    if cards.isEmpty {
        guard let opener, press(opener) else { return NSSound.beep() }
        let end = Date().addingTimeInterval(2)
        var last = -1
        // Two equal counts in a row mean the overview has finished adding cards.
        while Date() < end {
            cards = spaceCards(window)
            if !cards.isEmpty, cards.count == last { break }
            last = cards.count
            usleep(25_000)
        }
    }
    guard n <= cards.count else {
        if let opener { press(opener) }
        return NSSound.beep()
    }
    for _ in 0..<3 {
        press(cards[n - 1])
        let end = Date().addingTimeInterval(0.5)
        while Date() < end {
            if spaceCards(window).isEmpty { return }
            usleep(25_000)
        }
    }
    NSSound.beep()
}

// MARK: Profiles

func profileItems(_ ax: AXUIElement) -> [AXUIElement] {
    guard let bar = element(attr(ax, "AXMenuBar")),
          let top = kids(bar).first(where: { str($0, "AXTitle") == "Profiles" }),
          let menu = kids(top).first else { return [] }
    return kids(menu)
}

/// The profile button under the mouse, if the click is on it.
func profileButton(at p: CGPoint) -> AXUIElement? {
    // Cheap check first: is the top window here ego's, and is the click in its toolbar?
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    guard let (app, ax) = ego(),
          let top = list.first(where: { w in
              guard (w[kCGWindowLayer as String] as? Int) == 0, let b = w[kCGWindowBounds as String] as? NSDictionary,
                    let r = CGRect(dictionaryRepresentation: b) else { return false }
              return r.contains(p)
          }),
          top[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
          let b = top[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b),
          p.y - r.minY < 60 else { return nil }
    AXUIElementSetMessagingTimeout(ax, 0.3)
    var hit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(ax, Float(p.x), Float(p.y), &hit) == .success else { return nil }
    for _ in 0..<4 {
        guard let e = hit else { return nil }
        if classes(e).contains("EgoBrowserAppMenuButton") { return profileItems(ax).isEmpty ? nil : e }
        hit = element(attr(e, "AXParent"))
    }
    return nil
}

final class Helper: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var tap: CFMachPort?
    var swallowMouseUp = false
    let queue = DispatchQueue(label: "spaces")
    var status: NSStatusItem!
    var pressed: (() -> Void)?

    func applicationDidFinishLaunching(_ n: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = NSImage(systemSymbolName: "square.stack", accessibilityDescription: "Ego Keys")
        status.menu = NSMenu()
        status.menu?.delegate = self
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        start()
    }

    /// Waits until the user has allowed Accessibility, then starts listening.
    func start() {
        guard AXIsProcessTrusted(), makeTap() else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.start() }
            return
        }
        print("ready"); fflush(stdout)
    }

    func makeTap() -> Bool {
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .leftMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: mask, callback: { _, type, event, me in
            let helper = Unmanaged<Helper>.fromOpaque(me!).takeUnretainedValue()
            return helper.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        return true
    }

    /// Returns true when the event was used and must not reach ego.
    func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        case .keyDown:
            let mods = event.flags.intersection([.maskControl, .maskCommand, .maskAlternate, .maskShift])
            guard mods == .maskControl, let n = digitKeys[event.getIntegerValueField(.keyboardEventKeycode)],
                  NSWorkspace.shared.frontmostApplication?.bundleIdentifier == egoID else { return false }
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { queue.async { goToSpace(n) } }
            return true
        case .leftMouseDown:
            // Command, Option, Control or Shift + click keeps ego's own menu.
            guard event.flags.intersection([.maskControl, .maskCommand, .maskAlternate, .maskShift]).isEmpty,
                  let button = profileButton(at: event.location) else { return false }
            swallowMouseUp = true
            DispatchQueue.main.async { self.showProfiles(button) }
            return true
        case .leftMouseUp:
            defer { swallowMouseUp = false }
            return swallowMouseUp
        default: return false
        }
    }

    func showProfiles(_ button: AXUIElement) {
        guard let (app, ax) = ego() else { return }
        app.activate()
        let current = str(button, "AXTitle")
        let menu = NSMenu()
        menu.autoenablesItems = false
        for source in profileItems(ax) {
            let title = str(source, "AXTitle")
            if title.isEmpty { menu.addItem(.separator()); continue }
            let item = add(menu, title) { press(source) }
            item.state = title == current ? .on : .off
        }
        menu.addItem(.separator())
        add(menu, "History, Downloads, Settings…") { press(button) }
        let r = frame(button)
        let height = NSScreen.screens.first?.frame.maxY ?? 0
        pressed = nil
        menu.popUp(positioning: nil, at: NSPoint(x: r.minX, y: height - r.maxY - 4), in: nil)
        // Act after the list has closed.
        DispatchQueue.main.async { self.pressed?(); self.pressed = nil }
    }

    @discardableResult func add(_ menu: NSMenu, _ title: String, _ action: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = action
        menu.addItem(item)
        return item
    }
    @objc func choose(_ item: NSMenuItem) { pressed = item.representedObject as? () -> Void }

    // The helper's own menu bar icon.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let ok = AXIsProcessTrusted()
        menu.addItem(NSMenuItem(title: ok ? "Control+1 to 9: go to a Space" : "Waiting for Accessibility permission", action: nil, keyEquivalent: ""))
        if !ok { menu.addItem(withTitle: "Open Accessibility settings", action: #selector(openSettings), keyEquivalent: "").target = self }
        menu.addItem(.separator())
        let login = menu.addItem(withTitle: "Start at login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(withTitle: "Quit Ego Keys", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    }
    @objc func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
    }
}

let helper = Helper()
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.delegate = helper
NSApplication.shared.run()
