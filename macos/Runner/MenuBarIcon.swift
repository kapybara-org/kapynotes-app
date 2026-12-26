import Cocoa
import FlutterMacOS

/// Lets the menu bar icon be pressed through accessibility, as VoiceOver
/// presses it, and stands the next meeting's countdown beside it.
///
/// tray_manager reads clicks on a view it lays over the status item's button
/// and leaves the button itself with no action, so a press that goes to the
/// button, rather than a mouse click, did nothing. This gives the button an
/// action that tells Dart, which treats it as a click on the icon. Mouse
/// clicks still land on tray_manager's view and never reach the button, so a
/// click is never counted twice and a right-click still opens the menu. With
/// a countdown the button grows, so that view is stretched to cover all of
/// it, text included.
///
/// It also tells Dart when the Mac wakes and when its clock or time zone
/// changes, so the countdown is right at once rather than at its next look.
final class MenuBarIcon: NSObject {
  /// The widest the countdown's text may be, in points. With the icon and
  /// the button's own margins the item stays under 200 pt: what is left
  /// right of a 14-inch MacBook's notch with the system's items and seven
  /// other apps'. The name is cut to fit; the time never is.
  static let maxTextWidth: CGFloat = 164

  private let channel: FlutterMethodChannel
  private var countdown: Countdown?

  /// How much of the countdown the menu bar has room for: all of it, the
  /// time alone, or none of it. macOS hides an item that doesn't fit beside
  /// the notch, icon and all, so the text gives way first.
  private var room = Room.all

  private enum Room: Int { case all, timeOnly, iconOnly }

  private struct Countdown: Equatable {
    let name: String?
    let count: Int
    let when: String
    let spoken: String
  }

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "kapynotes/menubar_icon", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "takePresses":
        result(self.takePresses())
      case "setCountdown":
        self.setCountdown(call.arguments as? [String: Any])
        result(nil)
      case "shown":
        result(self.shown())
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    let workspace = NSWorkspace.shared.notificationCenter
    workspace.addObserver(self, selector: #selector(timeChanged), name: NSWorkspace.didWakeNotification, object: nil)
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(timeChanged), name: .NSSystemClockDidChange, object: nil)
    center.addObserver(self, selector: #selector(timeChanged), name: .NSSystemTimeZoneDidChange, object: nil)
    center.addObserver(
      self, selector: #selector(screensChanged),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
  }

  private var buttons: [NSStatusBarButton] {
    NSApp.windows.flatMap { Self.buttons(in: $0.contentView) }
  }

  /// Points the button of each status item this app shows at [pressed], and
  /// answers whether there was one.
  private func takePresses() -> Bool {
    let buttons = self.buttons
    for button in buttons {
      button.target = self
      button.action = #selector(pressed)
    }
    show()
    return !buttons.isEmpty
  }

  private static func buttons(in view: NSView?) -> [NSStatusBarButton] {
    guard let view else { return [] }
    if let button = view as? NSStatusBarButton { return [button] }
    return view.subviews.flatMap { buttons(in: $0) }
  }

  private func setCountdown(_ arguments: [String: Any]?) {
    let next = arguments.flatMap { args -> Countdown? in
      guard let when = args["when"] as? String else { return nil }
      return Countdown(
        name: args["name"] as? String,
        count: args["count"] as? Int ?? 1,
        when: when,
        spoken: args["spoken"] as? String ?? when)
    }
    // Another meeting, or none, may fit where the last didn't.
    if next?.name != countdown?.name || next?.count != countdown?.count { room = .all }
    countdown = next
    show()
  }

  /// The countdown as the button shows it, in as much as [room] allows.
  private func show() {
    for button in buttons {
      let font = NSFont.monospacedDigitSystemFont(
        ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
      button.font = font
      let title = countdown.map { Self.title(for: $0, room: room, font: font) } ?? ""
      button.title = title
      button.imagePosition = title.isEmpty ? .imageOnly : .imageLeft
      button.setAccessibilityLabel(
        countdown.map { "Kapy Notes, \($0.spoken)" } ?? "Kapy Notes")
      Self.stretchClickView(over: button)
    }
    if countdown != nil && room != .iconOnly {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.makeRoom() }
    }
  }

  /// "Standup · in 12 min", with the name cut so the whole fits in
  /// [maxTextWidth]; "2 meetings · in 12 min"; or "in 12 min" alone.
  private static func title(for countdown: Countdown, room: Room, font: NSFont) -> String {
    if room == .iconOnly { return "" }
    let who = countdown.count > 1 ? "\(countdown.count) meetings" : countdown.name
    guard room == .all, let who else { return countdown.when }
    let tail = " · \(countdown.when)"
    let attributes: [NSAttributedString.Key: Any] = [.font: font]
    func width(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: attributes).width }
    if width(who + tail) <= maxTextWidth { return who + tail }
    var name = Array(who)
    while !name.isEmpty {
      name.removeLast()
      let cut = String(name).trimmingCharacters(in: .whitespaces) + "…"
      if width(cut + tail) <= maxTextWidth { return cut + tail }
    }
    return countdown.when
  }

  /// What the button shows now, and whether the click view covers all of
  /// it: for the Mac's integration test.
  private func shown() -> [String: Any]? {
    guard let button = buttons.first else { return nil }
    let width = (button.title as NSString).size(withAttributes: [.font: button.font ?? NSFont.menuBarFont(ofSize: 0)]).width
    let clickViews = button.subviews.filter { NSStringFromClass(type(of: $0)).hasSuffix("TrayIcon") }
    return [
      "title": button.title,
      "width": Double(width),
      "label": button.accessibilityLabel() ?? "",
      "covered": !clickViews.isEmpty && clickViews.allSatisfy { $0.frame.equalTo(button.bounds) },
    ]
  }

  /// tray_manager sizes its click view to the button once, when it is given
  /// an image; a button that grows with its title would leave the text
  /// outside it, where a click reached the button and a right-click nothing.
  private static func stretchClickView(over button: NSStatusBarButton) {
    for view in button.subviews where NSStringFromClass(type(of: view)).hasSuffix("TrayIcon") {
      view.autoresizingMask = [.width, .height]
      view.frame = button.bounds
    }
  }

  /// Gives the text less room while macOS has hidden the item beside the
  /// notch: on a screen with one, an item that fits stands right of it.
  private func makeRoom() {
    guard countdown != nil, room != .iconOnly, let button = buttons.first, Self.isHidden(button) else { return }
    room = Room(rawValue: room.rawValue + 1) ?? .iconOnly
    show()
  }

  private static func isHidden(_ button: NSStatusBarButton) -> Bool {
    guard let window = button.window else { return false }
    let notched = NSScreen.screens.filter { $0.auxiliaryTopRightArea != nil }
    guard !notched.isEmpty else { return false }
    let frame = window.frame
    if let screen = notched.first(where: { $0.frame.intersects(frame) }),
       let right = screen.auxiliaryTopRightArea {
      return frame.minX < right.minX
    }
    return window.screen == nil
  }

  @objc private func screensChanged() {
    guard countdown != nil else { return }
    room = .all
    show()
  }

  @objc private func timeChanged() {
    channel.invokeMethod("timeChanged", arguments: nil)
  }

  @objc private func pressed() {
    channel.invokeMethod("pressed", arguments: nil)
  }
}
