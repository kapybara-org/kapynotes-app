import Cocoa
import FlutterMacOS

/// The live meeting control: a third Flutter view on the app's own engine, in
/// a borderless panel above the menu bar, at the top edge of the screen or in
/// its top right corner. Backs lib/core/meeting_control_panel.dart.
///
/// Everything in it is Flutter; this places it, orders it in and out, puts
/// the system's glass behind it on macOS 26 and later when asked, and says
/// when the pointer comes over it or leaves. It never takes the
/// keyboard and never brings Kapy Notes forward, so a click on it leaves the
/// call app in front.
final class MeetingControlPanel: NSObject {
  private let engine: FlutterEngine
  private let channel: FlutterMethodChannel
  private var panel: Panel?
  private var controller: FlutterViewController?
  private var tracker: Tracker?

  init(engine: FlutterEngine) {
    self.engine = engine
    channel = FlutterMethodChannel(
      name: "kapynotes/meeting_control",
      binaryMessenger: engine.binaryMessenger
    )
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "isSupported":
      result(MenuBarPanel.isSupported())
    case "screen":
      result(Self.screenInfo(Self.screen()))
    case "show":
      guard MenuBarPanel.isSupported(), let screen = Self.screen() else {
        return result(nil)
      }
      let (panel, viewId) = ensurePanel()
      place(panel, on: screen, args: args)
      panel.alphaValue = 0
      panel.orderFrontRegardless()
      result(viewId)
    case "reveal":
      if let panel, panel.isVisible {
        panel.alphaValue = 1
        panel.invalidateShadow()
      }
      result(nil)
    case "place":
      if let panel, let screen = Self.screen() {
        place(panel, on: screen, args: args)
        result(glass(args["glass"] as? Bool ?? false, radius: CGFloat(args["radius"] as? Double ?? 24)))
      } else {
        result(false)
      }
    case "hide":
      panel?.orderOut(nil)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// The screen with the menu bar the person is looking at: the one with the
  /// key window, which is the call's.
  private static func screen() -> NSScreen? { NSScreen.main ?? NSScreen.screens.first }

  /// The notch, where there is one, and the menu bar's height, so the
  /// control can grow out of the notch rather than sit under it.
  private static func screenInfo(_ screen: NSScreen?) -> [String: Any] {
    guard let screen else { return [:] }
    var info: [String: Any] = [
      "width": Double(screen.frame.width),
      "menuBar": Double(screen.frame.maxY - screen.visibleFrame.maxY),
    ]
    if #available(macOS 12.0, *), screen.safeAreaInsets.top > 0,
      let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea
    {
      info["notchWidth"] = Double(screen.frame.width - left.width - right.width)
      info["notchHeight"] = Double(screen.safeAreaInsets.top)
    }
    return info
  }

  private func ensurePanel() -> (Panel, Int64) {
    if let panel, let controller { return (panel, controller.viewIdentifier) }
    engine.setValue(true, forKey: MenuBarPanel.multiViewIvar)
    _ = MenuBarPanel.routesSemantics
    let controller = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    controller.backgroundColor = .clear
    MenuBarPanel.views.setObject(controller, forKey: NSNumber(value: controller.viewIdentifier))
    let panel = Panel(
      contentRect: NSRect(x: 0, y: 0, width: 360, height: 40),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    panel.contentViewController = controller
    let tracker = Tracker { [weak self] over in
      self?.channel.invokeMethod("hover", arguments: over)
    }
    controller.view.addTrackingArea(
      NSTrackingArea(
        rect: .zero,
        options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
        owner: tracker,
        userInfo: nil))
    self.tracker = tracker
    self.panel = panel
    self.controller = controller
    return (panel, controller.viewIdentifier)
  }

  /// At the top edge, centred and hanging from the very top, over the menu
  /// bar and around the notch; or in the top right corner under the menu
  /// bar, with a shadow.
  private func place(_ panel: Panel, on screen: NSScreen, args: [String: Any]) {
    let width = CGFloat(args["width"] as? Double ?? 360)
    let height = CGFloat(args["height"] as? Double ?? 40)
    let corner = (args["place"] as? String) == "corner"
    let frame: NSRect
    if corner {
      let visible = screen.visibleFrame
      let margin: CGFloat = 10
      frame = NSRect(
        x: visible.maxX - width - margin, y: visible.maxY - height - margin,
        width: width, height: height)
    } else {
      frame = NSRect(
        x: screen.frame.midX - width / 2, y: screen.frame.maxY - height,
        width: width, height: height)
    }
    panel.hasShadow = corner
    panel.setFrame(frame, display: true)
    panel.invalidateShadow()
  }

  /// The corner card and the pill away from the notch stand on the system's
  /// glass, tinted dark so the control's white words read over any desktop,
  /// [radius] round. Says whether the glass is there, so Flutter draws the
  /// control clear only then. Elsewhere, and on older systems, Flutter's own
  /// view is the panel's content, as before.
  private func glass(_ wanted: Bool, radius: CGFloat) -> Bool {
    guard let panel, let controller else { return false }
    if #available(macOS 26.0, *) {
      if wanted {
        let glass: NSGlassEffectView
        if let current = panel.contentView as? NSGlassEffectView {
          glass = current
        } else {
          glass = NSGlassEffectView()
          // The control's words are white: its glass is the dark one on any
          // desktop, light or dark, never the light frost.
          glass.appearance = NSAppearance(named: .darkAqua)
          glass.tintColor = NSColor.black.withAlphaComponent(0.35)
          panel.contentViewController = nil
          controller.view.removeFromSuperview()
          glass.contentView = controller.view
          panel.contentView = glass
        }
        glass.cornerRadius = radius
        panel.invalidateShadow()
        return true
      }
      if let glass = panel.contentView as? NSGlassEffectView {
        glass.contentView = nil
        controller.view.removeFromSuperview()
        panel.contentViewController = controller
        panel.invalidateShadow()
      }
    }
    return false
  }

  private final class Panel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
  }

  /// Says when the pointer comes over the control or leaves it, whichever app
  /// is in front.
  private final class Tracker: NSResponder {
    let changed: (Bool) -> Void
    init(_ changed: @escaping (Bool) -> Void) {
      self.changed = changed
      super.init()
    }
    required init?(coder: NSCoder) { nil }
    override func mouseEntered(with event: NSEvent) { changed(true) }
    override func mouseExited(with event: NSEvent) { changed(false) }
  }
}
