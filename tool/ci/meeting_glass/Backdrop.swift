// A desktop to look at the meeting control against (KAP-1009), on a GitHub
// macOS runner only: a window over the whole main screen, under every other
// app's, drawn light or dark, with a wallpaper's colours and a document's
// lines. It says each click that reaches it, in ms since the epoch and where
// on the screen, top left first.
//
//   backdrop light|dark
import AppKit

let dark = CommandLine.arguments.dropFirst().first == "dark"

final class Scene: NSView {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    let point = NSEvent.mouseLocation
    let top = (NSScreen.screens.first?.frame.height ?? 0) - point.y
    print("click \(Int(Date().timeIntervalSince1970 * 1000)) \(Int(point.x)) \(Int(top))")
    fflush(stdout)
  }

  override func draw(_ dirtyRect: NSRect) {
    let sky = dark
      ? NSGradient(colors: [NSColor(red: 0.05, green: 0.07, blue: 0.16, alpha: 1), NSColor(red: 0.20, green: 0.10, blue: 0.27, alpha: 1)])!
      : NSGradient(colors: [NSColor(red: 0.86, green: 0.92, blue: 1.0, alpha: 1), NSColor(red: 1.0, green: 0.90, blue: 0.82, alpha: 1)])!
    sky.draw(in: bounds, angle: -60)
    let blobs: [(CGFloat, CGFloat, CGFloat, NSColor)] = dark
      ? [(0.82, 0.92, 0.22, .systemIndigo), (0.55, 1.0, 0.16, .systemTeal), (0.95, 0.70, 0.18, .systemPink), (0.25, 0.80, 0.20, .systemPurple)]
      : [(0.82, 0.92, 0.22, .systemOrange), (0.55, 1.0, 0.16, .systemTeal), (0.95, 0.70, 0.18, .systemPink), (0.25, 0.80, 0.20, .systemYellow)]
    for (x, y, r, colour) in blobs {
      let radius = r * bounds.width
      let centre = NSPoint(x: x * bounds.width, y: y * bounds.height)
      let glow = NSGradient(colors: [colour.withAlphaComponent(dark ? 0.75 : 0.65), colour.withAlphaComponent(0)])!
      glow.draw(fromCenter: centre, radius: 0, toCenter: centre, radius: radius, options: [])
    }
    // A document under the top right corner and the top's middle, with lines
    // of text, as a page in an open window would be.
    let page = NSRect(x: bounds.width * 0.42, y: bounds.height * 0.45, width: bounds.width * 0.62, height: bounds.height * 0.6)
    (dark ? NSColor(white: 0.13, alpha: 0.96) : NSColor(white: 1, alpha: 0.96)).setFill()
    NSBezierPath(roundedRect: page, xRadius: 14, yRadius: 14).fill()
    let words = "Weekly design sync. The new place for the toast, the glass in the bar, what moves when the window narrows, who looks at the renders, and when the train leaves. "
    let style = NSMutableParagraphStyle()
    style.lineSpacing = 6
    let text = NSAttributedString(
      string: String(repeating: words, count: 30),
      attributes: [
        .font: NSFont.systemFont(ofSize: 15),
        .foregroundColor: dark ? NSColor(white: 0.85, alpha: 1) : NSColor(white: 0.15, alpha: 1),
        .paragraphStyle: style,
      ])
    text.draw(in: page.insetBy(dx: 28, dy: 24))
  }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let screen = NSScreen.main ?? NSScreen.screens[0]
let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
window.level = .normal
window.ignoresMouseEvents = false
window.collectionBehavior = [.canJoinAllSpaces, .stationary]
window.contentView = Scene(frame: NSRect(origin: .zero, size: screen.frame.size))
window.setFrame(screen.frame, display: true)
window.orderFrontRegardless()
print("backdrop \(dark ? "dark" : "light") on \(screen.frame)")

// The same picture as the desktop's own, so the menu bar, which the window
// stays under, shows it too.
let scene = window.contentView!
if let rep = scene.bitmapImageRepForCachingDisplay(in: scene.bounds) {
  scene.cacheDisplay(in: scene.bounds, to: rep)
  let file = URL(fileURLWithPath: NSTemporaryDirectory() + "kapy292-desktop-\(dark ? "dark" : "light").png")
  do {
    try rep.representation(using: .png, properties: [:])?.write(to: file)
    try NSWorkspace.shared.setDesktopImageURL(file, for: screen, options: [:])
    print("desktop picture set")
  } catch {
    print("desktop picture not set: \(error)")
  }
}
fflush(stdout)
app.run()
