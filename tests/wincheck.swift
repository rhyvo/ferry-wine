// Window checker for tests/steam-window.sh (macOS, needs a display and Screen Recording permission).
//
//   swift tests/wincheck.swift list
//       Every on-screen window, one per line: id<TAB>owner pid<TAB>owner name<TAB>WxH<TAB>title
//   swift tests/wincheck.swift measure <window id> <out.png>
//       Captures that one window (screencapture -l, no shadow) into out.png and prints
//       dark=<percent>% colours=<count>: the share of near-black pixels (every channel below 16)
//       and the number of distinct colours, counted at 5 bits per channel so that antialiasing
//       noise doesn't inflate it. An undrawn Wine window measures dark=100% colours=1.
import CoreGraphics
import Foundation
import ImageIO

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(2)
}

func list() {
    let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    for w in info {
        let id = w[kCGWindowNumber as String] as? Int ?? 0
        let pid = w[kCGWindowOwnerPID as String] as? Int ?? 0
        let owner = w[kCGWindowOwnerName as String] as? String ?? ""
        let title = w[kCGWindowName as String] as? String ?? ""
        let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
        print("\(id)\t\(pid)\t\(owner)\t\(Int(b["Width"] ?? 0))x\(Int(b["Height"] ?? 0))\t\(title)")
    }
}

func measure(_ id: String, _ out: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-o", "-l", id, out]
    do { try p.run() } catch { fail("screencapture: \(error)") }
    p.waitUntilExit()
    guard p.terminationStatus == 0,
          let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: out) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fail("couldn't capture window \(id)") }
    let w = image.width, h = image.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let drawn = px.withUnsafeMutableBytes { buf -> Bool in
        guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }
    guard drawn, w * h > 0 else { fail("couldn't read \(out)") }
    var dark = 0
    var colours = Set<Int>()
    for i in stride(from: 0, to: px.count, by: 4) {
        let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
        if r < 16 && g < 16 && b < 16 { dark += 1 }
        colours.insert((r >> 3) << 10 | (g >> 3) << 5 | b >> 3)
    }
    print("dark=\(dark * 100 / (w * h))% colours=\(colours.count) size=\(w)x\(h)")
}

let args = CommandLine.arguments
switch args.count > 1 ? args[1] : "" {
case "list": list()
case "measure" where args.count == 4: measure(args[2], args[3])
default: fail("Usage: wincheck.swift list | measure <window id> <out.png>")
}
