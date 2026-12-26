// The film's hand and eyes (KAP-1009), on a GitHub macOS runner only.
//
//   pointer panel <owner>             the frame of <owner>'s visible window
//                                     above the menu bar, "x y w h", or none
//   pointer wait <owner> <seconds>    waits for that window; prints the ms
//   pointer gone <owner> <seconds>    waits for it to go; prints the ms
//   pointer move <x> <y>              glides the pointer there
//   pointer click <x> <y>             glides there and clicks
//   pointer find <text> <seconds>     waits for <text> on screen, read off a
//                                     screenshot; prints "x y" of its middle,
//                                     in points, or timeout
import AppKit
import CoreGraphics
import Vision

let args = Array(CommandLine.arguments.dropFirst())

func panel(_ owner: String) -> CGRect? {
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  let menu = Int(CGWindowLevelForKey(.mainMenuWindow))
  var best: (Int, CGRect)?
  for window in list {
    guard (window[kCGWindowOwnerName as String] as? String) == owner,
      let layer = window[kCGWindowLayer as String] as? Int, layer > menu + 1,
      (window[kCGWindowAlpha as String] as? Double ?? 0) > 0.5,
      let bounds = window[kCGWindowBounds as String] as? [String: Double]
    else { continue }
    let rect = CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
    if rect.width < 20 { continue }
    if best == nil || layer > best!.0 { best = (layer, rect) }
  }
  return best?.1
}

func now() -> Double { Date().timeIntervalSince1970 }

func waitFor(_ owner: String, _ seconds: Double, present: Bool) -> Int32 {
  let start = now()
  while now() - start < seconds {
    if (panel(owner) != nil) == present {
      print(Int((now() - start) * 1000))
      return 0
    }
    usleep(20_000)
  }
  print("timeout")
  return 1
}

func location() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

func glide(to target: CGPoint) {
  let from = location()
  let steps = 36
  for step in 1...steps {
    let t = Double(step) / Double(steps)
    let eased = t * t * (3 - 2 * t)
    let point = CGPoint(x: from.x + (target.x - from.x) * eased, y: from.y + (target.y - from.y) * eased)
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(16_000)
  }
}

func number(_ i: Int) -> Double { Double(args.count > i ? args[i] : "0") ?? 0 }

/// Where [text] is on the main screen now, read off a screenshot.
func read(_ text: String) -> CGPoint? {
  let file = NSTemporaryDirectory() + "pointer-find.png"
  let shot = Process()
  shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
  shot.arguments = ["-x", "-m", file]
  try? shot.run()
  shot.waitUntilExit()
  guard let image = NSImage(contentsOfFile: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
  else { return nil }
  let request = VNRecognizeTextRequest()
  request.recognitionLevel = .accurate
  request.usesLanguageCorrection = false
  try? VNImageRequestHandler(cgImage: image).perform([request])
  let screen = CGDisplayBounds(CGMainDisplayID())
  let wanted = text.lowercased()
  for observation in request.results ?? [] {
    guard let candidate = observation.topCandidates(1).first,
      candidate.string.lowercased().contains(wanted)
    else { continue }
    let start = candidate.string.lowercased().range(of: wanted)!
    let box = (try? candidate.boundingBox(for: start))?.boundingBox ?? observation.boundingBox
    return CGPoint(x: box.midX * screen.width, y: (1 - box.midY) * screen.height)
  }
  return nil
}

switch args.first {
case "find":
  let start = now()
  while now() - start < number(2) {
    if let point = read(args[1]) {
      print("\(Int(point.x)) \(Int(point.y))")
      exit(0)
    }
    usleep(250_000)
  }
  print("timeout")
  exit(1)
case "panel":
  if let rect = panel(args[1]) {
    print("\(Int(rect.minX)) \(Int(rect.minY)) \(Int(rect.width)) \(Int(rect.height))")
  } else {
    print("none")
  }
case "wait":
  exit(waitFor(args[1], number(2), present: true))
case "gone":
  exit(waitFor(args[1], number(2), present: false))
case "move":
  glide(to: CGPoint(x: number(1), y: number(2)))
case "click":
  let point = CGPoint(x: number(1), y: number(2))
  glide(to: point)
  usleep(150_000)
  CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
  usleep(90_000)
  CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
default:
  print("pointer panel|wait|gone|move|click|find")
  exit(2)
}
