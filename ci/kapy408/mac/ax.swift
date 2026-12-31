import Cocoa
import ApplicationServices
import ImageIO

func get(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
  var v: CFTypeRef?
  return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}
func text(_ e: AXUIElement) -> String {
  var parts: [String] = []
  for n in ["AXTitle", "AXDescription", "AXValue", "AXHelp"] {
    if let s = get(e, n) as? String, !s.isEmpty { parts.append(s) }
  }
  return parts.joined(separator: " | ")
}
func rect(_ e: AXUIElement) -> CGRect? {
  guard let p = get(e, "AXPosition"), let s = get(e, "AXSize") else { return nil }
  var pt = CGPoint.zero
  var sz = CGSize.zero
  AXValueGetValue(p as! AXValue, .cgPoint, &pt)
  AXValueGetValue(s as! AXValue, .cgSize, &sz)
  return CGRect(origin: pt, size: sz)
}
func show(_ r: CGRect?) -> String {
  guard let r = r else { return "-" }
  return "\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))"
}
func walk(_ e: AXUIElement, _ depth: Int, _ visit: (AXUIElement, Int) -> Bool) -> Bool {
  if visit(e, depth) { return true }
  if depth > 60 { return false }
  guard let kids = get(e, "AXChildren") as? [AXUIElement] else { return false }
  for k in kids { if walk(k, depth + 1, visit) { return true } }
  return false
}
func mouse(_ type: CGEventType, _ p: CGPoint) {
  CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
  usleep(80_000)
}
func click(_ p: CGPoint) {
  mouse(.mouseMoved, p); mouse(.leftMouseDown, p); mouse(.leftMouseUp, p)
}

let args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else { print("usage: ax dump | find T | press T | click T | at X Y | move X Y"); exit(2) }
if cmd == "key", args.count == 3, let code = UInt16(args[1]) {
  var flags: CGEventFlags = []
  for m in args[2].split(separator: ",") {
    switch m {
    case "cmd": flags.insert(.maskCommand)
    case "opt": flags.insert(.maskAlternate)
    case "shift": flags.insert(.maskShift)
    case "ctrl": flags.insert(.maskControl)
    default: break
    }
  }
  for down in [true, false] {
    let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
    e?.flags = flags
    e?.post(tap: .cghidEventTap)
    usleep(60_000)
  }
  exit(0)
}
if cmd == "at" || cmd == "move", args.count == 3, let x = Double(args[1]), let y = Double(args[2]) {
  let p = CGPoint(x: x, y: y)
  if cmd == "at" { click(p) } else { mouse(.mouseMoved, p) }
  exit(0)
}
func image(_ path: String) -> (buf: [UInt8], w: Int, h: Int, scale: Double)? {
  guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
    let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
  let w = img.width, h = img.height
  var buf = [UInt8](repeating: 0, count: w * h * 4)
  buf.withUnsafeMutableBytes { raw in
    let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
  }
  let screen = NSScreen.screens.first?.frame.width ?? CGFloat(w)
  return (buf, w, h, Double(w) / Double(screen))
}
func hex(_ b: [UInt8], _ i: Int) -> String { String(format: "#%02X%02X%02X", b[i], b[i + 1], b[i + 2]) }
if cmd == "px", args.count == 6, let im = image(args[1]), let x = Double(args[2]), let y = Double(args[3]), let w = Double(args[4]), let h = Double(args[5]) {
  var counts: [String: Int] = [:]
  let s = im.scale
  for py in Int(y * s)..<min(im.h, Int((y + h) * s)) {
    for px in Int(x * s)..<min(im.w, Int((x + w) * s)) { counts[hex(im.buf, (py * im.w + px) * 4), default: 0] += 1 }
  }
  let total = counts.values.reduce(0, +)
  let top = counts.sorted { $0.value > $1.value }.prefix(3).map { "\($0.key) \(total > 0 ? $0.value * 100 / total : 0)%" }
  print(top.joined(separator: ", "))
  exit(0)
}
if cmd == "row", args.count == 5, let im = image(args[1]), let x0 = Double(args[2]), let x1 = Double(args[3]), let y = Double(args[4]) {
  let s = im.scale, py = Int(y * s)
  var runs: [String] = []
  var start = Int(x0 * s), last = ""
  for px in Int(x0 * s)...min(im.w - 1, Int(x1 * s)) {
    let c = hex(im.buf, (py * im.w + px) * 4)
    if c != last {
      if !last.isEmpty, px - start >= 4 { runs.append("\(last) \(Int(Double(start) / s))-\(Int(Double(px) / s))") }
      start = px; last = c
    }
  }
  runs.append("\(last) \(Int(Double(start) / s))-\(Int(x1))")
  print(runs.joined(separator: " | "))
  exit(0)
}
guard let running = (ProcessInfo.processInfo.environment["AX_PID"].flatMap { Int32($0) }.flatMap { NSRunningApplication(processIdentifier: $0) }) ?? NSRunningApplication.runningApplications(withBundleIdentifier: "com.kapybara.kapynotes").first else {
  print("Kapy Notes isn't running"); exit(1)
}
let root = AXUIElementCreateApplication(running.processIdentifier)
AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
usleep(700_000)
let want = args.count > 1 ? args[1].lowercased() : ""
var lines = 0
var found: AXUIElement? = nil
switch cmd {
case "dump":
  _ = walk(root, 0) { e, d in
    let t = text(e)
    if !t.isEmpty || d < 3 {
      let role = (get(e, "AXRole") as? String) ?? "?"
      print(String(repeating: " ", count: min(d, 30)) + "\(role) [\(show(rect(e)))] \(t.prefix(90))")
      lines += 1
    }
    return lines > (Int(ProcessInfo.processInfo.environment["AX_MAX"] ?? "") ?? 300)
  }
case "exact":
  let role = args.count > 2 ? args[2] : nil
  var hits = 0
  _ = walk(root, 0) { e, _ in
    let r = (get(e, "AXRole") as? String) ?? "?"
    if let role = role, r != role { return false }
    for n in ["AXTitle", "AXDescription", "AXValue"] {
      if let s = get(e, n) as? String, s.lowercased() == want {
        print("exact \(r) '\(s.prefix(60))' at \(show(rect(e)))"); hits += 1; break
      }
    }
    return hits >= 5
  }
  if hits == 0 { print("no exact: \(args[1])"); exit(1) }
case "xpress":
  var hit: AXUIElement? = nil
  _ = walk(root, 0) { e, _ in
    for n in ["AXTitle", "AXDescription", "AXValue"] {
      if let s = get(e, n) as? String, s.lowercased() == want { hit = e; return true }
    }
    return false
  }
  guard let h = hit else { print("no exact: \(args[1])"); exit(1) }
  let err = AXUIElementPerformAction(h, kAXPressAction as CFString)
  print("pressed exact '\(args[1])' at \(show(rect(h))): \(err == .success ? "done" : "error \(err.rawValue)")")
  if err != .success, let r = rect(h) { click(CGPoint(x: r.midX, y: r.midY)); print("clicked its centre instead") }
case "find", "press", "click":
  _ = walk(root, 0) { e, _ in
    if text(e).lowercased().contains(want) { found = e; return true }
    return false
  }
  guard let e = found else { print("not found: \(args[1])"); exit(1) }
  let r = rect(e)
  print("found \((get(e, "AXRole") as? String) ?? "?") '\(text(e).prefix(90))' at \(show(r))")
  if cmd == "press" {
    let err = AXUIElementPerformAction(e, kAXPressAction as CFString)
    print("AXPress: \(err == .success ? "done" : "error \(err.rawValue)")")
    if err != .success, let r = r { click(CGPoint(x: r.midX, y: r.midY)); print("clicked its centre instead") }
  }
  if cmd == "click", let r = r { click(CGPoint(x: r.midX, y: r.midY)); print("clicked its centre") }
default:
  exit(2)
}
