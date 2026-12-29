import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  /// Only now is the event that launched the app the current one, so the
  /// nib leaves the window off screen and it comes up here. A launch at login
  /// leaves it there and starts the app without it: the app starts in the
  /// menu bar, and lib/main.dart shows the window when Keep running is off
  /// (KAP-1049). Shown from the nib, it was on screen for a frame before this
  /// could put it away. FlutterAppDelegate has no version of this to call.
  /// While another copy is running, the window waits off screen too: this
  /// copy may only bring that one forward and quit, or show its "already
  /// open" page, and if it opens the notes after all, as after an update's
  /// restart, lib/main.dart shows the window as it does for any start that
  /// isn't at login.
  override func applicationDidFinishLaunching(_ notification: Notification) {
    let window = NSApp.windows.first(where: { $0 is MainFlutterWindow }) as? MainFlutterWindow
    let atLogin = LoginItem.readLaunchEvent()
    if atLogin || OneCopy.otherCopy() != nil {
      window?.runOffScreen()
    } else {
      window?.makeKeyAndOrderFront(nil)
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // Keep the lightweight app alive so its global shortcut can reopen the
    // window after the user clicks the red close button. Quit still exits.
    return false
  }

  override func applicationShouldHandleReopen(
    _ sender: NSApplication,
    hasVisibleWindows flag: Bool
  ) -> Bool {
    if !flag {
      // The spelling, substitutions and languages panels live in
      // `sender.windows` for the whole session, hidden, once anything reads
      // `NSSpellChecker.spellingPanel`. Ordering every window front would
      // bring them up beside the notes window.
      sender.windows
        .first { $0 is MainFlutterWindow }?
        .makeKeyAndOrderFront(self)
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// The App menu's About item, which the nib now points here rather than
  /// straight at `NSApplication.orderFrontStandardAboutPanel(_:)`.
  ///
  /// The standard panel opens at the ordinary window level, so with "Keep on
  /// top" switched on it would open behind the window it was asked for from,
  /// and choosing About would look like it did nothing. The pin goes first,
  /// and the panel follows once it has: see WindowPin.
  ///
  /// It lands here because the responder chain hands menu actions to
  /// `NSApplication` before the delegate, and `NSApplication` implements
  /// `orderFrontStandardAboutPanel:` itself — an override of that would never
  /// be reached. A selector only this object answers to is.
  @objc func showAboutPanel(_ sender: Any?) {
    WindowPin.release { NSApp.orderFrontStandardAboutPanel(sender) }
  }
}
