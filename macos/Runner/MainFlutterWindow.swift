import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// Held for the window's lifetime: a channel whose only owner is a local
  /// stops answering as soon as `awakeFromNib` returns.
  private var fileKeychainChannel: FlutterMethodChannel?
  private var loginItemChannel: FlutterMethodChannel?
  private var richClipboardChannel: FlutterMethodChannel?
  private var spellCheckChannel: FlutterMethodChannel?
  private var summariesChannel: FlutterMethodChannel?
  private var transcriptionChannel: FlutterMethodChannel?
  private var liveTranslationChannel: FlutterMethodChannel?
  private var audioDecodeChannel: FlutterMethodChannel?
  private var aiMediaChannel: FlutterMethodChannel?
  private var windowMaterialChannel: FlutterMethodChannel?
  private var windowPinChannel: FlutterMethodChannel?
  private var systemRegionChannel: FlutterMethodChannel?
  private var appleImportChannel: FlutterMethodChannel?
  private var fileMenu: FileMenu?
  private var contrastChannel: FlutterMethodChannel?
  private var reduceTransparencyChannel: FlutterMethodChannel?
  private var updaterChannel: FlutterMethodChannel?
  private var toolRunnerChannel: FlutterMethodChannel?
  private var permissionsChannel: FlutterMethodChannel?
  private var appleCalendar: AppleCalendar?
  private var screenCaptureChannel: FlutterMethodChannel?
  private var menuBarPanel: MenuBarPanel?
  private var menuBarIcon: MenuBarIcon?
  private var reminderClock: ReminderClock?
  private var windowButtons: WindowButtons?
  #if DEBUG
    private var testClicksChannel: FlutterMethodChannel?
  #endif

  /// `kill` and Ctrl+C in a terminal would end the process on the spot, with
  /// the last keys typed still waiting to be written. Taken here, they quit
  /// the way the menu's Quit does: the app saves, then goes.
  private var quitSignals: [DispatchSourceSignal] = []

  override func awakeFromNib() {
    let flutterViewController = KapyFlutterViewController()
    flutterViewController.backgroundColor = NSColor.clear

    // The desktop, blurred, behind everything Flutter paints. Flutter's
    // surfaces are opaque until the transparency setting thins them, and the
    // material thins with them: see WindowMaterial.
    let visualEffectView = WindowRootView()
    visualEffectView.blendingMode = .behindWindow
    WindowMaterial.apply(glass: false, amount: 0, to: visualEffectView)

    let hostViewController = NSViewController()
    hostViewController.view = visualEffectView
    hostViewController.addChild(flutterViewController)
    flutterViewController.view.translatesAutoresizingMaskIntoConstraints = false
    visualEffectView.addSubview(flutterViewController.view)
    NSLayoutConstraint.activate([
      flutterViewController.view.leadingAnchor.constraint(equalTo: visualEffectView.leadingAnchor),
      flutterViewController.view.trailingAnchor.constraint(equalTo: visualEffectView.trailingAnchor),
      flutterViewController.view.topAnchor.constraint(equalTo: visualEffectView.topAnchor),
      flutterViewController.view.bottomAnchor.constraint(equalTo: visualEffectView.bottomAnchor),
    ])

    let windowFrame = self.frame
    self.backgroundColor = NSColor.clear
    self.isOpaque = false
    self.titlebarAppearsTransparent = true
    self.contentViewController = hostViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    fileKeychainChannel = FileKeychain.register(
      with: flutterViewController.engine.binaryMessenger
    )
    loginItemChannel = LoginItem.register(
      with: flutterViewController.engine.binaryMessenger
    )
    richClipboardChannel = RichClipboard.register(
      with: flutterViewController.engine.binaryMessenger
    )
    spellCheckChannel = SpellCheck.register(
      with: flutterViewController.engine.binaryMessenger
    )
    summariesChannel = Summaries.register(
      with: flutterViewController.engine.binaryMessenger
    )
    transcriptionChannel = Transcription.register(
      with: flutterViewController.engine.binaryMessenger
    )
    liveTranslationChannel = LiveTranslation.register(
      with: flutterViewController.engine.binaryMessenger
    )
    audioDecodeChannel = AudioDecode.register(
      with: flutterViewController.engine.binaryMessenger
    )
    aiMediaChannel = AiMedia.register(
      with: flutterViewController.engine.binaryMessenger
    )
    windowMaterialChannel = WindowMaterial.register(
      with: flutterViewController.engine.binaryMessenger,
      view: visualEffectView
    )
    windowPinChannel = WindowPin.register(
      with: flutterViewController.engine.binaryMessenger
    )
    systemRegionChannel = SystemRegion.register(
      with: flutterViewController.engine.binaryMessenger
    )
    appleImportChannel = AppleImport.register(
      with: flutterViewController.engine.binaryMessenger
    )
    fileMenu = FileMenu(messenger: flutterViewController.engine.binaryMessenger)
    contrastChannel = ContrastSetting.register(
      with: flutterViewController.engine.binaryMessenger
    )
    reduceTransparencyChannel = ReduceTransparency.register(
      with: flutterViewController.engine.binaryMessenger
    )
    updaterChannel = AppUpdater.register(
      with: flutterViewController.engine.binaryMessenger
    )
    toolRunnerChannel = ToolRunnerClient.register(
      with: flutterViewController.engine.binaryMessenger
    )
    permissionsChannel = Permissions.register(
      with: flutterViewController.engine.binaryMessenger
    )
    appleCalendar = AppleCalendar.register(
      with: flutterViewController.engine.binaryMessenger
    )
    screenCaptureChannel = ScreenCapture.register(
      with: flutterViewController.engine.binaryMessenger,
      window: self
    )

    windowButtons = WindowButtons(window: self)
    #if DEBUG
      testClicksChannel = TestClicks.register(
        window: self, messenger: flutterViewController.engine.binaryMessenger)
    #endif
    visualEffectView.onLayout = { [weak self] in self?.windowButtons?.place() }

    menuBarPanel = MenuBarPanel(engine: flutterViewController.engine)
    menuBarIcon = MenuBarIcon(messenger: flutterViewController.engine.binaryMessenger)
    reminderClock = ReminderClock(messenger: flutterViewController.engine.binaryMessenger)

    for quitSignal in [SIGTERM, SIGINT] {
      signal(quitSignal, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: quitSignal, queue: .main)
      source.setEventHandler { NSApp.terminate(nil) }
      source.resume()
      quitSignals.append(source)
    }

    super.awakeFromNib()
  }
}

/// The Flutter view, drawn in 8-bit colour.
///
/// On Apple silicon the engine gives its window surfaces the 64-bit
/// `BGRA10_XR` layout so that Display P3 colours survive to the screen. This
/// app paints nothing that needs them — every colour in the palette is an
/// sRGB value — and the price is real: eight bytes a pixel instead of four, on
/// every window-sized buffer the renderer keeps. At a Retina window of
/// ordinary size that is eighteen megabytes a surface rather than nine, times
/// the two or three the swapchain holds, plus the multisample target that
/// mirrors the window, plus the pool the driver keeps behind them.
///
/// There is no setting for this. The engine decides in a private
/// `enableWideGamut` accessor on the view controller and reads it through
/// `self`, so a subclass that answers the same selector answers first. The
/// engine's own screen-change path (`updateWideGamutForScreen`) also checks
/// this accessor before touching the view, so it does not switch the format
/// back when the window moves to a P3 display.
///
/// Because the accessor is private, it is not an override in Swift's eyes,
/// only in the runtime's. If a future engine renames it, this quietly stops
/// applying and the surfaces go back to wide gamut; nothing breaks. The
/// pixel format of the window's IOSurface (`vmmap`, look for `FlutterMacOS`)
/// is the way to check it still holds after an engine upgrade: `BGRA` means
/// this is in effect, `w40a` means it is not.
final class KapyFlutterViewController: FlutterViewController {
  @objc func enableWideGamut() -> Bool { false }

  /// Keeps the engine's accessibility tree on so dictation tools can write
  /// into the editor. Owned here because the engine's life is tied to this
  /// controller: `viewWillAppear` is where the engine is launched, and the
  /// tree can only be switched on after that.
  private lazy var accessibilityTree = AccessibilityTree(engine: engine)

  override func viewWillAppear() {
    super.viewWillAppear()
    accessibilityTree.enable()
    AccessibilityText.routeWritesToEngine()
    AccessibilityTextMirror.editIncrementally()
  }
}

/// The window's root view, which says when it has laid out, so the window
/// buttons go back where the sidebar's pane has them after AppKit moves them.
final class WindowRootView: NSVisualEffectView {
  var onLayout: (() -> Void)?

  override func layout() {
    super.layout()
    onLayout?()
  }
}

/// Puts the close, minimise and zoom buttons inside the sidebar's pane, as
/// Liquid Glass Final M1 draws them: the first 26 in from the window's left,
/// and all three centred on the toolbar row's middle line, 32 down. AppKit
/// lays the title bar out again on a resize, a full-screen change or a style
/// change, so they are placed again after each.
final class WindowButtons {
  private weak var window: NSWindow?
  private var observers: [NSObjectProtocol] = []

  /// From the window's left edge to the close button's.
  static let left: CGFloat = 26

  /// From the window's top edge to the buttons' middle line.
  static let middle: CGFloat = 32

  init(window: NSWindow) {
    self.window = window
    let names: [Notification.Name] = [
      NSWindow.didResizeNotification,
      NSWindow.didEndLiveResizeNotification,
      NSWindow.didExitFullScreenNotification,
      NSWindow.didBecomeKeyNotification,
      NSWindow.didChangeScreenNotification,
    ]
    for name in names {
      observers.append(
        NotificationCenter.default.addObserver(
          forName: name, object: window, queue: .main
        ) { [weak self] _ in
          self?.place()
          DispatchQueue.main.async { self?.place() }
        })
    }
  }

  deinit {
    for observer in observers {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  func place() {
    guard let window,
      !window.styleMask.contains(.fullScreen),
      let close = window.standardWindowButton(.closeButton),
      let minimise = window.standardWindowButton(.miniaturizeButton),
      let zoom = window.standardWindowButton(.zoomButton),
      let container = close.superview?.superview
    else { return }
    let height = WindowButtons.middle * 2
    var bar = container.frame
    if bar.size.height != height || bar.origin.y != window.frame.height - height {
      bar.size.height = height
      bar.origin.y = window.frame.height - height
      container.frame = bar
    }
    let pitch = minimise.frame.origin.x - close.frame.origin.x
    for (index, button) in [close, minimise, zoom].enumerated() {
      let origin = NSPoint(
        x: WindowButtons.left + CGFloat(index) * pitch,
        y: (height - button.frame.height) / 2
      )
      if button.frame.origin != origin { button.setFrameOrigin(origin) }
    }
  }
}

/// Tells lib/notify when the time zone or the clock changes, or the Mac
/// wakes, on the `kapynotes/reminders` channel, so the reminders are handed
/// over again: macOS holds each one as an instant, and a reminder is the
/// person's own time.
final class ReminderClock {
  private let channel: FlutterMethodChannel
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "kapynotes/reminders", binaryMessenger: messenger)
    let watched: [(NotificationCenter, Notification.Name)] = [
      (.default, .NSSystemTimeZoneDidChange),
      (.default, .NSSystemClockDidChange),
      (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
    ]
    for (center, name) in watched {
      let observer = center.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] _ in self?.channel.invokeMethod("clockChanged", arguments: nil)
      }
      observers.append((center, observer))
    }
  }

  deinit {
    for (center, observer) in observers {
      center.removeObserver(observer)
    }
  }
}

#if DEBUG
  /// For integration_test/title_bar_click_test.dart, in debug builds only:
  /// clicks at a point of the window, given from its top left as Flutter
  /// measures it, through the system's event queue ("cg") or the app's own
  /// dispatch ("appkit", NSApp.sendEvent), and answers which view AppKit finds there, so a
  /// test shows whether the title bar takes clicks meant for the row.
  enum TestClicks {
    static func register(window: NSWindow, messenger: FlutterBinaryMessenger)
      -> FlutterMethodChannel
    {
      let channel = FlutterMethodChannel(
        name: "kapynotes/test_clicks", binaryMessenger: messenger)
      channel.setMethodCallHandler { [weak window] call, result in
        guard let window, call.method == "click",
          let args = call.arguments as? [String: Any],
          let x = args["x"] as? Double, let y = args["y"] as? Double
        else {
          result(FlutterMethodNotImplemented)
          return
        }
        // A click on a window that isn't key only makes it key, so the
        // test's window comes to the front first, as a person's would be.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let point = NSPoint(x: x, y: window.frame.height - y)
        var chain: [String] = []
        var view = window.contentView?.superview?.hitTest(point)
        while let shown = view, chain.count < 6 {
          chain.append(String(describing: type(of: shown)))
          view = shown.superview
        }
        let found =
          (chain.isEmpty ? "nothing" : chain.joined(separator: " < "))
          + (window.isKeyWindow ? ", key" : ", not key")
        if args["via"] as? String == "appkit" {
          for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
              with: type, location: point, modifierFlags: [],
              timestamp: ProcessInfo.processInfo.systemUptime,
              windowNumber: window.windowNumber, context: nil, eventNumber: 0,
              clickCount: 1, pressure: 1)
            {
              NSApp.sendEvent(event)
            }
          }
        } else {
          let onScreen = window.convertPoint(toScreen: point)
          let height = NSScreen.screens.first?.frame.height ?? 0
          let at = CGPoint(x: onScreen.x, y: height - onScreen.y)
          for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(
              mouseEventSource: nil, mouseType: type, mouseCursorPosition: at,
              mouseButton: .left)?.post(tap: .cghidEventTap)
          }
        }
        result(found)
      }
      return channel
    }
  }
#endif
