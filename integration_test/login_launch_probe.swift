// The Mac opening Kapy Notes as it logs in (KAP-1049), which flutter drive
// can't do: tool/ci/mac_login_launch.sh builds the app and runs this.
//
//   swift integration_test/login_launch_probe.swift <path to Kapy Notes.app>
//
// It launches the app twice, each time from empty data, so Keep running is
// on as a new install has it. First as Finder does, which must bring the
// window up: that shows this can see it. Then as macOS does at login, its
// open event saying so (keyAELaunchedAsLogInItem): the window must never be
// on screen, not even for a frame, and after twice as long as the first
// launch took to show its window, 20 seconds at least, the app must still be
// running with its menu bar icon. It prints what it saw as LOGIN_LAUNCH lines
// and exits 1 when either launch fails.
import AppKit

let appURL = URL(fileURLWithPath: CommandLine.arguments[1])
let appName = appURL.deletingPathExtension().lastPathComponent
let bundleID = Bundle(url: appURL)!.bundleIdentifier!
let statusLayer = Int(CGWindowLevelForKey(.statusWindow))

func say(_ line: String) {
  print("LOGIN_LAUNCH \(line)")
  fflush(stdout)
}

func spin(_ seconds: Double) {
  RunLoop.current.run(until: Date().addingTimeInterval(seconds))
}

final class Launch: @unchecked Sendable {
  var app: NSRunningApplication?
  var error: String?
  var done = false
}

struct Seen {
  var firstWindow: Int?
  var lastWindow: Int?
  var windowAtEnd = false
  var icon = false
}

func number(_ window: [String: Any], _ key: CFString) -> Int? {
  (window[key as String] as? NSNumber)?.intValue
}

/// The app's windows on screen now, by its name: a window can come up before
/// the launch has told us the app's pid.
func onScreen() -> [[String: Any]] {
  let all =
    CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  return all.filter { ($0[kCGWindowOwnerName as String] as? String) == appName }
}

func isMainWindow(_ window: [String: Any]) -> Bool {
  let bounds = window[kCGWindowBounds as String] as? [String: Any]
  let width = (bounds?["Width"] as? NSNumber)?.intValue ?? 0
  return number(window, kCGWindowLayer) == 0 && width >= 200
}

func quitAll() {
  for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
    app.terminate()
    let end = Date().addingTimeInterval(20)
    while !app.isTerminated && Date() < end { spin(0.1) }
    if !app.isTerminated {
      app.forceTerminate()
      spin(1)
    }
  }
}

func emptyData() {
  let data = "\(NSHomeDirectory())/Library/Containers/\(bundleID)/Data/Library/Application Support/\(bundleID)"
  try? FileManager.default.removeItem(atPath: data)
}

/// Launches the app and watches its windows every few milliseconds for
/// [seconds]; an ordinary launch stops watching once its window is up.
func watch(atLogin: Bool, seconds: Double) -> (Launch, Seen) {
  let configuration = NSWorkspace.OpenConfiguration()
  configuration.activates = !atLogin
  configuration.addsToRecentItems = false
  if atLogin {
    let event = NSAppleEventDescriptor(
      eventClass: AEEventClass(kCoreEventClass),
      eventID: AEEventID(kAEOpenApplication),
      targetDescriptor: nil,
      returnID: AEReturnID(kAutoGenerateReturnID),
      transactionID: AETransactionID(kAnyTransactionID))
    event.setParam(
      NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
      forKeyword: AEKeyword(keyAEPropData))
    configuration.appleEvent = event
  }
  let launch = Launch()
  let start = Date()
  NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { app, error in
    DispatchQueue.main.async {
      launch.app = app
      launch.error = error?.localizedDescription
      launch.done = true
    }
  }
  var seen = Seen()
  while Date().timeIntervalSince(start) < seconds {
    let ms = Int(Date().timeIntervalSince(start) * 1000)
    let ours = onScreen()
    seen.windowAtEnd = ours.contains(where: isMainWindow)
    if seen.windowAtEnd {
      seen.firstWindow = seen.firstWindow ?? ms
      seen.lastWindow = ms
    }
    if ours.contains(where: { number($0, kCGWindowLayer) == statusLayer }) { seen.icon = true }
    if !atLogin && launch.done && seen.firstWindow != nil { break }
    if launch.done && launch.app == nil { break }
    spin(0.004)
  }
  return (launch, seen)
}

var failed = false

quitAll()
emptyData()
let (ordinary, ordinarySeen) = watch(atLogin: false, seconds: 90)
if let error = ordinary.error {
  say("FAIL the ordinary launch didn't start: \(error)")
  exit(1)
}
if let first = ordinarySeen.firstWindow {
  say("ordinary launch: the window came on screen at \(first) ms")
} else {
  say("FAIL ordinary launch: no window in 90 s, so the login launch below proves nothing")
  failed = true
}
quitAll()

emptyData()
let loginSeconds = max(20, 2 * Double(ordinarySeen.firstWindow ?? 0) / 1000)
let (login, loginSeen) = watch(atLogin: true, seconds: loginSeconds)
if let error = login.error {
  say("FAIL the login launch didn't start: \(error)")
  exit(1)
}
if let first = loginSeen.firstWindow, let last = loginSeen.lastWindow {
  let still = loginSeen.windowAtEnd ? ", and it's still there: the launch wasn't taken as one at login" : ""
  say("FAIL login launch: the window was on screen from \(first) to \(last) ms\(still)")
  failed = true
} else {
  say("login launch: the window never came on screen in \(Int(loginSeconds)) s")
}
if login.app?.isTerminated ?? true {
  say("FAIL login launch: the app isn't running")
  failed = true
} else if !loginSeen.icon {
  say("FAIL login launch: the app runs with no menu bar icon, so nothing brings the window back")
  failed = true
} else {
  say("login launch: running, with its menu bar icon")
}
quitAll()
emptyData()
exit(failed ? 1 : 0)
