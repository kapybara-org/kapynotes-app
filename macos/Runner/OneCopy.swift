import AppKit
import FlutterMacOS

/// Backs the `kapynotes/one_copy` channel (lib/core/one_copy.dart): brings
/// forward the other copy of Kapy Notes that has the notes open, when this
/// one finds their lock taken.
///
/// The other copy is found by our bundle id, which the Mac App Store's copy
/// and the one from our site share. It is asked twice to come forward as a
/// click on its Dock icon would bring it: by a distributed notification
/// addressed to its process, which every copy from 1.39.2 answers wherever it
/// runs from, and by LaunchServices opening it again where it is, which
/// earlier copies answer too. This copy then waits to see it in front with a
/// window on screen before it says so: the caller quits on that answer, and
/// a request still on its way when the process ends never arrives.
///
/// Before that, a copy that finds the lock taken asks the one holding it
/// whether it is staying (askStaying), and every copy from 1.39.2 answers
/// from its main thread while it holds the notes' lock and no quit has
/// begun (`holding`, `quitting`): an answer
/// ends the second copy's wait for the lock at once, and silence, from a
/// copy that is quitting or frozen, leaves the wait as it was.
enum OneCopy {
  static let channelName = "kapynotes/one_copy"

  /// The distributed notification a second copy posts, its object the
  /// process id of the copy it asks to come forward. A sandboxed app may post
  /// one only without a userInfo, so the address goes in the object.
  static let showName = Notification.Name("com.kapybara.kapynotes.one-copy.show")

  /// How long a second copy waits to see the other in front before it shows
  /// its own "already open" page instead.
  static let patience: TimeInterval = 4

  /// "Are you staying?", its object the process id of the copy asked; and
  /// the answer, its object the process id of the copy answering.
  static let askName = Notification.Name("com.kapybara.kapynotes.one-copy.staying-ask")
  static let stayingName = Notification.Name("com.kapybara.kapynotes.one-copy.staying")

  /// How long one ask waits for its answer. One that comes later still
  /// counts, at the next ask.
  static let askPatience: TimeInterval = 0.25

  /// Set where a quit begins: Dart's exit request and the menu bar icon's
  /// Quit (lib/core/one_copy.dart), and the app's last moment.
  private static var quitting = false

  /// Set while this copy holds the notes' lock: only that copy is staying.
  private static var holding = false

  private static var showObserver: NSObjectProtocol?
  private static var askObserver: NSObjectProtocol?
  private static var terminateObserver: NSObjectProtocol?
  private static var stayingObservers: [pid_t: NSObjectProtocol] = [:]
  private static var answered: Set<pid_t> = []

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    listenForShow()
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "showOther":
        showOther { result($0) }
      case "askStaying":
        askStaying { result($0) }
      case "quitting":
        quitting = (call.arguments as? Bool) ?? true
        result(nil)
      case "holding":
        holding = (call.arguments as? Bool) ?? false
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    return channel
  }

  /// Every other copy of Kapy Notes that is running.
  static func otherCopies() -> [NSRunningApplication] {
    let me = ProcessInfo.processInfo.processIdentifier
    guard let id = Bundle.main.bundleIdentifier else { return [] }
    return NSRunningApplication.runningApplications(withBundleIdentifier: id)
      .filter { $0.processIdentifier != me && !$0.isTerminated }
  }

  /// Another copy of Kapy Notes: the one that said it is staying, which
  /// holds the notes' lock, else the first there is.
  static func otherCopy() -> NSRunningApplication? {
    let others = otherCopies()
    return others.first(where: { answered.contains($0.processIdentifier) }) ?? others.first
  }

  /// Comes forward when a second copy asks: active, and the window on
  /// screen, as the Dock icon's click (AppDelegate's reopen) brings it.
  private static func listenForShow() {
    guard showObserver == nil else { return }
    let me = String(ProcessInfo.processInfo.processIdentifier)
    askObserver = DistributedNotificationCenter.default().addObserver(
      forName: askName, object: me, queue: .main
    ) { _ in
      guard holding, !quitting else { return }
      DistributedNotificationCenter.default().postNotificationName(
        stayingName, object: me, userInfo: nil, deliverImmediately: true)
    }
    terminateObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.willTerminateNotification, object: nil, queue: .main
    ) { _ in quitting = true }
    showObserver = DistributedNotificationCenter.default().addObserver(
      forName: showName,
      object: String(ProcessInfo.processInfo.processIdentifier),
      queue: .main
    ) { _ in
      NSLog("KapyNotes: another copy asked this one to come forward")
      NSApp.unhide(nil)
      if #available(macOS 14.0, *) {
        NSApp.activate()
      } else {
        NSApp.activate(ignoringOtherApps: true)
      }
      let window = NSApp.windows.first(where: { $0 is MainFlutterWindow })
      let handled =
        NSApp.delegate?.applicationShouldHandleReopen?(
          NSApp, hasVisibleWindows: window?.isVisible ?? false) ?? true
      // What AppKit does after a reopen the delegate lets through: a
      // minimised window comes back from the Dock.
      if handled, let window = window, window.isMiniaturized {
        window.deminiaturize(nil)
      }
    }
  }

  /// Answers true when the other copy says it is staying, within
  /// [askPatience] or since it was last asked; false when there is none or
  /// it hasn't said so yet.
  private static func askStaying(_ done: @escaping (Bool) -> Void) {
    let others = otherCopies()
    guard !others.isEmpty else { return done(false) }
    let pids = Set(others.map { $0.processIdentifier })
    for pid in pids where stayingObservers[pid] == nil {
      stayingObservers[pid] = DistributedNotificationCenter.default().addObserver(
        forName: stayingName, object: String(pid), queue: .main
      ) { _ in answered.insert(pid) }
    }
    if !answered.isDisjoint(with: pids) { return done(true) }
    for pid in pids {
      DistributedNotificationCenter.default().postNotificationName(
        askName, object: String(pid), userInfo: nil, deliverImmediately: true)
    }
    let asked = Date()
    func look() {
      if !answered.isDisjoint(with: pids) {
        NSLog("KapyNotes: the other copy says it is staying, after %.0f ms",
          Date().timeIntervalSince(asked) * 1000)
        return done(true)
      }
      if Date().timeIntervalSince(asked) >= askPatience {
        return done(false)
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: look)
    }
    look()
  }

  /// Answers true once the other copy is active with a window on screen,
  /// false when there is none or it hasn't come forward in [patience].
  private static func showOther(_ done: @escaping (Bool) -> Void) {
    guard let other = otherCopy() else { return done(false) }
    let pid = other.processIdentifier
    if #available(macOS 14.0, *) {
      NSApp.yieldActivation(to: other)
    }
    DistributedNotificationCenter.default().postNotificationName(
      showName, object: String(pid), userInfo: nil, deliverImmediately: true)
    if let url = other.bundleURL {
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.activates = true
      NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
        if let error = error {
          NSLog("KapyNotes: LaunchServices could not open the other copy: %@", "\(error)")
        }
      }
    }
    let started = Date()
    func look() {
      if other.isTerminated { return done(false) }
      if other.isActive && hasWindowOnScreen(pid) {
        NSLog("KapyNotes: the other copy is in front after %.0f ms",
          Date().timeIntervalSince(started) * 1000)
        return done(true)
      }
      if Date().timeIntervalSince(started) >= patience {
        NSLog("KapyNotes: the other copy did not come forward (active %@)",
          other.isActive ? "yes" : "no")
        return done(false)
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: look)
    }
    look()
  }

  /// The levels the notes window sits at: the ordinary one, and the
  /// floating one Keep on top gives it (WindowPin).
  private static let windowLayers: Set<Int> = [
    Int(CGWindowLevelForKey(.normalWindow)), Int(CGWindowLevelForKey(.floatingWindow)),
  ]

  /// A window of [pid]'s at the notes window's level, on screen and of a size
  /// a person can see: the window list carries owners and bounds without the
  /// screen recording permission.
  private static func hasWindowOnScreen(_ pid: pid_t) -> Bool {
    guard
      let windows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]]
    else { return false }
    return windows.contains { window in
      guard (window[kCGWindowOwnerPID as String] as? Int).map({ pid_t($0) }) == pid,
        let layer = window[kCGWindowLayer as String] as? Int,
        windowLayers.contains(layer),
        let bounds = window[kCGWindowBounds as String] as? [String: Any],
        let width = bounds["Width"] as? Double, let height = bounds["Height"] as? Double
      else { return false }
      return width >= 200 && height >= 200
    }
  }
}
