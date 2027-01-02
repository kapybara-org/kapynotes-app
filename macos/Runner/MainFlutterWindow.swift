import Cocoa
import FlutterMacOS

#if DEBUG
  import Carbon.HIToolbox
#endif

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
  private var talkAudio: TalkAudio?
  private var audioDecodeChannel: FlutterMethodChannel?
  private var aiMediaChannel: FlutterMethodChannel?
  private var windowMaterialChannel: FlutterMethodChannel?
  private var windowPinChannel: FlutterMethodChannel?
  private var systemRegionChannel: FlutterMethodChannel?
  private var crashChannel: FlutterMethodChannel?
  private var appleImportChannel: FlutterMethodChannel?
  private var menuBar: MenuBar?
  private var contrastChannel: FlutterMethodChannel?
  private var reduceTransparencyChannel: FlutterMethodChannel?
  private var updaterChannel: FlutterMethodChannel?
  private var toolRunnerChannel: FlutterMethodChannel?
  private var oneCopyChannel: FlutterMethodChannel?
  private var permissionsChannel: FlutterMethodChannel?
  private var appleCalendar: AppleCalendar?
  private var screenCaptureChannel: FlutterMethodChannel?
  private var meetingAudioChannel: FlutterMethodChannel?
  private var systemShareChannel: FlutterMethodChannel?
  private var menuBarPanel: MenuBarPanel?
  private var meetingControlPanel: MeetingControlPanel?
  private var menuBarIcon: MenuBarIcon?
  private var reminderClock: ReminderClock?
  private var windowButtons: WindowButtons?
  /// Tells Dart when the person hides the app (⌘H, or Hide in the App menu):
  /// Flutter reports a window covered by others as hidden too, and only one
  /// the person put away should be treated as coming back.
  private var appHiddenChannel: FlutterMethodChannel?
  private var appHiddenObserver: NSObjectProtocol?
  private var hapticsChannel: FlutterMethodChannel?
  #if DEBUG
    private var testClicksChannel: FlutterMethodChannel?
    private var testKeysChannel: FlutterMethodChannel?
    private var startupMarksChannel: FlutterMethodChannel?
  #endif

  /// `kill` and Ctrl+C in a terminal would end the process on the spot, with
  /// the last keys typed still waiting to be written. Taken here, they quit
  /// the way the menu's Quit does: the app saves, then goes.
  private var quitSignals: [DispatchSourceSignal] = []

  /// The window's size and place from before full screen, which it gets
  /// back as full screen ends (KAP-1024).
  private let fullScreenFrame = FullScreenFrame()

  override func setFrame(_ frameRect: NSRect, display flag: Bool) {
    super.setFrame(fullScreenFrame.frame(for: frameRect, of: self), display: flag)
  }

  override func setFrame(
    _ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool
  ) {
    super.setFrame(
      fullScreenFrame.frame(for: frameRect, of: self), display: displayFlag,
      animate: animateFlag)
  }

  private weak var flutterViewController: KapyFlutterViewController?

  /// Starts the app with the window kept off screen, for a launch at login.
  func runOffScreen() {
    flutterViewController?.runOffScreen()
  }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown || event.type == .keyUp || event.type == .flagsChanged {
      keepKeysInFlutter()
    }
    super.sendEvent(event)
  }

  /// Gives the keyboard back to the Flutter view when nothing in this window
  /// holds it. With accessibility on (VoiceOver, or any app that sets
  /// AXEnhancedUserInterface), Flutter's text input sits inside a native
  /// field that leaves the window as soon as its Flutter field leaves the
  /// accessibility tree. When that comes before the input closes, as when
  /// Quick find closes or the list opens over the page, the text input
  /// leaves with it. Its own hand-back then has no window to ask, so the
  /// window keeps the keyboard and every key stops there, before Flutter.
  /// A field, or any other view in the window, that holds the keyboard
  /// keeps it.
  private func keepKeysInFlutter() {
    #if DEBUG
      guard TestKeys.keepsKeys else { return }
    #endif
    if let holder = firstResponder as? NSView, holder.window === self { return }
    guard
      let flutterView = flutterViewController?.view.subviews.first(where: {
        $0.className == "FlutterView"
      })
    else { return }
    makeFirstResponder(flutterView)
  }

  override func awakeFromNib() {
    let flutterViewController = KapyFlutterViewController()
    flutterViewController.backgroundColor = NSColor.clear

    // The desktop, blurred, behind everything Flutter paints. Flutter's
    // surfaces are opaque until the transparency setting thins them, and the
    // material thins with them: see WindowMaterial.
    let visualEffectView = WindowRootView()
    visualEffectView.blendingMode = .behindWindow
    WindowMaterial.apply(glass: false, amount: 0, to: visualEffectView)
    WindowMaterial.restoreAppearance(to: visualEffectView)

    let hostViewController = NSViewController()
    hostViewController.view = visualEffectView
    hostViewController.addChild(flutterViewController)
    flutterViewController.view.translatesAutoresizingMaskIntoConstraints = false
    visualEffectView.addSubview(flutterViewController.view)
    self.flutterViewController = flutterViewController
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
    oneCopyChannel = OneCopy.register(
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
    talkAudio = TalkAudio.register(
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
    crashChannel = CrashInbox.register(
      with: flutterViewController.engine.binaryMessenger
    )
    appleImportChannel = AppleImport.register(
      with: flutterViewController.engine.binaryMessenger
    )
    menuBar = MenuBar(messenger: flutterViewController.engine.binaryMessenger)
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
    meetingAudioChannel = MeetingAudio.register(
      with: flutterViewController.engine.binaryMessenger
    )
    systemShareChannel = SystemShare.register(
      with: flutterViewController.engine.binaryMessenger,
      view: flutterViewController.view
    )

    fullScreenFrame.watch(self)
    windowButtons = WindowButtons(
      window: self, messenger: flutterViewController.engine.binaryMessenger)
    #if DEBUG
      testClicksChannel = TestClicks.register(
        window: self, messenger: flutterViewController.engine.binaryMessenger)
      testKeysChannel = TestKeys.register(
        window: self, messenger: flutterViewController.engine.binaryMessenger)
      startupMarksChannel = StartupMarks.register(
        messenger: flutterViewController.engine.binaryMessenger)
    #endif
    visualEffectView.onLayout = { [weak self] in self?.windowButtons?.place() }

    menuBarPanel = MenuBarPanel(engine: flutterViewController.engine)
    meetingControlPanel = MeetingControlPanel(engine: flutterViewController.engine)
    menuBarIcon = MenuBarIcon(messenger: flutterViewController.engine.binaryMessenger)
    reminderClock = ReminderClock(messenger: flutterViewController.engine.binaryMessenger)
    let appHidden = FlutterMethodChannel(
      name: "kapynotes/app_hidden", binaryMessenger: flutterViewController.engine.binaryMessenger)
    appHiddenChannel = appHidden
    appHiddenObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didHideNotification, object: nil, queue: .main
    ) { _ in appHidden.invokeMethod("hidden", arguments: nil) }
    // A carried thing reaching a new place, felt on the trackpad as Apple's
    // own drags are (lib/core/haptics.dart).
    let haptics = FlutterMethodChannel(
      name: "kapynotes/haptics", binaryMessenger: flutterViewController.engine.binaryMessenger)
    hapticsChannel = haptics
    haptics.setMethodCallHandler { call, result in
      guard call.method == "align" else {
        result(FlutterMethodNotImplemented)
        return
      }
      NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
      result(nil)
    }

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
    serveAssistiveTools()
  }

  /// Runs the app's Dart code with the window off screen, as a launch at
  /// login keeps it: the engine otherwise starts only in `viewWillAppear`,
  /// so without this the app would sit with no menu bar icon, no shortcut
  /// and no reminders. When the window comes up later, `viewWillAppear`
  /// finds the engine running and leaves it be.
  func runOffScreen() {
    guard engine.run(withEntrypoint: nil) else { return }
    serveAssistiveTools()
  }

  private func serveAssistiveTools() {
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

/// Puts the close, minimise and zoom buttons at the start of the window's
/// row, which runs across the whole window (KAP-1008): the first 25 in from
/// the window's left, and all three centred on the row's middle line, 32
/// down, lower while the row grows with larger text, as Flutter says on the
/// `kapynotes/window_buttons` channel. AppKit lays the title bar out again on
/// a resize, a full-screen change or a style change, so they are placed again
/// after each.
///
/// While only the note shows, they go with the row over it and come back
/// with it, on the `kapynotes/window_buttons` channel. In full screen they
/// stay where AppKit keeps them, in the menu bar that slides down.
final class WindowButtons {
  private weak var window: NSWindow?
  private var observers: [NSObjectProtocol] = []
  private let channel: FlutterMethodChannel

  /// Whether Flutter wants them shown.
  private var shown = true

  /// From the window's left edge to the close button's.
  static let left: CGFloat = 25

  /// From the window's top edge to the buttons' middle line: the row's.
  private var middle: CGFloat = 32

  /// From one button's left to the next's, as AppKit first lays them out,
  /// before they are moved: it differs between macOS versions, and read
  /// later it could catch one moved and the next not yet.
  private var pitch: CGFloat?

  /// How long they take to fade, as the row does.
  static let fade: TimeInterval = 0.18

  init(window: NSWindow, messenger: FlutterBinaryMessenger) {
    self.window = window
    channel = FlutterMethodChannel(name: "kapynotes/window_buttons", binaryMessenger: messenger)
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
    observers.append(
      NotificationCenter.default.addObserver(
        forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main
      ) { [weak self] _ in self?.show(animated: false, always: true) })
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "setShown":
        guard let shown = call.arguments as? Bool else {
          result(FlutterMethodNotImplemented)
          return
        }
        self?.shown = shown
        self?.show(animated: true)
        self?.place()
        DispatchQueue.main.async { self?.place() }
        result(nil)
      case "setMiddle":
        guard let middle = call.arguments as? Double, middle > 0 else {
          result(FlutterMethodNotImplemented)
          return
        }
        self?.middle = CGFloat(middle)
        self?.place()
        result(nil)
      #if DEBUG
        // For integration_test/window_buttons_test.dart: where each button
        // is, from the content's top left, whether it shows, and the
        // window's own corner radius where AppKit says (-1 where it won't).
        case "debugFrames":
          result(self?.debugFrames())
        case "debugMoveKeptFrame":
          let args = call.arguments as? [Double] ?? []
          let size = args.count == 3 ? NSSize(width: args[1], height: args[2]) : nil
          result(
            FullScreenFrame.debugCurrent?.debugMoveKept(dx: CGFloat(args.first ?? 0), size: size)
              ?? false)
      #endif
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
    for observer in observers {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  #if DEBUG
    private func debugFrames() -> [String: Any] {
      guard let window, let content = window.contentView else { return [:] }
      let height = content.bounds.height
      // The visible part of the window's screen, from the top left of the
      // first screen, as window_manager gives bounds.
      var visible: [Double] = []
      if let area = window.screen?.visibleFrame, let first = NSScreen.screens.first {
        visible = [
          Double(area.minX), Double(first.frame.maxY - area.maxY),
          Double(area.width), Double(area.height),
        ]
      }
      let frames: [[Double]] = buttons.map { button in
        let frame = button.convert(button.bounds, to: content)
        let top = content.isFlipped ? frame.minY : height - frame.maxY
        return [
          Double(frame.minX), Double(top), Double(frame.width), Double(frame.height),
          button.isHidden || button.alphaValue < 0.5 ? 0 : 1,
          Double(button.alphaValue),
          Double(button.layer?.presentation()?.opacity ?? button.layer?.opacity ?? -1),
        ]
      }
      var corner = -1.0
      let key = NSSelectorFromString("_cornerRadius")
      if window.responds(to: key), let radius = window.value(forKey: "_cornerRadius") as? NSNumber {
        corner = radius.doubleValue
      }
      return [
        "buttons": frames,
        "corner": corner,
        "fullScreenLog": FullScreenFrame.debugLog,
        "visible": visible,
        "fullScreen": window.styleMask.contains(.fullScreen),
        "size": [Double(content.bounds.width), Double(height)],
        "toolbar": window.toolbar != nil,
      ]
    }
  #endif

  private var buttons: [NSButton] {
    guard let window else { return [] }
    let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
    return types.compactMap { window.standardWindowButton($0) }
  }

  /// Fades them in or out as [shown] says, or in whatever it says with
  /// [always], and takes hidden ones out of the way of clicks once they have
  /// faded.
  private func show(animated: Bool, always: Bool = false) {
    guard let window else { return }
    let visible = always || shown || window.styleMask.contains(.fullScreen)
    let buttons = self.buttons
    var unhidden = false
    if visible {
      for button in buttons where button.isHidden {
        button.alphaValue = 0
        button.isHidden = false
        unhidden = true
      }
    }
    // Shown again, AppKit lays them out at its own place: have it do that
    // now, while they are still clear, and move them before they fade in.
    if unhidden, shown {
      buttons.first?.superview?.superview?.layoutSubtreeIfNeeded()
      place()
    }
    NSAnimationContext.runAnimationGroup(
      { context in
        context.duration = animated ? WindowButtons.fade : 0
        for button in buttons { button.animator().alphaValue = visible ? 1 : 0 }
      },
      completionHandler: { [weak self] in
        guard let self else { return }
        // Shown again, AppKit has laid them out at its own place.
        if visible, self.shown { self.place() }
        guard !visible, !self.shown else { return }
        for button in buttons { button.isHidden = true }
      })
  }

  func place() {
    guard let window,
      !window.styleMask.contains(.fullScreen),
      let close = window.standardWindowButton(.closeButton),
      let minimise = window.standardWindowButton(.miniaturizeButton),
      let zoom = window.standardWindowButton(.zoomButton),
      let container = close.superview?.superview
    else { return }
    if pitch == nil {
      let first = minimise.frame.origin.x - close.frame.origin.x
      if first > close.frame.width { pitch = first }
    }
    guard let pitch = self.pitch else { return }
    let height = middle * 2
    var bar = container.frame
    if bar.size.height != height || bar.origin.y != window.frame.height - height {
      bar.size.height = height
      bar.origin.y = window.frame.height - height
      container.frame = bar
    }
    for (index, button) in [close, minimise, zoom].enumerated() {
      let origin = NSPoint(
        x: WindowButtons.left + CGFloat(index) * pitch,
        y: (height - button.frame.height) / 2
      )
      if button.frame.origin != origin { button.setFrameOrigin(origin) }
    }
    if !shown { show(animated: false) }
  }
}

/// Gives the window back its size and place from before full screen as full
/// screen ends (KAP-1024). Left to itself, AppKit brought it back at the frame
/// in MainMenu.xib, 600 × 630 and centred, whatever it had been since. The
/// frame it had as full screen began is kept, and whatever AppKit sets while
/// full screen ends, other than the screen's own, becomes that frame, so the
/// window lands there rather than jumping to it after.
final class FullScreenFrame {
  /// The frame as full screen began, until it has ended.
  private var normal: NSRect?
  private var leaving = false
  private var exits = 0
  private var observers: [NSObjectProtocol] = []

  /// Where the window goes back to as full screen ends: the frame from
  /// before, or, when the screen it was on has gone or shrunk meanwhile, its
  /// size on the screen the window is on.
  private func target(of window: NSWindow) -> NSRect? {
    normal.map { FullScreenFrame.placed($0, fallback: window.screen) }
  }

  /// [frame] where its title area is still on a connected screen, the rule
  /// lib/core/window_placement.dart has for a launch, and made to fit that
  /// screen; otherwise its size, made to fit, in the middle of [fallback].
  /// A screen unplugged, rearranged or made smaller during full screen
  /// would otherwise have the window come back where nobody sees it.
  static func placed(_ frame: NSRect, fallback: NSScreen?) -> NSRect {
    let chromeHeight = min(frame.height, 48)
    let chrome = NSRect(
      x: frame.minX, y: frame.maxY - chromeHeight, width: frame.width, height: chromeHeight)
    let home = NSScreen.screens.first { screen in
      let shown = chrome.intersection(screen.visibleFrame)
      return shown.width >= min(frame.width, 80) && shown.height >= min(chromeHeight, 24)
    }
    guard let screen = home ?? fallback ?? NSScreen.main else { return frame }
    // While full screen ends the visible part can still be the whole
    // screen; the net on didExit places it again in the screen's own.
    let area = screen.visibleFrame
    let size = NSSize(width: min(frame.width, area.width), height: min(frame.height, area.height))
    if home != nil && size == frame.size { return frame }
    var placed = NSRect(origin: frame.origin, size: size)
    if home == nil {
      placed.origin = NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
    } else {
      placed.origin.y = frame.maxY - size.height
      placed.origin.x = min(max(placed.minX, area.minX), area.maxX - size.width)
      placed.origin.y = min(max(placed.minY, area.minY), area.maxY - size.height)
    }
    return placed
  }

  #if DEBUG
    /// The window's, for the test's channel.
    static weak var debugCurrent: FullScreenFrame?

    /// Moves the frame kept from before full screen by [dx] and gives it
    /// [size], as a screen unplugged or made smaller would leave it.
    func debugMoveKept(dx: CGFloat, size: NSSize?) -> Bool {
      guard var kept = normal else { return false }
      kept.origin.x += dx
      if let size {
        kept.origin.y = kept.maxY - size.height
        kept.size = size
      }
      normal = kept
      note("kept moved to \(NSStringFromRect(kept))")
      return true
    }

    /// For integration_test/window_buttons_test.dart: each step of full
    /// screen and each frame set while it begins or ends, with who set it,
    /// the last 1000.
    static var debugLog: [String] = []
    private var inside = false

    private func note(_ what: String) {
      FullScreenFrame.debugLog.append(what)
      if FullScreenFrame.debugLog.count > 1000 {
        FullScreenFrame.debugLog.removeFirst(FullScreenFrame.debugLog.count - 1000)
      }
    }
  #endif

  deinit {
    for observer in observers {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  func watch(_ window: NSWindow) {
    #if DEBUG
      FullScreenFrame.debugCurrent = self
    #endif
    func on(_ name: Notification.Name, _ body: @escaping (FullScreenFrame, NSWindow) -> Void) {
      observers.append(
        NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) {
          [weak self, weak window] _ in
          guard let self, let window else { return }
          body(self, window)
        })
    }
    on(NSWindow.willEnterFullScreenNotification) { this, window in
      if !window.styleMask.contains(.fullScreen) { this.normal = window.frame }
      #if DEBUG
        this.inside = true
        this.note("will enter at \(NSStringFromRect(window.frame))")
      #endif
    }
    on(NSWindow.didEnterFullScreenNotification) { this, window in
      #if DEBUG
        this.inside = false
        this.note("did enter at \(NSStringFromRect(window.frame))")
      #endif
    }
    on(NSWindow.willExitFullScreenNotification) { this, window in
      this.leaving = true
      // An exit that fails says so only to the window's delegate: the
      // longest transition is long over by then.
      this.exits += 1
      let exit = this.exits
      DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak this] in
        if let this, this.exits == exit { this.leaving = false }
      }
      #if DEBUG
        this.inside = true
        this.note(
          "will exit at \(NSStringFromRect(window.frame)) for "
            + (this.target(of: window).map { NSStringFromRect($0) } ?? "nothing"))
      #endif
    }
    on(NSWindow.didExitFullScreenNotification) { this, window in
      this.leaving = false
      #if DEBUG
        this.inside = false
        this.note("did exit at \(NSStringFromRect(window.frame))")
      #endif
      // Placed again, now the screen's visible part is its own again.
      if let target = this.target(of: window), window.frame != target {
        window.setFrame(target, display: true)
      }
      this.normal = nil
    }
  }

  /// What to set for [proposed]: the frame from before full screen while it
  /// ends, short of the screen's own frame.
  func frame(for proposed: NSRect, of window: NSWindow) -> NSRect {
    var frame = proposed
    if leaving, let target = target(of: window), proposed != window.screen?.frame {
      frame = target
    }
    #if DEBUG
      if inside {
        let caller = Thread.callStackSymbols.dropFirst(2).prefix(4).map { line in
          line.split(separator: " ", omittingEmptySubsequences: true).dropFirst(3)
            .joined(separator: " ")
        }
        note(
          "set \(NSStringFromRect(proposed))"
            + (frame == proposed ? "" : " as \(NSStringFromRect(frame))")
            + " by \(caller.joined(separator: " < "))")
      }
    #endif
    return frame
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
  /// names the views AppKit finds at a point of the window, given from its
  /// top left as Flutter measures it, so a test shows whether the title bar
  /// takes clicks meant for the toolbar row.
  enum TestClicks {
    static func register(window: NSWindow, messenger: FlutterBinaryMessenger)
      -> FlutterMethodChannel
    {
      let channel = FlutterMethodChannel(
        name: "kapynotes/test_clicks", binaryMessenger: messenger)
      channel.setMethodCallHandler { [weak window] call, result in
        guard let window, call.method == "hitTest",
          let args = call.arguments as? [String: Any],
          let x = args["x"] as? Double, let y = args["y"] as? Double
        else {
          result(FlutterMethodNotImplemented)
          return
        }
        var chain: [String] = []
        var view = window.contentView?.superview?.hitTest(
          NSPoint(x: x, y: window.frame.height - y))
        while let shown = view {
          chain.append(String(describing: type(of: shown)))
          view = shown.superview
        }
        result(chain)
      }
      return channel
    }
  }

  /// For tool/ci/mac_login_launch.sh, in debug builds only: writes each stage
  /// of start-up that lib/core/startup_log.dart marks, one name a line, to
  /// kapynotes-startup.log in the app's temporary folder. A launch at login
  /// shows nothing, and this is how the probe sees how far it got.
  enum StartupMarks {
    static func register(messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
      let channel = FlutterMethodChannel(
        name: "kapynotes/startup_log", binaryMessenger: messenger)
      let file = FileManager.default.temporaryDirectory
        .appendingPathComponent("kapynotes-startup.log")
      let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
      channel.setMethodCallHandler { call, result in
        guard call.method == "mark", let stage = call.arguments as? String else {
          result(FlutterMethodNotImplemented)
          return
        }
        let line = Data((String(stage.filter { allowed.contains($0) }.prefix(40)) + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: file) {
          handle.seekToEndOfFile()
          handle.write(line)
          handle.closeFile()
        } else {
          try? line.write(to: file)
        }
        result(nil)
      }
      return channel
    }
  }

  /// For integration_test/keys_after_find_test.dart and hide_app_test.dart,
  /// in debug builds only: turns accessibility on as VoiceOver does, presses
  /// keys through AppKit from NSApp down as the keyboard does, names what
  /// holds the window's keyboard, switches the input source, puts up an
  /// AppKit alert, switches to another app and back, says whether the app is
  /// hidden and brings it back, and can turn
  /// MainFlutterWindow.keepKeysInFlutter off to show what it is for.
  enum TestKeys {
    static var keepsKeys = true

    static func register(window: NSWindow, messenger: FlutterBinaryMessenger)
      -> FlutterMethodChannel
    {
      let channel = FlutterMethodChannel(
        name: "kapynotes/test_keys", binaryMessenger: messenger)
      channel.setMethodCallHandler { [weak window] call, result in
        guard let window else {
          result(FlutterMethodNotImplemented)
          return
        }
        let args = call.arguments as? [String: Any] ?? [:]
        let on = args["on"] as? Bool ?? true
        switch call.method {
        case "accessibility":
          NotificationCenter.default.post(
            name: NSNotification.Name(
              "NSApplicationDidChangeAccessibilityEnhancedUserInterfaceNotification"),
            object: NSApp, userInfo: ["AXEnhancedUserInterface": on])
          result(nil)
        case "keepsKeys":
          TestKeys.keepsKeys = on
          result(nil)
        case "keyboardHolder":
          result(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nothing")
        case "active":
          result(
            "active \(NSApp.isActive), key window \(NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "none")"
          )
        case "press":
          guard let characters = args["characters"] as? String,
            let keyCode = args["keyCode"] as? Int
          else {
            result(FlutterMethodNotImplemented)
            return
          }
          let command = args["command"] as? Bool ?? false
          let control = args["control"] as? Bool ?? false
          DispatchQueue.main.async {
            TestKeys.press(
              characters, keyCode: UInt16(keyCode), command: command, control: control,
              in: window)
            result(nil)
          }
        case "hidden":
          result(NSApp.isHidden)
        case "unhide":
          NSApp.unhide(nil)
          NSApp.activate(ignoringOtherApps: true)
          window.makeKeyAndOrderFront(nil)
          result(nil)
        case "inputSource":
          if let id = args["id"] as? String {
            result(TestKeys.select(inputSource: id))
          } else {
            result(TestKeys.currentInputSource())
          }
        case "alert":
          let alert = NSAlert()
          alert.messageText = "Keys after find"
          alert.addButton(withTitle: "OK")
          alert.addButton(withTitle: "Cancel")
          alert.beginSheetModal(for: window) { response in
            switch response {
            case .alertFirstButtonReturn: result("ok")
            case .alertSecondButtonReturn: result("cancel")
            default: result("other")
            }
          }
        case "menu":
          // Chooses a menu bar item by its title, as a click on it does.
          guard let title = args["title"] as? String,
            let found = TestKeys.menuItem(titled: title, in: NSApp.mainMenu)
          else {
            result(nil)
            return
          }
          let (menu, index) = found
          let item = menu.item(at: index)!
          let enabled = (item.target as? NSMenuItemValidation)?.validateMenuItem(item) ?? true
          if enabled { menu.performActionForItem(at: index) }
          result(["enabled": enabled, "ticked": item.state == .on])
        case "menuTick":
          guard let title = args["title"] as? String,
            let found = TestKeys.menuItem(titled: title, in: NSApp.mainMenu)
          else {
            result(nil)
            return
          }
          result(found.0.item(at: found.1)!.state == .on)
        case "activate":
          if on {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
          } else {
            NSApp.deactivate()
          }
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
      return channel
    }

    /// Sends [characters] to the app as one press of the key, with Command
    /// held round it when [command]: through NSApp.sendEvent, so menus, key
    /// equivalents and the window's first responder each get their turn.
    /// While the app isn't the active one, as a CI runner may keep it, NSApp
    /// has no key window to send a key to, so this takes the same turns
    /// itself: the window's key equivalents, the menus, then the window.
    static func press(
      _ characters: String, keyCode: UInt16, command: Bool, control: Bool = false,
      in window: NSWindow
    ) {
      func send(
        _ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags, _ text: String, _ code: UInt16
      ) {
        let target = NSApp.keyWindow ?? window.attachedSheet ?? window
        guard
          let event = NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: target.windowNumber, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: false,
            keyCode: code)
        else { return }
        if NSApp.keyWindow != nil {
          NSApp.sendEvent(event)
          return
        }
        if type == .keyDown, flags.contains(.command),
          target.performKeyEquivalent(with: event)
            || NSApp.mainMenu?.performKeyEquivalent(with: event) == true
        {
          return
        }
        target.sendEvent(event)
      }
      // The left Command and Control keys, with the device bits real ones
      // carry (NX_DEVICELCMDKEYMASK, NX_DEVICELCTLKEYMASK), by which Flutter
      // tells which one it is.
      let commandKey: UInt16 = 55
      let controlKey: UInt16 = 59
      let leftCommand = NSEvent.ModifierFlags(
        rawValue: NSEvent.ModifierFlags.command.rawValue | 0x8)
      let leftControl = NSEvent.ModifierFlags(
        rawValue: NSEvent.ModifierFlags.control.rawValue | 0x1)
      let held: NSEvent.ModifierFlags = control ? leftControl : []
      let flags = held.union(command ? leftCommand : [])
      if control { send(.flagsChanged, held, "", controlKey) }
      if command { send(.flagsChanged, flags, "", commandKey) }
      send(.keyDown, flags, characters, keyCode)
      send(.keyUp, flags, characters, keyCode)
      if command { send(.flagsChanged, held, "", commandKey) }
      if control { send(.flagsChanged, [], "", controlKey) }
    }

    static func menuItem(titled title: String, in menu: NSMenu?) -> (NSMenu, Int)? {
      guard let menu else { return nil }
      for (index, item) in menu.items.enumerated() {
        if item.title == title { return (menu, index) }
        if let found = menuItem(titled: title, in: item.submenu) { return found }
      }
      return nil
    }

    static func currentInputSource() -> String {
      let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
      guard let id = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
        return ""
      }
      return Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String
    }

    /// Selects the input source [id], enabling it first, and says whether it
    /// is the one in use now: false where this Mac has no such source.
    static func select(inputSource id: String) -> Bool {
      let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
      guard
        let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue()
          as? [TISInputSource],
        let source = sources.first
      else { return false }
      TISEnableInputSource(source)
      TISSelectInputSource(source)
      return currentInputSource() == id
    }
  }
#endif
