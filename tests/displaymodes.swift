// Display-mode counter for tests/cw-fixes.sh: prints how many of the main display's modes are
// valid ("valid=") and how many of those macOS doesn't mark safe ("unsafe=", the modes patch 0010
// adds on Apple silicon).
import CoreGraphics

let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
let modes = CGDisplayCopyAllDisplayModes(CGMainDisplayID(), options) as? [CGDisplayMode] ?? []
let valid = modes.filter { $0.ioFlags & UInt32(kDisplayModeValidFlag) != 0 }
let unsafe = valid.filter { $0.ioFlags & UInt32(kDisplayModeSafeFlag) == 0 }
print("valid=\(valid.count) unsafe=\(unsafe.count)")
