// Mac Open/Save panel driver for tests/panels.sh (macOS, needs Accessibility permission for the shell).
// It finds a program's Mac panel (a sheet on one of its windows, or a window of its own) through
// the Accessibility API and works it like a user.
//
//   panels.swift find <pid…>              prints "<pid> <sheet|window> <open-panel|save-panel> <title>"
//                                         for the first of those apps that shows a Mac panel (exit 1: none)
//   panels.swift popup <pid>              the "Show:" pop-up's items, one per line, the chosen one
//                                         first marked with "* "
//   panels.swift choose <pid> <item>      picks that item in the "Show:" pop-up
//   panels.swift checkbox <pid> <title> [on|off]   prints the check box's value (0/1), or sets it
//   panels.swift goto <pid> <path>        Go to Folder (⌘⇧G) with that path, then Return: a folder
//                                         opens, a file is selected
//   panels.swift name <pid> <text>        types the Save panel's name field
//   panels.swift select <pid> <name…>     selects those files in the panel's folder (clicks)
//   panels.swift view <pid> <icons|list>  the file browser's view (⌘1 / ⌘2)
//   panels.swift expand <pid> <folder>    list view: shows that folder's files under it
//   panels.swift alert <pid>              prints the text of an alert sheet on the panel (exit 1: none)
//   panels.swift dismiss <pid>            presses that alert's first button
//   panels.swift frontmost                the frontmost app's pid
//   panels.swift other                    is an app of its own with a small window, for a minute: another
//                                         app to switch to
//   panels.swift where <pid>              the folder the panel shows ("Where:" pop-up)
//   panels.swift press <pid> <OK|Cancel>  presses the panel's Open/Save or Cancel button
//   panels.swift windows <pid>            the app's windows on screen, front to back:
//                                         "<level> <x> <y> <width> <height>"
//   panels.swift layer <pid> <title>      prints the window level of that window of the app and
//                                         the level of a captured display's shield ("<level> <shield>")
import AppKit
import ApplicationServices

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(2)
}

func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success ? value : nil
}

func children(_ e: AXUIElement) -> [AXUIElement] { attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
func role(_ e: AXUIElement) -> String { attr(e, kAXRoleAttribute) as? String ?? "" }
func ident(_ e: AXUIElement) -> String { attr(e, "AXIdentifier") as? String ?? "" }
func title(_ e: AXUIElement) -> String { attr(e, kAXTitleAttribute) as? String ?? "" }
func value(_ e: AXUIElement) -> String { attr(e, kAXValueAttribute).map { "\($0)" } ?? "" }

func app(_ pid: String) -> AXUIElement {
    guard let p = pid_t(pid) else { fail("bad pid \(pid)") }
    let a = AXUIElementCreateApplication(p)
    AXUIElementSetMessagingTimeout(a, 3)
    return a
}

func isPanel(_ e: AXUIElement) -> Bool { ["open-panel", "save-panel"].contains(ident(e)) }

// The app's Mac panel: a window of its own, or a sheet on one of its windows.
func panel(_ a: AXUIElement) -> (AXUIElement, Bool)? {
    for w in attr(a, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
        if isPanel(w) { return (w, false) }
        if let sheet = children(w).first(where: { role($0) == "AXSheet" && isPanel($0) }) { return (sheet, true) }
    }
    return nil
}

func needPanel(_ pid: String) -> AXUIElement {
    guard let (p, _) = panel(app(pid)) else { fail("no Mac panel in \(pid)") }
    return p
}

// Every element under e (depth first), not going into the file browser's lists.
func all(_ e: AXUIElement, _ depth: Int = 0) -> [AXUIElement] {
    if depth > 8 { return [] }
    var found = [e]
    for c in children(e) where !["AXOutline", "AXList", "AXBrowser", "AXTable"].contains(role(c)) { found += all(c, depth + 1) }
    return found
}

// The pop-up right after the "Show:" label in the panel's accessory view.
func showPopup(_ p: AXUIElement) -> AXUIElement {
    let elements = all(p)
    guard let i = elements.firstIndex(where: { role($0) == kAXStaticTextRole && value($0) == "Show:" }),
          let popup = elements[i...].first(where: { role($0) == kAXPopUpButtonRole }) else { fail("no \"Show:\" pop-up") }
    return popup
}

func press(_ e: AXUIElement) -> Bool { AXUIElementPerformAction(e, kAXPressAction as CFString) == .success }

// The process whose window a click at that point would go to, as the window server decides it (it skips
// see-through windows that take no clicks, such as Notification Center's over the whole screen).
func windowOwner(at point: CGPoint) -> (pid: Int, name: String)? {
    _ = NSApplication.shared
    let height = CGDisplayBounds(CGMainDisplayID()).height
    let number = NSWindow.windowNumber(at: NSPoint(x: point.x, y: height - point.y), belowWindowWithWindowNumber: 0)
    let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(number)) as? [[String: Any]])?.first
    guard let pid = info?[kCGWindowOwnerPID as String] as? Int else { return nil }
    return (pid, info?[kCGWindowOwnerName as String] as? String ?? "")
}

// Keys and clicks go to whatever is in front, so right before each one these make sure that is the
// program; if not, nothing is sent.
func requireFrontmost(_ pid: String) {
    let system = AXUIElementCreateSystemWide()
    var front: pid_t = 0
    if let a = attr(system, kAXFocusedApplicationAttribute) { AXUIElementGetPid(a as! AXUIElement, &front) }
    if front == 0 { front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0 }
    guard front == pid_t(pid) else { fail("no key sent: app \(front) is in front, not \(pid)") }
}

func requireInFront(_ pid: String, at point: CGPoint) {
    let owner = windowOwner(at: point)
    guard let owner, owner.pid == Int(pid) else { fail("not clicked: the window there is \(owner?.name ?? "nobody")'s") }
}

// Brings the app forward and the panel to the front, then sends the key.
func key(_ pid: String, _ code: CGKeyCode, _ flags: CGEventFlags = []) {
    let a = app(pid)
    _ = AXUIElementSetAttributeValue(a, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    if let (p, sheet) = panel(a), !sheet { _ = AXUIElementPerformAction(p, kAXRaiseAction as CFString) }
    usleep(300_000)
    let source = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!
        event.flags = flags
        if down { requireFrontmost(pid) }
        event.post(tap: .cghidEventTap)
        usleep(50_000)
    }
}

// Menu items of a pop-up: opening it is what makes the menu readable.
func popupItems(_ popup: AXUIElement) -> [AXUIElement] {
    _ = press(popup)
    usleep(500_000)
    guard let menu = children(popup).first(where: { role($0) == kAXMenuRole }) else { return [] }
    return children(menu)
}

func closeMenu(_ popup: AXUIElement) {
    if let menu = children(popup).first(where: { role($0) == kAXMenuRole }) {
        _ = AXUIElementPerformAction(menu, kAXCancelAction as CFString)
    }
}

let args = Array(CommandLine.arguments.dropFirst())
switch (args.first ?? "", args.count) {
case ("find", 2...):
    for pid in args.dropFirst() {
        if let (p, sheet) = panel(app(pid)) {
            let name = sheet ? (attr(p, kAXDescriptionAttribute) as? String ?? "") : title(p)
            print("\(pid) \(sheet ? "sheet" : "window") \(ident(p)) \(name)")
            exit(0)
        }
    }
    exit(1)
case ("popup", 2):
    let popup = showPopup(needPanel(args[1]))
    let chosen = value(popup)
    let items = popupItems(popup)
    print("* \(chosen)")
    for item in items { print(title(item)) }
    closeMenu(popup)
case ("choose", 3):
    let popup = showPopup(needPanel(args[1]))
    guard let item = popupItems(popup).first(where: { title($0) == args[2] }) else { closeMenu(popup); fail("no item \(args[2])") }
    exit(press(item) ? 0 : 1)
case ("checkbox", 3...4):
    guard let box = all(needPanel(args[1])).first(where: { role($0) == kAXCheckBoxRole && title($0) == args[2] }) else {
        fail("no check box \(args[2])")
    }
    if args.count == 4 {
        let want = args[3] == "on" ? "1" : "0"
        if value(box) != want { _ = press(box) }
        exit(value(box) == want ? 0 : 1)
    }
    print(value(box))
case ("goto", 3):
    key(args[1], 5 /* G */, [.maskCommand, .maskShift])
    // the Go to Folder sheet's text field
    var field: AXUIElement?
    for _ in 0..<20 {
        field = all(needPanel(args[1])).first(where: {
            role($0) == kAXTextFieldRole && !["saveAsNameTextField", "Search"].contains(ident($0)) &&
                (attr($0, kAXSubroleAttribute) as? String ?? "") != "AXSearchField" && attr($0, kAXDescriptionAttribute) as? String != "tag editor"
        })
        if field != nil { break }
        usleep(250_000)
    }
    guard let field else { fail("no Go to Folder field") }
    _ = AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    _ = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, args[2] as CFString)
    usleep(800_000)
    key(args[1], 36 /* Return */)
    usleep(1_500_000)
case ("name", 3):
    guard let field = all(needPanel(args[1])).first(where: { ident($0) == "saveAsNameTextField" }) else { fail("no name field") }
    _ = AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    exit(AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, args[2] as CFString) == .success ? 0 : 1)
case ("select", 3...):
    // Clicks the first file in the panel's folder, then ⌘-clicks the others (the file browser
    // doesn't take a selection or ⌘A through Accessibility).
    func item(_ e: AXUIElement, _ name: String, _ depth: Int) -> AXUIElement? {
        if depth > 12 { return nil }
        if role(e) != kAXRowRole, title(e) == name || title(e).hasPrefix(name + ","), attr(e, kAXPositionAttribute) != nil { return e }
        if [kAXStaticTextRole, kAXTextFieldRole].contains(role(e)), value(e) == name { return e }  /* list view */
        for c in children(e) { if let found = item(c, name, depth + 1) { return found } }
        return nil
    }
    let p = needPanel(args[1])
    // the folder's files may still be coming in
    for _ in 0..<20 where !args.dropFirst(2).allSatisfy({ item(p, $0, 0) != nil }) { usleep(250_000) }
    _ = AXUIElementSetAttributeValue(app(args[1]), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    usleep(600_000)
    let source = CGEventSource(stateID: .hidSystemState)
    for (i, name) in args.dropFirst(2).enumerated() {
        guard let e = item(p, name, 0), let posValue = attr(e, kAXPositionAttribute), let sizeValue = attr(e, kAXSizeAttribute) else {
            fail("no file \(name) in the panel")
        }
        var pos = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(posValue as! AXValue, .cgPoint, &pos)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        let point = CGPoint(x: pos.x + size.width / 2, y: pos.y + size.height / 2)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!
            if i > 0 { event.flags = .maskCommand }
            if type == .leftMouseDown { requireInFront(args[1], at: point) }
            event.post(tap: .cghidEventTap)
            usleep(80_000)
        }
        usleep(400_000)
    }
case ("view", 3):
    // the file browser's view: icons (⌘1) or list (⌘2)
    key(args[1], args[2] == "list" ? 19 /* 2 */ : 18 /* 1 */, [.maskCommand])
    usleep(800_000)
case ("expand", 3):
    // list view: opens the folder's disclosure triangle, so its files show under it
    func row(_ e: AXUIElement, _ depth: Int) -> AXUIElement? {
        if depth > 14 { return nil }
        if role(e) == kAXRowRole, all(e).contains(where: { value($0) == args[2] || title($0) == args[2] }) { return e }
        for c in children(e) where attr(c, kAXDescriptionAttribute) as? String != "sidebar" { if let found = row(c, depth + 1) { return found } }
        return nil
    }
    guard let r = row(needPanel(args[1]), 0) else { fail("no row \(args[2])") }
    if AXUIElementSetAttributeValue(r, "AXDisclosing" as CFString, kCFBooleanTrue) != .success,
       let triangle = all(r).first(where: { role($0) == "AXDisclosureTriangle" }) {
        _ = press(triangle)
    }
    usleep(800_000)
case ("alert", 2):
    // the text of an alert sheet on the panel (exit 1: none)
    guard let sheet = all(needPanel(args[1])).dropFirst().first(where: { role($0) == "AXSheet" }) else { exit(1) }
    for e in all(sheet) where role(e) == kAXStaticTextRole { print(value(e)) }
case ("dismiss", 2):
    // presses the alert sheet's default button
    guard let sheet = all(needPanel(args[1])).dropFirst().first(where: { role($0) == "AXSheet" }),
          let button = all(sheet).first(where: { role($0) == kAXButtonRole }) else { fail("no alert") }
    exit(press(button) ? 0 : 1)
case ("other", 1):
    let other = NSApplication.shared
    other.setActivationPolicy(.regular)
    let window = NSWindow(contentRect: NSRect(x: 40, y: 100, width: 200, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "Ferry panel test: another app"
    window.makeKeyAndOrderFront(nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { exit(0) }
    other.run()
case ("frontmost", 1):
    print(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)
case ("where", 2):
    // the folder the panel shows (its "Where:" pop-up)
    guard let popup = all(needPanel(args[1])).first(where: { ident($0) == "where popup" }) else { fail("no Where: pop-up") }
    print(value(popup))
case ("press", 3):
    let id = args[2] == "OK" ? "OKButton" : "CancelButton"
    guard let button = all(needPanel(args[1])).first(where: { ident($0) == id }) else { fail("no \(args[2]) button") }
    exit(press(button) ? 0 : 1)
case ("windows", 2):
    // every on-screen window of the app, front to back: "<level> <x> <y> <width> <height>"
    for info in CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        where info[kCGWindowOwnerPID as String] as? pid_t == pid_t(args[1]) {
        let b = info[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
        print("\(info[kCGWindowLayer as String] as? Int ?? 0) \(Int(b["X"] ?? 0)) \(Int(b["Y"] ?? 0)) \(Int(b["Width"] ?? 0)) \(Int(b["Height"] ?? 0))")
    }
case ("layer", 3):
    // The AX window's frame finds it among the app's windows in the window server's list (which
    // gives levels without Screen Recording permission, but no titles).
    guard let pid = pid_t(args[1]),
          let w = (attr(app(args[1]), kAXWindowsAttribute) as? [AXUIElement] ?? []).first(where: { title($0) == args[2] }),
          let posValue = attr(w, kAXPositionAttribute), let sizeValue = attr(w, kAXSizeAttribute) else { fail("no window \(args[2])") }
    var pos = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(posValue as! AXValue, .cgPoint, &pos)
    AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    for info in list where info[kCGWindowOwnerPID as String] as? pid_t == pid {
        guard let b = info[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
        if abs((b["X"] ?? 0) - pos.x) < 2 && abs((b["Y"] ?? 0) - pos.y) < 2 && abs((b["Width"] ?? 0) - size.width) < 2 {
            print("\(info[kCGWindowLayer as String] as? Int ?? 0) \(CGShieldingWindowLevel())")
            exit(0)
        }
    }
    fail("window \(args[2]) isn't on screen")
default:
    fail("Usage: panels.swift find <pid…> | popup <pid> | choose <pid> <item> | checkbox <pid> <title> [on|off] | goto <pid> <path> | name <pid> <text> | select <pid> <name…> | view <pid> <icons|list> | expand <pid> <folder> | alert <pid> | dismiss <pid> | frontmost | where <pid> | press <pid> <OK|Cancel> | windows <pid> | layer <pid> <title>")
}
