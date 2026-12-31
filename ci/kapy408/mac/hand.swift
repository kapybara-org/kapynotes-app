// A person's hand on the Mac: every press here is a real mouse event at the item's
// centre, never an accessibility press; accessibility only says where things are.
//   hand click NAME [starts]   the button of Kapy Notes called NAME, clicked
//   hand play                  the open meeting's Play or Pause: the button left of its
//                              "0:00 of 1:14", which has a tip but no name on a Mac
//   hand at X Y                a click there
//   hand tray ITEM PICTURE     a right-click on the menu bar icon, a picture, a click on ITEM
//                              (its place from accessibility, else read off the picture)
//   hand voice PICTURE         where the voice note's play button is in that picture: "X Y"
//   hand rec FILE SECONDS      what the default input hears (BlackHole: what the Mac plays)
//   hand note                  click the lower part of the open note, so the caret is in it
//   hand read PICTURE          the words in that picture, one line each, top to bottom
import AVFoundation
import ApplicationServices
import Cocoa
import ImageIO
import Vision

func get(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
  var v: CFTypeRef?
  return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}
func rect(_ e: AXUIElement) -> CGRect {
  guard let p = get(e, "AXPosition"), let s = get(e, "AXSize") else { return .zero }
  var pt = CGPoint.zero, sz = CGSize.zero
  AXValueGetValue(p as! AXValue, .cgPoint, &pt)
  AXValueGetValue(s as! AXValue, .cgSize, &sz)
  return CGRect(origin: pt, size: sz)
}
func role(_ e: AXUIElement) -> String { get(e, "AXRole") as? String ?? "?" }
func kids(_ e: AXUIElement) -> [AXUIElement] { get(e, "AXChildren") as? [AXUIElement] ?? [] }
func names(_ e: AXUIElement) -> [String] {
  ["AXTitle", "AXDescription", "AXValue", "AXHelp"].compactMap { get(e, $0) as? String }.filter { !$0.isEmpty }
}
func all(_ e: AXUIElement, _ depth: Int = 0, _ keep: (AXUIElement) -> Bool) -> [AXUIElement] {
  if role(e) == "AXMenuBar" { return [] }
  var out: [AXUIElement] = keep(e) ? [e] : []
  if depth < 60 { for k in kids(e) { out += all(k, depth + 1, keep) } }
  return out
}
func say(_ r: CGRect) -> String { "\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))" }
func post(_ type: CGEventType, _ p: CGPoint, _ button: CGMouseButton = .left) {
  let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: button)
  if type != .mouseMoved { e?.setIntegerValueField(.mouseEventClickState, value: 1) }
  e?.post(tap: .cghidEventTap)
}
func click(_ p: CGPoint, right: Bool = false) {
  post(.mouseMoved, CGPoint(x: p.x - 3, y: p.y - 2)); usleep(120_000)
  post(.mouseMoved, p); usleep(250_000)
  post(right ? .rightMouseDown : .leftMouseDown, p, right ? .right : .left); usleep(90_000)
  post(right ? .rightMouseUp : .leftMouseUp, p, right ? .right : .left); usleep(90_000)
}
func stop(_ words: String) -> Never { print(words); exit(1) }
func picture(_ path: String) -> CGImage? {
  guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
  return CGImageSourceCreateImageAtIndex(src, 0, nil)
}
let screenWide = Double(CGDisplayBounds(CGMainDisplayID()).width)

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 || args == ["play"] || args == ["note"] else {
  stop("usage: hand click|play|at|tray|voice|rec|note|read …")
}

if args[0] == "at", args.count == 3, let x = Double(args[1]), let y = Double(args[2]) {
  click(CGPoint(x: x, y: y)); print("clicked at \(args[1]),\(args[2]) with the mouse"); exit(0)
}
if args[0] == "read", args.count == 2 {
  guard let img = picture(args[1]) else { stop("no picture") }
  let req = VNRecognizeTextRequest()
  req.recognitionLevel = .accurate
  req.usesLanguageCorrection = false
  try? VNImageRequestHandler(cgImage: img, options: [:]).perform([req])
  let lines = (req.results ?? []).sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }
  var any = false
  for o in lines {
    guard let t = o.topCandidates(1).first?.string, !t.isEmpty else { continue }
    any = true
    print(t)
  }
  if !any { print("no words") }
  exit(0)
}
if args[0] == "rec", args.count == 3, let secs = Double(args[2]) {
  let form: [String: Any] = [
    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000.0, AVNumberOfChannelsKey: 2,
    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
  ]
  guard let r = try? AVAudioRecorder(url: URL(fileURLWithPath: args[1]), settings: form), r.record() else {
    stop("the rig can't record")
  }
  RunLoop.main.run(until: Date(timeIntervalSinceNow: secs)); r.stop(); exit(0)
}

guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.kapybara.kapynotes").first else {
  stop("Kapy Notes isn't running")
}
let root = AXUIElementCreateApplication(app.processIdentifier)
AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 3)
AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)

switch args[0] {
case "click":
  let want = args[1].lowercased(), starts = args.count > 2
  usleep(700_000)
  let hits = all(root) { e in
    role(e) == "AXButton" && names(e).contains { starts ? $0.lowercased().hasPrefix(want) : $0.lowercased() == want }
  }.filter { rect($0).width > 0 }
  guard let hit = hits.first else { stop("no button called '\(args[1])'") }
  // Read before the click: a button that goes away with it has no name after it.
  let r = rect(hit), name = names(hit).first ?? args[1]
  click(CGPoint(x: r.midX, y: r.midY))
  print("clicked '\(name.prefix(60))' at \(Int(r.midX)),\(Int(r.midY)) with the mouse (\(say(r)), \(hits.count) of that name)")

case "play":
  let giveUp = Date(timeIntervalSinceNow: 8)
  var clock = "", button = CGRect.zero
  while button == .zero, Date() < giveUp {
    usleep(500_000)
    let isClock = { (s: String) in s.range(of: "^[0-9]+:[0-9]{2}(:[0-9]{2})? of [0-9]+:[0-9]{2}", options: .regularExpression) != nil }
    guard let time = all(root, 0, { names($0).contains(where: isClock) }).first else { continue }
    clock = names(time).first(where: isClock) ?? ""
    let beside = rect(time)
    let near = all(root) { role($0) == "AXButton" }.map(rect).filter { (r: CGRect) -> Bool in
      if r.width < 24 || r.width > 60 { return false }
      let gap: CGFloat = beside.minX - r.maxX
      let off: CGFloat = abs(r.midY - beside.midY)
      return gap >= -4 && gap < 40 && off < 40
    }
    button = near.first ?? .zero
  }
  guard button != .zero else { stop(clock.isEmpty ? "no player on screen" : "no button beside '\(clock)'") }
  click(CGPoint(x: button.midX, y: button.midY))
  print("clicked the button beside '\(clock)' at \(Int(button.midX)),\(Int(button.midY)) with the mouse (\(say(button)))")

case "tray":
  guard args.count == 3 else { stop("usage: hand tray ITEM PICTURE") }
  guard let bar = get(root, "AXExtrasMenuBar"), let icon = kids(bar as! AXUIElement).first else { stop("no menu bar icon") }
  let place = rect(icon)
  guard place.width > 0 else { stop("the menu bar icon has no place") }
  click(CGPoint(x: place.midX, y: place.midY), right: true)
  let giveUp = Date(timeIntervalSinceNow: 14)
  func items() -> [(String, CGRect)] {
    var out: [(String, CGRect)] = []
    func walk(_ e: AXUIElement, _ d: Int) {
      if role(e) == "AXMenuItem", let t = get(e, "AXTitle") as? String, !t.isEmpty, rect(e).height > 5 { out.append((t, rect(e))) }
      if d < 6 { kids(e).forEach { walk($0, d + 1) } }
    }
    walk(icon, 0)
    if !out.isEmpty { return out }
    let everything = AXUIElementCreateSystemWide()
    var y = place.maxY + 8
    while y < place.maxY + 420, Date() < giveUp {
      var found: AXUIElement?
      if AXUIElementCopyElementAtPosition(everything, Float(place.midX + 12), Float(y), &found) == .success,
        let item = found, role(item) == "AXMenuItem", let t = get(item, "AXTitle") as? String, !t.isEmpty,
        !out.contains(where: { $0.0 == t }) { out.append((t, rect(item))) }
      y += 7
    }
    return out
  }
  var seen: [(String, CGRect)] = []
  while seen.isEmpty, Date() < giveUp { usleep(500_000); seen = items() }
  let cap = Process()
  cap.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); cap.arguments = ["-x", args[2]]
  try? cap.run(); cap.waitUntilExit()
  var how = "accessibility"
  if !seen.contains(where: { $0.0 == args[1] }), let img = picture(args[2]) {
    how = "the picture"; seen = []
    let read = VNRecognizeTextRequest()
    read.recognitionLevel = .accurate; read.usesLanguageCorrection = false
    try? VNImageRequestHandler(cgImage: img, options: [:]).perform([read])
    let wide = CGFloat(screenWide), high = wide * CGFloat(img.height) / CGFloat(img.width)
    for o in read.results ?? [] {
      guard let t = o.topCandidates(1).first?.string else { continue }
      let b = o.boundingBox
      let r = CGRect(x: b.minX * wide, y: (1 - b.maxY) * high, width: b.width * wide, height: b.height * high)
      if r.minX > place.minX - 260, r.minY > place.maxY, r.minY < place.maxY + 420 { seen.append((t, r)) }
    }
  }
  print("right-clicked the icon at \(Int(place.midX)),\(Int(place.midY)); its menu, from \(how): \(seen.isEmpty ? "NOT SEEN" : seen.map { $0.0 }.joined(separator: " / "))")
  guard let item = seen.first(where: { $0.0 == args[1] }) else {
    for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap) }
    stop("NO '\(args[1])' in the icon's menu")
  }
  click(CGPoint(x: item.1.midX, y: item.1.midY))
  print("clicked '\(item.0)' at \(Int(item.1.midX)),\(Int(item.1.midY)) with the mouse")

case "voice":
  usleep(700_000)
  let fields = all(root) { ["AXTextField", "AXTextArea"].contains(role($0)) }.map(rect)
  guard let field = fields.max(by: { $0.width * $0.height < $1.width * $1.height }), field.height > 100 else { stop("no note on screen") }
  guard let img = picture(args[1]) else { stop("no picture") }
  let w = img.width, h = img.height
  var px = [UInt8](repeating: 0, count: w * h * 4)
  px.withUnsafeMutableBytes { raw in
    let c = CGContext(
      data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    c?.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
  }
  let scale = Double(w) / screenWide
  func at(_ x: Int, _ y: Int) -> Int { let i = (y * w + x) * 4; return Int(px[i]) << 16 | Int(px[i + 1]) << 8 | Int(px[i + 2]) }
  let top = Int(Double(field.minY) * scale), low = min(h, Int(Double(field.maxY) * scale))
  let left = Int(Double(field.minX) * scale) + 2, right = min(w, Int(Double(field.maxX) * scale))
  // The card is one block that isn't the page's colour, about 60 high and far wider than
  // that, whatever is drawn on it while it plays; the play button's middle is 29 in from its
  // left edge. A block that isn't wide is never pressed: the × that removes the note is there.
  var count: [Int: Int] = [:]
  for y in stride(from: top, to: low, by: 4) { for x in stride(from: left, to: right, by: 16) { count[at(x, y), default: 0] += 1 } }
  let page = count.max(by: { $0.value < $1.value })?.key ?? 0xFFFFFF
  var first = 0, wideSoFar = 0, middle = 0
  for x in left..<right {
    var y = top, hit = 0
    while y < low {
      if at(x, y) == page { y += 1; continue }
      var to = y + 1
      while to < low, at(x, to) != page { to += 1 }
      let tall = Double(to - y) / scale
      if tall >= 44, tall <= 66 { hit = (y + to) / 2; break }
      y = to
    }
    if hit == 0 || (wideSoFar > 0 && Double(abs(hit - middle)) > 3 * scale) { wideSoFar = 0; continue }
    if wideSoFar == 0 { first = x; middle = hit }
    wideSoFar += 1
    if Double(wideSoFar) >= 200 * scale { print("\(Int(Double(first) / scale) + 29) \(Int(Double(middle) / scale))"); exit(0) }
  }
  stop("no voice note card in the note at \(say(field))")

case "note":
  let fields = all(root) { ["AXTextField", "AXTextArea"].contains(role($0)) }
    .map(rect)
    .filter { $0.width > 200 && $0.height > 80 }
  if let field = fields.max(by: { $0.width * $0.height < $1.width * $1.height }) {
    let y = min(field.maxY - 40, field.minY + field.height * 0.72)
    let p = CGPoint(x: field.midX, y: y)
    click(p)
    print("clicked the note at \(Int(p.x)),\(Int(p.y)) (\(say(field)))")
  } else {
    click(CGPoint(x: 550, y: 480))
    print("clicked the window at 550,480; no text area")
  }

default: stop("usage: hand click|play|at|tray|voice|rec|note|read …")
}
