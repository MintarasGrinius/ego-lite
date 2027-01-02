// Ego Keys: a small background helper for the ego lite browser (macOS).
// It shows no icon. Open the app again while it runs to see its options.
//   Control+1 … Control+9   go to that Space, in the order of the Space overview
//   Click the profile name  show the list of profiles instead of the full menu
// It only needs permission to control ego lite, not the whole Mac: the shortcuts are
// registered with macOS and the click lands on a small invisible window of its own, so
// it never watches the keyboard or mouse. It makes no network requests. It stores only the order
// in which profiles were last used.
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement

let egoID = "com.citrolabs.ego.lite"
let digitKeys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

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

/// Profile names, last used first. Kept in this helper's own settings.
func recentProfiles() -> [String] { UserDefaults.standard.stringArray(forKey: "recentProfiles") ?? [] }
func noteUsed(_ name: String) {
    let old = recentProfiles()
    guard !name.isEmpty, old.first != name else { return }
    UserDefaults.standard.set([name] + old.filter { $0 != name }, forKey: "recentProfiles")
}

/// Whether macOS lets this helper control ego lite. From macOS 27.3 this can be allowed for one app only.
func allowed(ask: Bool = false) -> Bool {
    var options: [CFString: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): ask]
    if #available(macOS 27.3, *) { options[kAXTrustedCheckOptionTargetBundleIdentifier] = egoID }
    return AXIsProcessTrustedWithOptions(options as CFDictionary)
}

/// An invisible window that covers one profile button and takes its clicks.
final class Cover: NSPanel {
    var button: AXUIElement?
    var onClick: ((AXUIElement) -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false // Without this, clicks fall through a clear window.
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        contentView = CoverView()
    }
    override var canBecomeKey: Bool { false }
}
final class CoverView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        guard let cover = window as? Cover, let button = cover.button else { return }
        // A click with a modifier key keeps ego's own menu.
        if event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty { cover.onClick?(button) } else { press(button) }
    }
    override func rightMouseDown(with event: NSEvent) {
        if let button = (window as? Cover)?.button { press(button) }
    }
}

final class Helper: NSObject, NSApplicationDelegate {
    let queue = DispatchQueue(label: "ego")
    var pressed: (() -> Void)?
    var hotKeys: [EventHotKeyRef] = []
    var covers: [Cover] = []
    var observer: AXObserver?
    var observedPID: pid_t = 0
    var pending = false

    func applicationDidFinishLaunching(_ n: Notification) {
        listenForHotKeys()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
            center.addObserver(self, selector: #selector(workspaceChanged(_:)), name: name, object: nil)
        }
        if !allowed(ask: true) { openSettings() }
        start()
    }

    /// Waits until the user has allowed control of ego lite, then starts.
    func start() {
        guard allowed() else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.start() }
            return
        }
        update()
        print("ready"); fflush(stdout)
    }

    @objc func workspaceChanged(_ n: Notification) {
        let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard app == nil || app?.bundleIdentifier == egoID else { return }
        // Another app is in front now: do not stay above its windows until the next refresh.
        if n.name == NSWorkspace.didDeactivateApplicationNotification { covers.forEach { $0.orderOut(nil) } }
        if allowed() { update() }
    }

    func update() {
        setHotKeys(NSWorkspace.shared.frontmostApplication?.bundleIdentifier == egoID)
        observe()
        refresh()
    }

    // MARK: Shortcuts, active only while ego is the front app

    func listenForHotKeys() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let helper = Unmanaged<Helper>.fromOpaque(me!).takeUnretainedValue()
            let n = Int(id.id)
            helper.queue.async { goToSpace(n); helper.refresh() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    func setHotKeys(_ on: Bool) {
        if on == !hotKeys.isEmpty { return }
        hotKeys.forEach { UnregisterEventHotKey($0) }
        hotKeys = []
        guard on else { return }
        for (i, key) in digitKeys.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x45474F4B, id: UInt32(i + 1)) // "EGOK"
            if RegisterEventHotKey(UInt32(key), UInt32(controlKey), id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref { hotKeys.append(ref) }
        }
    }

    // MARK: Keeping the covers on the profile buttons

    /// Asks ego to report window changes, so nothing has to run on a timer.
    func observe() {
        guard let (app, ax) = ego() else { observer = nil; observedPID = 0; return }
        guard app.processIdentifier != observedPID else { return }
        var o: AXObserver?
        guard AXObserverCreate(app.processIdentifier, { _, _, _, me in
            Unmanaged<Helper>.fromOpaque(me!).takeUnretainedValue().refresh()
        }, &o) == .success, let o else { return }
        var ok = false
        for name in [kAXWindowMovedNotification, kAXWindowResizedNotification, kAXWindowCreatedNotification,
                     kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification, kAXUIElementDestroyedNotification,
                     kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
                     kAXFocusedUIElementChangedNotification, kAXTitleChangedNotification] {
            if AXObserverAddNotification(o, ax, name as CFString, Unmanaged.passUnretained(self).toOpaque()) == .success { ok = true }
        }
        guard ok else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
        observer = o
        observedPID = app.processIdentifier
    }

    /// Finds the profile buttons again shortly; many requests in a row become one.
    func refresh(after delay: Double = 0.15) {
        DispatchQueue.main.async {
            if self.pending { return }
            self.pending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                self.pending = false
                self.queue.async { self.findButtons() }
            }
        }
    }

    func findButtons() {
        var found: [(button: AXUIElement, frame: CGRect, window: Int, focused: Bool)] = []
        var overviewOpen = false
        if let (app, ax) = ego() {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let onScreen: [(id: Int, frame: CGRect)] = list.compactMap { w in
                guard w[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier, w[kCGWindowLayer as String] as? Int == 0,
                      let id = w[kCGWindowNumber as String] as? Int, let b = w[kCGWindowBounds as String] as? NSDictionary,
                      let r = CGRect(dictionaryRepresentation: b) else { return nil }
                return (id, r)
            }
            let focused = element(attr(ax, "AXFocusedWindow"))
            for window in attr(ax, "AXWindows") as? [AXUIElement] ?? [] {
                let bounds = frame(window)
                guard let match = onScreen.first(where: { $0.frame == bounds }) else { continue }
                let parts = findAll(window) { !Set(classes($0)).isDisjoint(with: ["EgoBrowserAppMenuButton", "IslandThumbnailButton"]) }
                if parts.contains(where: { classes($0).contains("IslandThumbnailButton") }) { overviewOpen = true; continue }
                guard let button = parts.first else { continue }
                let isFocused = focused.map { CFEqual(window, $0) } ?? false
                found.append((button, frame(button), match.id, isFocused))
                if app.isActive, isFocused { noteUsed(str(button, "AXTitle")) }
            }
        }
        DispatchQueue.main.async { self.place(found) }
        if overviewOpen { refresh(after: 0.7) }
    }

    func place(_ found: [(button: AXUIElement, frame: CGRect, window: Int, focused: Bool)]) {
        let height = NSScreen.screens.first?.frame.maxY ?? 0
        let active = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == egoID
        while covers.count < found.count {
            let cover = Cover()
            cover.onClick = { [weak self] button in
                // Let the click finish first; the list then runs its own event loop.
                DispatchQueue.main.async { self?.showProfiles(button) }
            }
            covers.append(cover)
        }
        for (i, cover) in covers.enumerated() {
            guard i < found.count else { cover.button = nil; cover.orderOut(nil); continue }
            let f = found[i].frame
            cover.button = found[i].button
            cover.setFrame(NSRect(x: f.minX, y: height - f.maxY, width: f.width, height: f.height), display: true)
            if active, found[i].focused {
                // ego's window comes to the front on every click, so stay above it at a higher level.
                cover.level = .floating
                cover.orderFrontRegardless()
            } else {
                // Directly above ego's window, so windows in front of ego stay in front of this too.
                cover.level = .normal
                cover.order(.above, relativeTo: found[i].window)
            }
        }
    }

    func showProfiles(_ button: AXUIElement) {
        guard let (app, ax) = ego() else { return }
        app.activate()
        let current = str(button, "AXTitle")
        noteUsed(current)
        let menu = NSMenu()
        menu.autoenablesItems = false
        // The profiles come before the first separator. Last used first; never used ones keep ego's order.
        let items = profileItems(ax)
        let end = items.firstIndex { str($0, "AXTitle").isEmpty } ?? items.count
        let recent = recentProfiles()
        let sorted = items[..<end].enumerated().sorted { a, b in
            let x = recent.firstIndex(of: str(a.element, "AXTitle")) ?? recent.count
            let y = recent.firstIndex(of: str(b.element, "AXTitle")) ?? recent.count
            return (x, a.offset) < (y, b.offset)
        }.map(\.element)
        for source in sorted + items[end...] {
            let title = str(source, "AXTitle")
            if title.isEmpty { menu.addItem(.separator()); continue }
            let item = add(menu, title) { if title != current { press(source) } }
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

    /// Opening the app while it already runs shows its options, because it has no icon of its own.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        app.activate(ignoringOtherApps: true)
        guard app.modalWindow == nil else { return false }
        showOptions()
        // Hiding gives the keyboard back to the app used before; the covers must come back without taking it again.
        app.hide(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { app.unhideWithoutActivation(); self.update() }
        return false
    }
    func showOptions() {
        let ok = allowed()
        let alert = NSAlert()
        alert.messageText = "Ego Keys is running"
        alert.informativeText = ok ? "Control+1 to 9 goes to a Space. Click the profile name to change profile." : "It is not allowed to control ego lite yet."
        alert.addButton(withTitle: "Done").keyEquivalent = "\r"
        alert.addButton(withTitle: "Quit Ego Keys")
        if !ok { alert.addButton(withTitle: "Open the permission page") }
        let login = NSButton(checkboxWithTitle: "Start at login", target: self, action: #selector(toggleLogin(_:)))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        alert.accessoryView = login
        switch alert.runModal() {
        case .alertSecondButtonReturn: NSApplication.shared.terminate(nil)
        case .alertThirdButtonReturn: openSettings()
        default: break
        }
    }
    func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")!)
    }
    @objc func toggleLogin(_ box: NSButton) {
        do {
            if box.state == .on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { NSAlert(error: error).runModal() }
        box.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
}

let helper = Helper()
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.delegate = helper
NSApplication.shared.run()
