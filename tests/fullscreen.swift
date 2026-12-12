// Screen helper for tests/fullscreen.sh (macOS, needs Accessibility permission for the shell to click).
//
//   fullscreen.swift screen                 the main display's size in points: <width> <height>
//   fullscreen.swift modes                  its display modes' sizes, one per line
//   fullscreen.swift window <pid>           the frame of the app's largest window on screen, as the
//                                           window server has it: <x> <y> <width> <height>
//   fullscreen.swift click <pid> <x> <y>    clicks there (points from the display's top left corner), but
//                                           only if that app's window is the front one there (exit 2:
//                                           it isn't, nothing was clicked), and puts the pointer back
//   fullscreen.swift idle                   seconds since someone last used the keyboard or pointer
import AppKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(2)
}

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

let args = Array(CommandLine.arguments.dropFirst())
switch (args.first ?? "", args.count) {
case ("screen", 1):
    let b = CGDisplayBounds(CGMainDisplayID())
    print(Int(b.width), Int(b.height))
case ("modes", 1):
    let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
    for m in CGDisplayCopyAllDisplayModes(CGMainDisplayID(), options) as? [CGDisplayMode] ?? [] { print(m.width, m.height) }
case ("window", 2):
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    let frames = all.filter { ($0[kCGWindowOwnerPID as String] as? Int) == Int(args[1]) }
        .compactMap { CGRect(dictionaryRepresentation: $0[kCGWindowBounds as String] as! CFDictionary) }
    guard let f = frames.max(by: { $0.width * $0.height < $1.width * $1.height }) else { exit(1) }
    print(Int(f.minX), Int(f.minY), Int(f.width), Int(f.height))
case ("idle", 1):
    print(Int(CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)))
case ("click", 4):
    guard let x = Double(args[2]), let y = Double(args[3]) else { fail("bad position") }
    let p = CGPoint(x: x, y: y), before = CGEvent(source: nil)!.location
    // Looked up again just before the button goes down: nothing else may ever be clicked.
    func requireInFront() {
        let owner = windowOwner(at: p)
        guard let owner, owner.pid == Int(args[1]) else {
            CGWarpMouseCursorPosition(before)
            fail("not clicked: the window there is \(owner?.name ?? "nobody")'s")
        }
    }
    requireInFront()
    for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)!
        if type == .leftMouseDown { requireInFront() }
        event.post(tap: .cghidEventTap)
        usleep(80_000)
    }
    CGWarpMouseCursorPosition(before)
default:
    fail("Usage: fullscreen.swift screen | modes | window <pid> | idle | click <pid> <x> <y>")
}
