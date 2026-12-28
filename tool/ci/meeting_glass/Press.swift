// Presses the pointer where it is, at once, with no glide (KAP-1009), on a
// GitHub macOS runner only. Prints when, in ms since the epoch, and where.
//
//   press
import CoreGraphics
import Foundation

let point = CGEvent(source: nil)?.location ?? .zero
let at = Int(Date().timeIntervalSince1970 * 1000)
CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
usleep(30_000)
CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
print("\(at) \(Int(point.x)) \(Int(point.y))")
