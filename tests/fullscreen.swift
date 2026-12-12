// Screen helper for tests/fullscreen.sh (macOS, needs Accessibility permission for the shell to click).
//
//   fullscreen.swift screen                 the main display's size in points: <width> <height>
//   fullscreen.swift modes                  its display modes' sizes, one per line
//   fullscreen.swift window <pid>           the frame of the app's largest window on screen, as the
//                                           window server has it: <x> <y> <width> <height>
//   fullscreen.swift click <x> <y>          clicks there (points from the display's top left corner)
import AppKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(2)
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
case ("click", 3):
    guard let x = Double(args[1]), let y = Double(args[2]) else { fail("bad position") }
    let p = CGPoint(x: x, y: y)
    for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
        usleep(80_000)
    }
default:
    fail("Usage: fullscreen.swift screen | modes | window <pid> | click <x> <y>")
}
