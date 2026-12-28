// The Mac opening Kapy Notes as it logs in (KAP-1049), which flutter drive
// can't do: tool/ci/mac_login_launch.sh builds the app and runs this.
//
//   swift integration_test/login_launch_probe.swift <path to Kapy Notes.app>
//
// It launches the app from empty data, so Keep running is on as a new install
// has it. First as Finder does, which must bring the window up: that shows
// this can see it, and it is the first run that opening at login needs before
// it can be switched on. Then as macOS does at login, its open event saying so
// (keyAELaunchedAsLogInItem). For twice as long as the first launch took to
// show its window, 20 seconds at least, the window must never be on screen,
// not even for a frame, and the app must start all the same: lib/main.dart
// marks its stages (lib/core/startup_log.dart) and must reach desktop-ready
// with its menu bar icon up. Opened again as the Dock does, its window must
// come up with the app in it. Last, with Keep running off, a launch at login
// must show the window, since there is no icon to bring it back.
//
// The app's menu bar items and the window's contents are read through
// accessibility where this process may use it, and it says so where not. It
// prints what it saw as LOGIN_LAUNCH lines, saves pictures of the window to
// build/screenshots, and exits 1 when anything fails.
import AppKit
import ApplicationServices

let appURL = URL(fileURLWithPath: CommandLine.arguments[1])
let appName = appURL.deletingPathExtension().lastPathComponent
let bundleID = Bundle(url: appURL)!.bundleIdentifier!
let statusLayer = Int(CGWindowLevelForKey(.statusWindow))
let container = "\(NSHomeDirectory())/Library/Containers/\(bundleID)/Data"
let dataFolder = "\(container)/Library/Application Support/\(bundleID)"
let marksFile = "\(container)/tmp/kapynotes-startup.log"

func say(_ line: String) {
  print("LOGIN_LAUNCH \(line)")
  fflush(stdout)
}

var failed = false

func fail(_ line: String) {
  say("FAIL \(line)")
  failed = true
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
  /// Menu bar items that came up during the launch, by window id, with the
  /// app each one's window says it belongs to.
  var newItems: [Int: String] = [:]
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

/// Every menu bar item, on screen or not, by window id, with its owner's
/// name. Some versions of macOS give every item's window to the system's
/// own menu bar process rather than to the app that put it there.
func menuBarItems() -> [Int: String] {
  let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
  var items: [Int: String] = [:]
  for window in all where number(window, kCGWindowLayer) == statusLayer {
    if let id = number(window, kCGWindowNumber) {
      items[id] = window[kCGWindowOwnerName as String] as? String ?? "?"
    }
  }
  return items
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
  try? FileManager.default.removeItem(atPath: dataFolder)
}

/// The stages the app has marked since [clearMarks].
func marks() -> [String] {
  let text = (try? String(contentsOfFile: marksFile, encoding: .utf8)) ?? ""
  return text.split(separator: "\n").map(String.init)
}

func clearMarks() {
  try? FileManager.default.removeItem(atPath: marksFile)
}

/// Sets one of the app's preferences in its store while it isn't running.
func setPreference(_ key: String, _ value: Any) -> Bool {
  let path = "\(dataFolder)/kapy-notes.json"
  var store: [String: Any] = [:]
  if let data = FileManager.default.contents(atPath: path) {
    guard let read = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      return false
    }
    store = read
  }
  store[key] = value
  guard let out = try? JSONSerialization.data(withJSONObject: store) else { return false }
  try? FileManager.default.createDirectory(atPath: dataFolder, withIntermediateDirectories: true)
  return FileManager.default.createFile(atPath: path, contents: out)
}

let mayUseAccessibility = AXIsProcessTrusted()

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
  var value: AnyObject?
  return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

/// How many menu bar items accessibility lists as the app's own.
func ownMenuBarItems(_ pid: pid_t) -> Int {
  guard let bar = attribute(AXUIElementCreateApplication(pid), "AXExtrasMenuBar") else { return 0 }
  return (attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement])?.count ?? 0
}

/// What the app's windows hold, as accessibility sees them: how many
/// elements of each role. Roles only, never a label or a value, which could
/// be a note's words.
func windowRoles(_ pid: pid_t) -> [String: Int] {
  var queue = attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement] ?? []
  var roles: [String: Int] = [:]
  var visited = 0
  while !queue.isEmpty && visited < 5000 {
    let element = queue.removeFirst()
    visited += 1
    if let role = attribute(element, kAXRoleAttribute) as? String { roles[role, default: 0] += 1 }
    queue += attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
  }
  return roles
}

/// Saves a picture of the window, for a person to look at.
func picture(_ name: String) {
  guard let window = onScreen().first(where: isMainWindow),
    let id = number(window, kCGWindowNumber)
  else { return }
  try? FileManager.default.createDirectory(
    atPath: "build/screenshots", withIntermediateDirectories: true)
  let capture = Process()
  capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
  capture.arguments = ["-x", "-o", "-l\(id)", "build/screenshots/\(name).png"]
  try? capture.run()
  capture.waitUntilExit()
  say("picture: build/screenshots/\(name).png")
}

/// Launches the app, or opens it again when it's running, and watches its
/// windows every few milliseconds for [seconds], or until its window is up
/// when [untilWindow].
func watch(atLogin: Bool, seconds: Double, untilWindow: Bool) -> (Launch, Seen) {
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
  let itemsBefore = menuBarItems()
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
  var itemsRead = start
  while Date().timeIntervalSince(start) < seconds {
    let ms = Int(Date().timeIntervalSince(start) * 1000)
    seen.windowAtEnd = onScreen().contains(where: isMainWindow)
    if seen.windowAtEnd {
      seen.firstWindow = seen.firstWindow ?? ms
      seen.lastWindow = ms
    }
    if Date().timeIntervalSince(itemsRead) >= 0.25 {
      itemsRead = Date()
      for (id, owner) in menuBarItems() where itemsBefore[id] == nil { seen.newItems[id] = owner }
    }
    if untilWindow && launch.done && seen.firstWindow != nil { break }
    if launch.done && launch.app == nil { break }
    spin(0.004)
  }
  return (launch, seen)
}

say(
  mayUseAccessibility
    ? "this process may use accessibility"
    : "this process may not use accessibility, so the app's menu bar items and window contents go unread")

quitAll()
emptyData()
clearMarks()
let (ordinary, ordinarySeen) = watch(atLogin: false, seconds: 90, untilWindow: true)
if let error = ordinary.error {
  say("FAIL the ordinary launch didn't start: \(error)")
  exit(1)
}
if let first = ordinarySeen.firstWindow {
  say("ordinary launch: the window came on screen at \(first) ms")
} else {
  fail("ordinary launch: no window in 90 s, so the login launch below proves nothing")
}
// The first run gets to finish starting, as a person's would, before it quits.
spin(10)
say("ordinary launch: the app marked \(marks().joined(separator: ", "))")
quitAll()

let loginSeconds = max(20, 2 * Double(ordinarySeen.firstWindow ?? 0) / 1000)
clearMarks()
let (login, loginSeen) = watch(atLogin: true, seconds: loginSeconds, untilWindow: false)
if let error = login.error {
  say("FAIL the login launch didn't start: \(error)")
  exit(1)
}
if let first = loginSeen.firstWindow, let last = loginSeen.lastWindow {
  let still = loginSeen.windowAtEnd ? ", and it's still there: the launch wasn't taken as one at login" : ""
  fail("login launch: the window was on screen from \(first) to \(last) ms\(still)")
} else {
  say("login launch: the window never came on screen in \(Int(loginSeconds)) s")
}
let loginMarks = marks()
say("login launch: the app marked \(loginMarks.isEmpty ? "nothing" : loginMarks.joined(separator: ", "))")
let pid = login.app?.processIdentifier
if pid == nil || login.app?.isTerminated == true {
  fail("login launch: the app isn't running")
} else if !loginMarks.contains("desktop-ready") {
  fail("login launch: the app never finished starting, so it has no menu bar icon, shortcut or reminders")
} else if !loginMarks.contains("tray-icon") {
  fail("login launch: the app runs with no menu bar icon, so nothing brings the window back")
} else if mayUseAccessibility, let pid, ownMenuBarItems(pid) == 0 {
  fail("login launch: the app says its menu bar icon is up, but accessibility lists none of its own")
} else {
  say("login launch: running, with its menu bar icon")
}

if let pid, login.app?.isTerminated == false {
  let (back, backSeen) = watch(atLogin: false, seconds: 15, untilWindow: true)
  if back.app?.processIdentifier != pid {
    fail("opened again as the Dock does: that started another copy")
  }
  if let first = backSeen.firstWindow {
    say("opened again as the Dock does: the window came on screen at \(first) ms")
    spin(3)
    picture("login-launch-opened-again")
    if mayUseAccessibility {
      let roles = windowRoles(pid)
      let listed = roles.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }
      say("opened again: the window holds \(listed.joined(separator: ", "))")
      let drawn = ["AXStaticText", "AXButton", "AXTextArea", "AXTextField"]
        .reduce(0) { $0 + (roles[$1] ?? 0) }
      if drawn < 3 { fail("opened again: the window came up with nothing of the app in it") }
    }
  } else {
    fail("opened again as the Dock does: no window in 15 s")
  }
}
quitAll()
// An item is the app's when its window says so, or when quitting the app
// took it away. For the record only: some macOS versions list none of them.
let itemsAfterQuit = menuBarItems()
let described = loginSeen.newItems.sorted { $0.key < $1.key }.map { id, owner in
  "\(id) of \(owner)\(itemsAfterQuit[id] == nil ? ", gone at quit" : "")"
}
let listedItems = described.isEmpty ? "none" : described.joined(separator: "; ")
say("login launch: menu bar item windows that came up: \(listedItems)")

if setPreference("keepRunningInBackground.v1", false) {
  clearMarks()
  let (off, offSeen) = watch(atLogin: true, seconds: loginSeconds, untilWindow: true)
  if let first = offSeen.firstWindow, off.error == nil {
    say("login launch with Keep running off: the window came on screen at \(first) ms")
    picture("login-launch-keep-running-off")
  } else {
    fail(
      "login launch with Keep running off: no window in \(Int(loginSeconds)) s, and no icon to bring one back")
  }
  say("login launch with Keep running off: the app marked \(marks().joined(separator: ", "))")
  quitAll()
} else {
  fail("couldn't turn Keep running off in the app's data")
}
clearMarks()
emptyData()
exit(failed ? 1 : 0)
