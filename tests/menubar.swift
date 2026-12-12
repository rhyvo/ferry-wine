// Menu bar reader for tests/menubar.sh (macOS, needs Accessibility permission for the shell).
// It reads and presses the Mac menu bar of one app through the Accessibility API.
//
//   menubar.swift trusted                   exits 0 if this process may use Accessibility
//   menubar.swift unlocked                  exits 0 if the screen isn't locked (a locked screen
//                                           has no menu bar and no key window)
//   menubar.swift find <title> <pid…>       prints the first pid that has a window with that title
//   menubar.swift front <pid>               makes that app the frontmost one
//   menubar.swift windows <pid>             the app's window titles, one per line
//   menubar.swift close <pid> <title>       presses the close button of that window
//   menubar.swift bar <pid>                 the menu bar's titles, one per line (Apple menu first)
//   menubar.swift items <pid> <menu>        opens that menu, prints its items, closes it again:
//                                           title<TAB>enabled|disabled<TAB>checked|-<TAB>shortcut
//                                           (a separator is a line with an empty title, disabled;
//                                           the search field macOS adds to a Help menu is left out)
//   menubar.swift press <pid> <menu> [<submenu>…] <item>   chooses that item
//   menubar.swift key <pid> <keycode> [cmd|rcmd|cmd-opt|cmd-repeat]   sends that key (a Mac virtual
//                                           key code) to the app, with the left Command key, the right
//                                           one, Command-Option, or as a held key repeating
//   menubar.swift quit <pid> [<reason>]     asks the app to quit as the Dock does (a quit Apple event),
//                                           or with a reason (logo, rlgo, rrst, rsdn, rest, shut). That
//                                           needs permission to send it Apple events: it never asks
//                                           for it, and exits 3 without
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
func title(_ e: AXUIElement) -> String { attr(e, kAXTitleAttribute) as? String ?? "" }

func app(_ pid: String) -> AXUIElement {
    guard let p = pid_t(pid) else { fail("bad pid \(pid)") }
    let a = AXUIElementCreateApplication(p)
    AXUIElementSetMessagingTimeout(a, 3)
    return a
}

func menuBarItems(_ a: AXUIElement) -> [AXUIElement] {
    guard let bar = attr(a, kAXMenuBarAttribute) else { return [] }
    return children(bar as! AXUIElement)
}

// The AXMenu under a menu bar item or a menu item with a submenu.
func submenu(_ e: AXUIElement) -> AXUIElement? { children(e).first { (attr($0, kAXRoleAttribute) as? String) == kAXMenuRole } }

func menuItems(_ a: AXUIElement, _ path: [String]) -> (AXUIElement, [AXUIElement]) {
    guard let top = menuBarItems(a).first(where: { title($0) == path[0] }) else { fail("no menu \(path[0])") }
    var element = top
    for name in path.dropFirst() {
        guard let menu = submenu(element), let item = children(menu).first(where: { title($0) == name }) else {
            fail("no item \(name) in \(path.joined(separator: " > "))")
        }
        element = item
    }
    guard let menu = submenu(element) else { fail("\(path.joined(separator: " > ")) has no menu") }
    return (element, children(menu))
}

// A key without a printable character (F3, forward delete...) shows as a menu glyph, Carbon's
// kMenu…Glyph codes; its "character" is then one of AppKit's private-use function-key characters.
let glyphs: [Int: String] = [
    0x02: "⇥", 0x0A: "⌦", 0x0B: "↩", 0x17: "⌫", 0x1B: "⎋", 0x62: "⇞", 0x6B: "⇟", 0x64: "←", 0x65: "→",
    0x68: "↑", 0x6A: "↓", 0x66: "↖", 0x69: "↘", 0x67: "Help",
    0x6F: "F1", 0x70: "F2", 0x71: "F3", 0x72: "F4", 0x73: "F5", 0x74: "F6", 0x75: "F7", 0x76: "F8",
    0x77: "F9", 0x78: "F10", 0x79: "F11", 0x7A: "F12", 0x87: "F13", 0x88: "F14", 0x89: "F15",
    0x8F: "F16", 0x90: "F17", 0x91: "F18", 0x92: "F19",
]

func shortcut(_ item: AXUIElement) -> String {
    var char = attr(item, kAXMenuItemCmdCharAttribute) as? String ?? ""
    if let glyph = attr(item, kAXMenuItemCmdGlyphAttribute) as? Int, glyph != 0 {
        char = glyphs[glyph] ?? "glyph\(glyph)"
    }
    guard !char.isEmpty else { return "" }
    let mods = attr(item, kAXMenuItemCmdModifiersAttribute) as? Int ?? 0
    var s = ""
    if mods & 4 != 0 { s += "⌃" }
    if mods & 2 != 0 { s += "⌥" }
    if mods & 1 != 0 { s += "⇧" }
    if mods & 8 == 0 { s += "⌘" }
    return s + char
}

let args = Array(CommandLine.arguments.dropFirst())
switch (args.first ?? "", args.count) {
case ("trusted", 1):
    exit(AXIsProcessTrusted() ? 0 : 1)
case ("unlocked", 1):
    let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
    exit(session["CGSSessionScreenIsLocked"] as? Bool == true ? 1 : 0)
case ("find", 3...):
    for pid in args.dropFirst(2) {
        let windows = attr(app(pid), kAXWindowsAttribute) as? [AXUIElement] ?? []
        if windows.contains(where: { title($0) == args[1] }) { print(pid); exit(0) }
    }
    exit(1)
case ("front", 2):
    exit(AXUIElementSetAttributeValue(app(args[1]), kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success ? 0 : 1)
case ("windows", 2):
    for w in attr(app(args[1]), kAXWindowsAttribute) as? [AXUIElement] ?? [] { print(title(w)) }
case ("close", 3):
    let windows = attr(app(args[1]), kAXWindowsAttribute) as? [AXUIElement] ?? []
    guard let w = windows.first(where: { title($0) == args[2] }), let button = attr(w, kAXCloseButtonAttribute) else {
        fail("no window \(args[2]) with a close button")
    }
    exit(AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString) == .success ? 0 : 1)
case ("bar", 2):
    for item in menuBarItems(app(args[1])) { print(title(item)) }
case ("items", 3):
    let a = app(args[1])
    guard let top = menuBarItems(a).first(where: { title($0) == args[2] }) else { fail("no menu \(args[2])") }
    // Opening the menu is what makes the app update it (menuNeedsUpdate:, WM_INITMENUPOPUP).
    AXUIElementSetMessagingTimeout(top, 1)
    _ = AXUIElementPerformAction(top, kAXPressAction as CFString)
    usleep(500_000)
    let (_, items) = menuItems(a, [args[2]])
    // macOS adds its own search field to a menu named Help: an item with a text field in it.
    for item in items where !children(item).contains(where: { (attr($0, kAXRoleAttribute) as? String) == kAXTextFieldRole }) {
        let enabled = (attr(item, kAXEnabledAttribute) as? Bool ?? false) ? "enabled" : "disabled"
        let mark = attr(item, kAXMenuItemMarkCharAttribute) as? String ?? ""
        print("\(title(item))\t\(enabled)\t\(mark.isEmpty ? "-" : "checked")\t\(shortcut(item))")
    }
    if let menu = submenu(top) { _ = AXUIElementPerformAction(menu, kAXCancelAction as CFString) }
    // Cancelling the menu alone can close it while AppKit keeps tracking the menu bar (no
    // NSMenuDidEndTrackingNotification, so no WM_EXITMENULOOP); cancelling its title ends that too.
    _ = AXUIElementPerformAction(top, kAXCancelAction as CFString)
case ("quit", 2):
    guard let p = pid_t(args[1]), let a = NSRunningApplication(processIdentifier: p) else { fail("no app \(args[1])") }
    exit(a.terminate() ? 0 : 1)
case ("quit", 3):
    func code(_ s: String) -> OSType { s.utf8.reduce(0) { $0 << 8 | OSType($1) } }
    let event = NSAppleEventDescriptor(eventClass: code("aevt"), eventID: code("quit"),
                                       targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid_t(args[1])!),
                                       returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    event.setAttribute(NSAppleEventDescriptor(enumCode: code(args[2])), forKeyword: code("why?"))
    let status = AESendMessage(event.aeDesc, nil, AESendMode(kAENoReply) | 0x00020000 /* kAEDoNotPromptForUserConsent */, 0)
    if status != noErr { FileHandle.standardError.write("AESendMessage: \(status)\n".data(using: .utf8)!) }
    exit(status == noErr ? 0 : 3)
case ("key", 3...4):
    guard let p = pid_t(args[1]), let code = CGKeyCode(args[2]) else { fail("bad pid or key code") }
    let source = CGEventSource(stateID: .hidSystemState)
    let modifiers = args.count > 3 ? args[3] : ""
    for down in [true, false] {   // Wine drops a function key released at once: hold it a moment
        let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!
        // with the bits that tell the left keys from the right ones (NX_DEVICELCMDKEYMASK...)
        switch modifiers {
        case "cmd", "cmd-repeat": event.flags = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x8)
        case "rcmd": event.flags = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x10)
        case "cmd-opt": event.flags = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | CGEventFlags.maskAlternate.rawValue | 0x28)
        default: break
        }
        if modifiers == "cmd-repeat" && down { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        event.postToPid(p)
        usleep(50_000)
    }
case ("press", 4...):
    let (_, items) = menuItems(app(args[1]), Array(args[2..<(args.count - 1)]))
    guard let item = items.first(where: { title($0) == args.last! }) else { fail("no item \(args.last!)") }
    exit(AXUIElementPerformAction(item, kAXPressAction as CFString) == .success ? 0 : 1)
default:
    fail("Usage: menubar.swift trusted | unlocked | find <title> <pid…> | front <pid> | windows <pid> | close <pid> <title> | bar <pid> | items <pid> <menu> | press <pid> <menu> [<submenu>…] <item> | key <pid> <keycode> [cmd|rcmd|cmd-opt|cmd-repeat] | quit <pid> [<reason>]")
}
