// Notification reader for tests/notify.sh (macOS, needs Accessibility permission for the shell).
// It finds Mac notifications on screen through Notification Center's Accessibility elements.
//
//   notify.swift find <text>      prints the description of each notification on screen whose
//                                 description contains <text> (exits 1 if there is none)
//   notify.swift press <text>     clicks the first such notification
//   notify.swift frontmost        prints the pid of the frontmost app
//   notify.swift center           opens or closes Notification Center (Globe-N), where notifications
//                                 that are no longer (or never were) on screen as banners are
import AppKit
import ApplicationServices

func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success ? value : nil
}

// Notification Center's notification elements (banners, alerts, and those in its list) whose
// description contains text.
func notifications(_ text: String) -> [AXUIElement] {
    var found: [AXUIElement] = []
    func walk(_ e: AXUIElement, _ depth: Int) {
        if depth > 12 { return }
        let subrole = attr(e, kAXSubroleAttribute) as? String ?? ""
        if subrole.hasPrefix("AXNotificationCenter"), (attr(e, kAXDescriptionAttribute) as? String ?? "").contains(text) {
            found.append(e)
            return
        }
        for c in attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(c, depth + 1) }
    }
    for app in NSWorkspace.shared.runningApplications where app.bundleIdentifier == "com.apple.notificationcenterui" {
        let a = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(a, 3)
        for w in attr(a, kAXWindowsAttribute) as? [AXUIElement] ?? [] { walk(w, 0) }
    }
    return found
}

let args = Array(CommandLine.arguments.dropFirst())
switch (args.first ?? "", args.count) {
case ("find", 2):
    let found = notifications(args[1])
    for n in found { print(attr(n, kAXDescriptionAttribute) as? String ?? "") }
    exit(found.isEmpty ? 1 : 0)
case ("press", 2):
    guard let n = notifications(args[1]).first else { exit(1) }
    exit(AXUIElementPerformAction(n, kAXPressAction as CFString) == .success ? 0 : 1)
case ("frontmost", 1):
    print(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)
case ("center", 1):
    let source = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: source, virtualKey: 45 /* N */, keyDown: down)!
        event.flags = .maskSecondaryFn
        event.post(tap: .cghidEventTap)
        usleep(50_000)
    }
    usleep(1_500_000)
default:
    FileHandle.standardError.write("Usage: notify.swift find <text> | press <text> | frontmost | center\n".data(using: .utf8)!)
    exit(2)
}
