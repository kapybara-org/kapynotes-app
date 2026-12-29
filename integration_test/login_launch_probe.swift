// The Mac opening Kapy Notes as it logs in (KAP-1049), which flutter drive
// can't do: tool/ci/mac_login_launch.sh builds the app and runs this.
//
//   swift integration_test/login_launch_probe.swift <path to Kapy Notes.app> [<CallHelper.app>]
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

/// Presses the main window's close button, as a person would; the app keeps
/// running in the menu bar while Keep running is on.
func closeMainWindow(_ pid: pid_t) -> Bool {
  guard mayUseAccessibility else { return false }
  let app = AXUIElementCreateApplication(pid)
  for window in attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
    if let close = attribute(window, kAXCloseButtonAttribute) {
      return AXUIElementPerformAction(close as! AXUIElement, kAXPressAction as CFString) == .success
    }
  }
  return false
}

/// Presses Allow on macOS's question whether [name] may use the
/// microphone, in whichever process shows it, and says which process that
/// was and whether the press took. Reads only the other apps' window texts
/// and buttons, and only while the call waits for its answer.
func allowQuestion(about name: String) -> (by: String, pressed: Bool)? {
  guard mayUseAccessibility else { return nil }
  for app in NSWorkspace.shared.runningApplications
  where app.processIdentifier != getpid() && app.bundleIdentifier != bundleID {
    let owner = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(owner, 0.5)
    for window in attribute(owner, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
      var queue = [window]
      var visited = 0
      var mentions = false
      var allow: AXUIElement?
      while !queue.isEmpty && visited < 400 {
        let element = queue.removeFirst()
        visited += 1
        let words = [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute]
          .compactMap { attribute(element, $0) as? String }
        if words.contains(where: { $0.contains(name) }) { mentions = true }
        if attribute(element, kAXRoleAttribute) as? String == kAXButtonRole, words.contains("Allow") {
          allow = element
        }
        queue += attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
      }
      if mentions, let allow {
        let by = app.localizedName ?? app.bundleIdentifier ?? "pid \(app.processIdentifier)"
        return (by, AXUIElementPerformAction(allow, kAXPressAction as CFString) == .success)
      }
    }
  }
  return nil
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

/// A call the app doesn't know, listening and playing
/// (integration_test/login_call_helper.swift, the second argument when the
/// runner has a microphone): the call watcher must notice it and the meeting
/// control ask about it, in its own panel. [label] names the case in every
/// line; [windowAllowed] is whether the app's window may be on screen.
func callCheck(_ label: String, windowAllowed: Bool) {
  let helperURL = URL(fileURLWithPath: CommandLine.arguments[2])
  let helperLog = NSTemporaryDirectory() + "kapy-call-helper.log"
  try? FileManager.default.removeItem(atPath: helperLog)
  // The control comes up as the panel above the menu bar's level.
  func panels() -> [[String: Any]] {
    onScreen().filter { !isMainWindow($0) && number($0, kCGWindowLayer) != statusLayer }
  }
  func helperSaid() -> String {
    (try? String(contentsOfFile: helperLog, encoding: .utf8)) ?? ""
  }
  let panelsBefore = panels().count
  let configuration = NSWorkspace.OpenConfiguration()
  configuration.activates = false
  configuration.addsToRecentItems = false
  configuration.arguments = ["40", helperLog]
  let helper = Launch()
  NSWorkspace.shared.openApplication(at: helperURL, configuration: configuration) { app, error in
    DispatchQueue.main.async {
      helper.app = app
      helper.error = error?.localizedDescription
    }
  }
  let start = Date()
  var asked: Int?
  var windowDuringCall = false
  var listening: Int?
  // macOS asks whether the call may use the microphone, and the grant the
  // script writes doesn't spare it on every runner: Allow is pressed here,
  // as a person would, and the 25 s for the question count from the moment
  // the call has the microphone.
  var allowed: Int?
  var lastLook = -1000
  var toldOwners = false
  var deadline = 25_000
  while Int(Date().timeIntervalSince(start) * 1000) < deadline {
    let ms = Int(Date().timeIntervalSince(start) * 1000)
    if onScreen().contains(where: isMainWindow) { windowDuringCall = true }
    if listening == nil && helperSaid().contains("listening and playing") {
      listening = ms
      deadline = max(deadline, ms + 25_000)
    }
    if listening == nil && allowed == nil && ms - lastLook >= 500 {
      lastLook = ms
      if let answer = allowQuestion(about: "CallHelper") {
        say("macOS asked whether the call may use the microphone (shown by \(answer.by)); Allow \(answer.pressed ? "pressed" : "NOT pressed, trying again") at \(ms) ms")
        if answer.pressed { allowed = ms }
      } else if !toldOwners && ms > 3000 && helperSaid().contains("started") {
        toldOwners = true
        let owners = Set(
          (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
            .compactMap { $0[kCGWindowOwnerName as String] as? String })
        say("no question about the call's microphone found yet; windows on screen belong to: \(owners.sorted().joined(separator: ", "))")
      }
    }
    if helperSaid().contains("no input") || helperSaid().contains("couldn't start") { break }
    if panels().count > panelsBefore {
      asked = ms
      break
    }
    spin(0.05)
  }
  let said = helperSaid().split(separator: "\n").map { $0.split(separator: " ", maxSplits: 1).last ?? "" }
  if let error = helper.error {
    fail("\(label): the call couldn't open: \(error)")
  } else if said.contains("no input") {
    say("SKIP \(label): the call found no microphone on this runner")
  } else if let asked {
    let from = listening.map { ", \(asked - $0) ms after the call began" } ?? ""
    say("\(label): the control asked about it at \(asked) ms\(from)")
    spin(1)
    if let panel = panels().first, let id = number(panel, kCGWindowNumber) {
      try? FileManager.default.createDirectory(
        atPath: "build/screenshots", withIntermediateDirectories: true)
      let capture = Process()
      capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      capture.arguments = ["-x", "-o", "-l\(id)", "build/screenshots/\(label.replacingOccurrences(of: " ", with: "-"))-asked.png"]
      try? capture.run()
      capture.waitUntilExit()
      say("picture: build/screenshots/\(label.replacingOccurrences(of: " ", with: "-"))-asked.png")
    }
  } else {
    let waited = Int(Date().timeIntervalSince(start) * 1000)
    let microphone = listening.map {
      "the call had the microphone from \($0) ms and was watched \(waited - $0) ms after that"
    } ?? "the call never had the microphone\(allowed.map { " (Allow pressed at \($0) ms)" } ?? " (no question from macOS found to allow)")"
    fail(
      "\(label): no question in \(waited) ms; \(microphone); the call said \(said.isEmpty ? "nothing" : said.joined(separator: ", "))")
    // What the app and the call logged meanwhile, for whoever looks next.
    let logs = Process()
    let pipe = Pipe()
    logs.executableURL = URL(fileURLWithPath: "/usr/bin/log")
    logs.arguments = [
      "show", "--style", "compact", "--last", "\(waited / 1000 + 15)s", "--predicate",
      "process == \"\(appName)\" OR process == \"CallHelper\"",
    ]
    logs.standardOutput = pipe
    try? logs.run()
    let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    logs.waitUntilExit()
    let lines = text.split(separator: "\n").filter {
      $0.contains("KapyNotes") || $0.contains("flutter") || $0.contains("CallHelper") || $0.contains("TCC")
    }
    say("the app's and the call's log lines meanwhile: \(lines.count)")
    for line in lines.suffix(60) { say("  log: \(line)") }
    try? FileManager.default.createDirectory(
      atPath: "build/screenshots", withIntermediateDirectories: true)
    let capture = Process()
    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    capture.arguments = ["-x", "build/screenshots/\(label.replacingOccurrences(of: " ", with: "-"))-not-asked.png"]
    try? capture.run()
    capture.waitUntilExit()
    say("picture: build/screenshots/\(label.replacingOccurrences(of: " ", with: "-"))-not-asked.png")
  }
  if windowDuringCall && !windowAllowed { fail("\(label): the window came on screen") }
  helper.app?.terminate()
  let end = Date().addingTimeInterval(10)
  while helper.app?.isTerminated == false && Date() < end { spin(0.1) }
  helper.app?.forceTerminate()
  if asked != nil {
    let gone = Date()
    while panels().count > panelsBefore && Date().timeIntervalSince(gone) < 20 { spin(0.1) }
    if panels().count > panelsBefore {
      fail("\(label): the question was still up 20 s after the call ended")
    } else {
      say("\(label): the question went \(Int(Date().timeIntervalSince(gone) * 1000)) ms after the call ended")
    }
  }
  if !windowAllowed && onScreen().contains(where: isMainWindow) {
    fail("\(label): the window came on screen")
  }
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
// The same call, as a control for the one after the login launch: first
// with the window open, then with it closed and the app kept in the menu
// bar, as people who keep it running have it.
if CommandLine.arguments.count > 2, ordinary.app?.isTerminated == false {
  callCheck("call with the window open", windowAllowed: true)
  spin(3)
  if let pid = ordinary.app?.processIdentifier, closeMainWindow(pid) {
    let gone = Date()
    while onScreen().contains(where: isMainWindow) && Date().timeIntervalSince(gone) < 10 { spin(0.1) }
    if onScreen().contains(where: isMainWindow) {
      fail("closing the window: it was still on screen 10 s later")
    } else {
      say("closing the window: it went, and the app keeps running: \(ordinary.app?.isTerminated == false)")
      spin(5)
      callCheck("call with the window closed", windowAllowed: false)
    }
  } else {
    fail("closing the window: found no close button to press")
  }
}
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

// A call while the app runs from its login launch, with no window, as most
// people will have it when a call starts (KAP-1009).
if CommandLine.arguments.count > 2, pid != nil, login.app?.isTerminated == false {
  callCheck("call after the login launch", windowAllowed: false)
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
