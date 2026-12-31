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
//   hand note                  click empty note space below the cards, never on a card
//   hand cards [DIR]           how many voice-note cards are in the open note, scrolling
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
func wheel(_ p: CGPoint, _ dy: Int32) {
  post(.mouseMoved, p)
  usleep(80_000)
  guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0) else { return }
  e.location = p
  e.post(tap: .cghidEventTap)
}
func grab(_ path: String) -> CGImage? {
  let cap = Process()
  cap.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
  cap.arguments = ["-x", path]
  try? cap.run()
  cap.waitUntilExit()
  return picture(path)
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
guard args.count >= 2 || args == ["play"] || args == ["note"] || args.first == "cards" else {
  stop("usage: hand click|play|at|tray|voice|rec|note|cards|read …")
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
  // Click only a patch of the page's own colour below every card. The card and
  // its "Turn on transcription" are gray, so they are never that patch. The
  // gap between cards is too small to pass. Never fall back to a fixed point.
  let areas = all(root) { ["AXTextField", "AXTextArea"].contains(role($0)) }.map(rect).filter { $0.width > 40 && $0.height > 16 }
  guard let field = areas.filter({ $0.width > 200 && $0.height > 80 }).max(by: { $0.width * $0.height < $1.width * $1.height }) else {
    stop("no note on screen")
  }
  let others = areas.filter { abs($0.width - field.width) > 40 || abs($0.height - field.height) > 40 }
  let searchTop = others.filter { $0.height < 72 && $0.width > 160 && $0.minY > field.midY }.map(\.minY).min() ?? field.maxY
  let shot = "/tmp/race-note.png"
  var landed: CGPoint?
  var cards = 0
  var sign: Int32 = -480
  var flips = 0
  var prevMark = -1
  var scrolls = 0
  for _ in 0..<8 {
    guard let img = grab(shot) else { stop("no picture of the note") }
    let w = img.width, h = img.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    px.withUnsafeMutableBytes { raw in
      let c = CGContext(
        data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      c?.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    let scale = Double(w) / screenWide
    func at(_ x: Int, _ y: Int) -> Int {
      guard x >= 0, y >= 0, x < w, y < h else { return -1 }
      let i = (y * w + x) * 4
      return Int(px[i]) << 16 | Int(px[i + 1]) << 8 | Int(px[i + 2])
    }
    let top = max(0, Int(Double(field.minY) * scale))
    let low = min(h - 1, Int(Double(field.maxY) * scale))
    let left = max(0, Int(Double(field.minX) * scale))
    let right = min(w - 1, Int(Double(field.maxX) * scale))
    var tally: [Int: Int] = [:]
    var lit = 0
    var mark = 0
    for y in stride(from: top, to: low, by: 4) {
      for x in stride(from: left, to: right, by: 8) {
        let c = at(x, y)
        mark = mark &+ c
        if c >= 0 && (c >> 16) >= 248 && ((c >> 8) & 255) >= 248 && (c & 255) >= 248 {
          tally[c, default: 0] += 1
          lit += 1
        }
      }
    }
    let page = lit >= 40 ? (tally.max(by: { $0.value < $1.value })?.key ?? -1) : -1
    var bottoms: [Int] = []
    var runStart = -1
    var runEnd = -1
    for y in stride(from: top, to: low, by: 2) {
      var best = 0, wide = 0, x = left
      while x < right {
        if page >= 0 && at(x, y) == page { wide = 0 } else { wide += 2 }
        if wide > best { best = wide }
        x += 2
      }
      // A voice-note card is about 60pt tall and far wider than the toast.
      // The toast is shorter and narrower, so it must not hide the white below the cards.
      if page >= 0 && Double(best) / scale >= 220 {
        if runStart < 0 { runStart = y }
        runEnd = y
      } else if runStart >= 0 {
        let tall = Double(runEnd - runStart) / scale
        if tall >= 40 && tall <= 76 { bottoms.append(runEnd) }
        runStart = -1
      }
    }
    if runStart >= 0 {
      let tall = Double(runEnd - runStart) / scale
      if tall >= 40 && tall <= 76 { bottoms.append(runEnd) }
    }
    cards = bottoms.count
    let floor = min(field.maxY - 18, searchTop - 14)
    let ceiling = bottoms.isEmpty
      ? field.minY + min(field.height * 0.4, CGFloat(150))
      : CGFloat(Double(bottoms.max() ?? top) / scale + 16)
    func clear(_ p: CGPoint) -> Bool {
      if page < 0 || p.y < ceiling || p.y > floor || p.x < field.minX + 24 || p.x > field.maxX - 24 { return false }
      if others.contains(where: { $0.insetBy(dx: -8, dy: -8).contains(p) }) { return false }
      let cx = Int(Double(p.x) * scale), cy = Int(Double(p.y) * scale)
      for dy in stride(from: -10, through: 10, by: 4) {
        for dx in stride(from: -14, through: 14, by: 4) {
          if at(cx + Int(Double(dx) * scale), cy + Int(Double(dy) * scale)) != page { return false }
        }
      }
      return true
    }
    var found: CGPoint?
    if page >= 0, ceiling + 8 < floor {
      var y = ceiling + 8
      while y + 10 < floor, found == nil {
        var step: CGFloat = 0
        while found == nil, step <= field.width / 2 {
          let xs = step == 0 ? [field.midX] : [field.midX + step, field.midX - step]
          for x in xs where clear(CGPoint(x: x, y: y)) { found = CGPoint(x: x, y: y); break }
          step += 20
        }
        y += 12
      }
    }
    if let found { landed = found; break }
    if prevMark >= 0, mark == prevMark, flips < 1 { sign = -sign; flips += 1 }
    prevMark = mark
    print("note: no empty patch below \(cards) cards, scrolling")
    wheel(CGPoint(x: field.midX, y: min(field.midY, field.minY + 90)), sign)
    scrolls += 1
    usleep(450_000)
  }
  guard let landed else { stop("no empty note below the cards; not clicking a card") }
  click(landed)
  print("clicked the empty note at \(Int(landed.x)),\(Int(landed.y)) below \(cards) cards after \(scrolls) scrolls (\(say(field)))")

case "cards":
  // Count voice-note cards in the open note. Same band as the click: about 60pt
  // tall and at least 220pt wide, so the toast is not a card. Scroll both ways
  // and keep a fingerprint of each band so a card is not counted twice.
  let areas = all(root) { ["AXTextField", "AXTextArea"].contains(role($0)) }.map(rect).filter { $0.width > 40 && $0.height > 16 }
  guard let field = areas.filter({ $0.width > 200 && $0.height > 80 }).max(by: { $0.width * $0.height < $1.width * $1.height }) else {
    stop("no note on screen")
  }
  let shot = "/tmp/race-cards.png"
  let dir = args.count >= 2 ? args[1] : ""
  var seen = Set<Int>()
  var sign: Int32 = -640
  var flips = 0
  var prevMark = -1
  var scrolls = 0
  for _ in 0..<16 {
    guard let img = grab(shot) else { stop("no picture of the note") }
    let w = img.width, h = img.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    px.withUnsafeMutableBytes { raw in
      let c = CGContext(
        data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      c?.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    let scale = Double(w) / screenWide
    func at(_ x: Int, _ y: Int) -> Int {
      guard x >= 0, y >= 0, x < w, y < h else { return -1 }
      let i = (y * w + x) * 4
      return Int(px[i]) << 16 | Int(px[i + 1]) << 8 | Int(px[i + 2])
    }
    let top = max(0, Int(Double(field.minY) * scale))
    let low = min(h - 1, Int(Double(field.maxY) * scale))
    let left = max(0, Int(Double(field.minX) * scale))
    let right = min(w - 1, Int(Double(field.maxX) * scale))
    var tally: [Int: Int] = [:]
    var lit = 0
    var mark = 0
    for y in stride(from: top, to: low, by: 4) {
      for x in stride(from: left, to: right, by: 8) {
        let c = at(x, y)
        mark = mark &+ c
        if c >= 0 && (c >> 16) >= 248 && ((c >> 8) & 255) >= 248 && (c & 255) >= 248 {
          tally[c, default: 0] += 1
          lit += 1
        }
      }
    }
    let page = lit >= 40 ? (tally.max(by: { $0.value < $1.value })?.key ?? -1) : -1
    var runStart = -1
    var runEnd = -1
    func take(_ y0: Int, _ y1: Int) {
      let tall = Double(y1 - y0) / scale
      guard page >= 0, tall >= 40, tall <= 76 else { return }
      var finger = y1 - y0
      for y in [y0 + 4, (y0 + y1) / 2, y1 - 4] {
        var x = left + 8
        while x < right - 8 {
          let c = at(x, y)
          if c >= 0 && c != page { finger = finger &* 16777619 &+ c }
          x += 6
        }
      }
      seen.insert(finger)
    }
    for y in stride(from: top, to: low, by: 2) {
      var best = 0, wide = 0, x = left
      while x < right {
        if page >= 0 && at(x, y) == page { wide = 0 } else { wide += 2 }
        if wide > best { best = wide }
        x += 2
      }
      if page >= 0 && Double(best) / scale >= 220 {
        if runStart < 0 { runStart = y }
        runEnd = y
      } else if runStart >= 0 {
        take(runStart, runEnd)
        runStart = -1
      }
    }
    if runStart >= 0 { take(runStart, runEnd) }
    if !dir.isEmpty {
      let dest = (dir as NSString).appendingPathComponent(String(format: "cards-%02d.png", scrolls))
      try? FileManager.default.removeItem(atPath: dest)
      try? FileManager.default.copyItem(atPath: shot, toPath: dest)
    }
    if prevMark >= 0, mark == prevMark {
      if flips >= 1 { break }
      sign = -sign
      flips += 1
    }
    prevMark = mark
    wheel(CGPoint(x: field.midX, y: min(field.midY, field.minY + 90)), sign)
    scrolls += 1
    usleep(450_000)
  }
  print("cards: \(seen.count) after \(scrolls) scrolls")

default: stop("usage: hand click|play|at|tray|voice|rec|note|cards|read …")
}
