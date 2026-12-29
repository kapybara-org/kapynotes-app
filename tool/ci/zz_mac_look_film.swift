// KAPY-300 scratch (kapy300/mac-film, never merged): films Kapy Notes starting
// on a Mac set the other way round from the app, to see whether the window
// wears the app's look from its first visible frame.
//
//   swift tool/ci/zz_mac_look_film.swift <path to Kapy Notes.app> <out dir>
//
// For each start: the system's light or dark, the app's saved look, whether
// the runner remembers a look (windowMaterialDark), a whole-screen film from
// just before the launch (<name>.mov), and when and where the window first
// came on screen. It replaces the app's data, so it is for CI runners only.
import AppKit

guard ProcessInfo.processInfo.environment["CI"] == "true" else {
  print("zz_mac_look_film.swift is for CI runners: it replaces the app data.")
  exit(2)
}

let appURL = URL(fileURLWithPath: CommandLine.arguments[1])
let out = CommandLine.arguments[2]
let appName = appURL.deletingPathExtension().lastPathComponent
let bundleID = Bundle(url: appURL)!.bundleIdentifier!
let container = "\(NSHomeDirectory())/Library/Containers/\(bundleID)/Data"
let dataFolder = "\(container)/Library/Application Support/\(bundleID)"
let prefsPath = "\(container)/Library/Preferences/\(bundleID)"
let marksFile = "\(container)/tmp/kapynotes-startup.log"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func say(_ line: String) {
  print("MAC_FILM \(line)")
  fflush(stdout)
}

func spin(_ seconds: Double) {
  RunLoop.current.run(until: Date().addingTimeInterval(seconds))
}

@discardableResult
func run(_ path: String, _ arguments: [String]) -> (Int32, String) {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: path)
  process.arguments = arguments
  let pipe = Pipe()
  process.standardOutput = pipe
  process.standardError = pipe
  try? process.run()
  process.waitUntilExit()
  let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
  return (process.terminationStatus, text.trimmingCharacters(in: .whitespacesAndNewlines))
}

func number(_ window: [String: Any], _ key: CFString) -> Int? {
  (window[key as String] as? NSNumber)?.intValue
}

func mainWindow() -> [String: Any]? {
  let all =
    CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  return all.first {
    ($0[kCGWindowOwnerName as String] as? String) == appName && number($0, kCGWindowLayer) == 0
      && (number($0[kCGWindowBounds as String] as? [String: Any] ?? [:], "Width" as CFString) ?? 0)
        >= 200
  }
}

func systemStyle() -> String {
  run("/usr/bin/defaults", ["read", "-g", "AppleInterfaceStyle"]).1.isEmpty
    ? "Light" : run("/usr/bin/defaults", ["read", "-g", "AppleInterfaceStyle"]).1
}

/// Turns the whole Mac light or dark, the way System Settings does, with the
/// global preference as a fallback where System Events won't answer.
func setSystem(dark: Bool) {
  let (status, text) = run(
    "/usr/bin/osascript",
    ["-e", "tell application \"System Events\" to tell appearance preferences to set dark mode to \(dark)"])
  if status != 0 {
    say("osascript could not switch the appearance (\(text)); writing the global preference")
    if dark {
      run("/usr/bin/defaults", ["write", "-g", "AppleInterfaceStyle", "Dark"])
    } else {
      run("/usr/bin/defaults", ["delete", "-g", "AppleInterfaceStyle"])
    }
  }
  spin(2)
  say("system is now \(systemStyle())")
}

/// Ends the app with its window still open: as Quit does when [quit], else
/// as a crash or a force quit does.
func quitAll(quit: Bool = false) {
  for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
    if quit { app.terminate() } else { app.forceTerminate() }
    let end = Date().addingTimeInterval(20)
    while !app.isTerminated && Date() < end { spin(0.1) }
    if !app.isTerminated { app.forceTerminate() }
  }
  spin(1)
}

func seed(look: String) {
  try? FileManager.default.removeItem(atPath: dataFolder)
  try? FileManager.default.createDirectory(atPath: dataFolder, withIntermediateDirectories: true)
  let store: [String: Any] = [
    "appearance.v1": look, "setup.v1": true, "loginItemDefaulted.v1": true,
    "windowX.v1": 120.0, "windowY.v1": 80.0, "windowWidth.v1": 900.0, "windowHeight.v1": 640.0,
  ]
  let data = try! JSONSerialization.data(withJSONObject: store)
  FileManager.default.createFile(atPath: "\(dataFolder)/kapy-notes.json", contents: data)
}

func remembered() -> String {
  let (status, text) = run("/usr/bin/defaults", ["read", prefsPath, "windowMaterialDark"])
  return status == 0 ? text : "nothing"
}

func forget() {
  run("/usr/bin/defaults", ["delete", prefsPath, "windowMaterialDark"])
}

/// Launches the app and watches for its window for [seconds]; films the
/// screen meanwhile when [film]. The app is left running with its window
/// open, for the next start to end as it chooses.
func start(_ name: String, film: Bool, seconds: Double, quitBefore: Bool = true) {
  quitAll(quit: quitBefore)
  try? FileManager.default.removeItem(atPath: marksFile)
  let before = remembered()
  var recorder: Process?
  if film {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = ["-v", "-x", "-V", "\(Int(seconds) + 2)", "\(out)/\(name).mov"]
    try? process.run()
    recorder = process
    spin(1.5)
  }
  let configuration = NSWorkspace.OpenConfiguration()
  configuration.activates = true
  configuration.addsToRecentItems = false
  let launched = Date()
  NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { _, error in
    if let error { say("\(name): launch failed: \(error.localizedDescription)") }
  }
  var first: Int?
  var bounds = ""
  while Date().timeIntervalSince(launched) < seconds {
    if first == nil, let window = mainWindow() {
      first = Int(Date().timeIntervalSince(launched) * 1000)
      let b = window[kCGWindowBounds as String] as? [String: Any] ?? [:]
      bounds = ["X", "Y", "Width", "Height"].map { "\(number(b, $0 as CFString) ?? -1)" }.joined(separator: ",")
    }
    spin(0.004)
  }
  let marks = ((try? String(contentsOfFile: marksFile, encoding: .utf8)) ?? "")
    .split(separator: "\n").joined(separator: " ")
  say(
    "\(name): system \(systemStyle()), remembered before \(before), after \(remembered()), "
      + "window first on screen \(first.map { "at \($0) ms" } ?? "never") bounds \(bounds), "
      + "film \(film ? "\(name).mov, launched \(Int(launched.timeIntervalSince1970 * 1000))" : "none"), "
      + "after the app was \(quitBefore ? "quit" : "force-quit with its window open"), marks: \(marks)")
  recorder?.waitUntilExit()
}

say("screen scale \(NSScreen.main?.backingScaleFactor ?? 0), frame \(NSScreen.main?.frame ?? .zero)")

// A dark app on a light Mac: one launch for the runner to remember the look,
// then two filmed starts.
setSystem(dark: false)
seed(look: "dark")
forget()
start("prime-dark", film: false, seconds: 12)
start("dark-app-light-mac-after-quit", film: true, seconds: 8)
start("dark-app-light-mac-after-window-left-open", film: true, seconds: 8, quitBefore: false)

// A light app on a dark Mac, the same way.
quitAll()
setSystem(dark: true)
seed(look: "light")
start("prime-light", film: false, seconds: 12, quitBefore: false)
start("light-app-dark-mac-after-quit", film: true, seconds: 8)
start("light-app-dark-mac-after-window-left-open", film: true, seconds: 8, quitBefore: false)

// A first launch remembers nothing and follows the system: a dark app on a
// light Mac shows light until Flutter draws.
quitAll()
setSystem(dark: false)
seed(look: "dark")
forget()
start("first-launch-dark-app-light-mac", film: true, seconds: 8, quitBefore: false)

quitAll()
setSystem(dark: false)
