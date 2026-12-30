import XCTest

// KAPY-385 one-off: drives SpringBoard to Kapy Notes' icon on the Home Screen,
// then through Edit > Customize to each icon look, and to Settings' row for
// the app. Pictures go to OUT; nothing here fails the run.
final class IconLooks: XCTestCase {
  let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  lazy var out = ProcessInfo.processInfo.environment["OUT"] ?? NSTemporaryDirectory()

  func note(_ s: String) {
    print("KAPY385 \(s)")
    let url = URL(fileURLWithPath: out).appendingPathComponent("ios-log.txt")
    let line = (s + "\n").data(using: .utf8)!
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line); try? h.close() } else { try? line.write(to: url) }
  }

  func shot(_ name: String) {
    let png = XCUIScreen.main.screenshot().pngRepresentation
    let url = URL(fileURLWithPath: out).appendingPathComponent(name + ".png")
    do { try png.write(to: url); note("picture \(name).png") } catch { note("no picture \(name): \(error)") }
    let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png"); a.name = name; a.lifetime = .keepAlways; add(a)
  }

  func dump(_ why: String, _ app: XCUIApplication) {
    let url = URL(fileURLWithPath: out).appendingPathComponent("tree-\(why).txt")
    try? app.debugDescription.write(to: url, atomically: true, encoding: .utf8)
    note("tree \(why)")
  }

  func icon() -> XCUIElement? {
    XCUIDevice.shared.press(.home); sleep(1); XCUIDevice.shared.press(.home); sleep(2)
    for page in 0..<6 {
      let i = sb.icons["Kapy Notes"]
      if i.exists && i.isHittable { note("icon on page \(page) at \(i.frame)"); return i }
      sb.swipeLeft(); sleep(2)
    }
    dump("no-icon", sb)
    return nil
  }

  func tapFirst(_ names: [String], in app: XCUIApplication, wait: Double = 4) -> Bool {
    let deadline = Date().addingTimeInterval(wait)
    repeat {
      for n in names {
        for q in [app.buttons, app.menuItems, app.cells, app.staticTexts, app.otherElements] {
          let e = q[n]
          if e.exists && e.isHittable { e.tap(); note("tapped '\(n)'"); return true }
        }
      }
      usleep(300_000)
    } while Date() < deadline
    return false
  }

  func look(_ name: String) {
    guard let i = icon() else { return }
    let f = i.frame
    // An empty spot below the icon's row, or above it near the bottom.
    let screen = sb.frame
    let y = f.maxY + 160 < screen.maxY - 200 ? f.maxY + 120 : f.minY - 120
    sb.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: screen.midX, dy: y)).press(forDuration: 1.6)
    sleep(2)
    if !tapFirst(["Edit"], in: sb) {
      if tapFirst(["Edit Home Screen"], in: sb) { sleep(2); _ = tapFirst(["Edit"], in: sb) } else { dump("no-edit-\(name)", sb); XCUIDevice.shared.press(.home); return }
    }
    sleep(1)
    if !tapFirst(["Customize"], in: sb) { dump("no-customize-\(name)", sb); XCUIDevice.shared.press(.home); return }
    sleep(2)
    if !tapFirst([name], in: sb) { dump("no-\(name)", sb); XCUIDevice.shared.press(.home); return }
    sleep(2)
    shot("ios-\(name.lowercased())-sheet")
    XCUIDevice.shared.press(.home); sleep(2)
    XCUIDevice.shared.press(.home); sleep(2)
    if let i2 = icon() { note("\(name): icon at \(i2.frame)"); sleep(1); shot("ios-\(name.lowercased())") }
  }

  func testLooks() {
    continueAfterFailure = true
    note("screen \(XCUIScreen.main.screenshot().image.size)")
    if icon() != nil { shot("ios-default") }
    for name in ["Dark", "Clear", "Tinted", "Default"] { look(name) }
    // Smaller: Spotlight's result, and Settings' row for the app.
    XCUIDevice.shared.press(.home); sleep(1)
    sb.swipeDown(); sleep(2)
    sb.typeText("Kapy Notes"); sleep(3)
    shot("ios-spotlight")
    XCUIDevice.shared.press(.home); sleep(1)
    let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    settings.launch(); sleep(3)
    if tapFirst(["Apps"], in: settings, wait: 6) {
      sleep(2)
      for _ in 0..<12 {
        let row = settings.cells["Kapy Notes"]
        if row.exists && row.isHittable { break }
        settings.swipeUp(); sleep(1)
      }
      shot("ios-settings-apps")
    } else { dump("settings", settings) }
  }
}
