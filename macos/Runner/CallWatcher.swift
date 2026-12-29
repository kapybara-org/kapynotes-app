import AppKit
import CoreAudio
import Foundation

/// Reports which apps start and stop using the microphone, and which start
/// and stop playing sound, Kapy Notes never among them, since voice notes
/// and dictation use the microphone too. Which of them are calls is Dart's
/// to tell (CallSense), the same on every platform.
///
/// The audio server lists every process using sound and whether each is
/// taking input (macOS 14.2 and later). Reading that asks the person for
/// nothing; only recording the call's sound does. A process here is the one
/// holding the microphone, which for a call in a browser is a helper, so each
/// is reported as the app it lives in.
///
/// The audio server's notices are listened for, and the list is read again
/// every second too: on GitHub's macOS 15 runner a process taking the
/// microphone raised none that reached this.
///
/// Playing comes with whether the process plays only on devices it also
/// listens on. On macOS 15 an app that only listens, through an audio queue,
/// on a microphone that is also a speaker (a headset, AirPods, a loopback
/// driver) shows as running output on that device: running its input runs
/// the whole device. Sound on another device is sound for sure.
@available(macOS 14.2, *)
final class CallWatcher {
  struct MicUser: Equatable {
    let pid: pid_t
    let bundleId: String
    let name: String
  }

  enum Change {
    case started(MicUser)
    case ended(MicUser)
    case playing(MicUser, Bool, onItsMicrophoneOnly: Bool)
  }

  private let queue = DispatchQueue(label: "com.kapybara.kapynotes.calls")
  private let onChange: (Change) -> Void
  private let ignored: Set<pid_t>
  private let ownApp = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL

  private var users: [pid_t: MicUser] = [:]
  private var players: [pid_t: MicUser] = [:]
  private var onItsMicrophone: [pid_t: Bool] = [:]
  private var watched: [AudioObjectID: [(AudioObjectPropertySelector, AudioObjectPropertyListenerBlock)]] = [:]
  private var listListener: AudioObjectPropertyListenerBlock?
  private var poll: DispatchSourceTimer?
  private var watching = false

  /// [alsoIgnored] leaves out more processes than Kapy Notes itself. Only
  /// the Swift check on CI uses it.
  init(alsoIgnored: [pid_t] = [], onChange: @escaping (Change) -> Void) {
    ignored = Set(alsoIgnored + [getpid()])
    self.onChange = onChange
  }

  /// Reports every app already using the microphone, then each change.
  func start() {
    queue.async {
      guard !self.watching else { return }
      self.watching = true
      var address = CoreAudioQuery.property(kAudioHardwarePropertyProcessObjectList)
      let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.rescan() }
      if AudioObjectAddPropertyListenerBlock(CoreAudioQuery.system, &address, self.queue, listener) == noErr {
        self.listListener = listener
      }
      let poll = DispatchSource.makeTimerSource(queue: self.queue)
      poll.schedule(deadline: .now() + 1, repeating: 1)
      poll.setEventHandler { [weak self] in self?.rescan() }
      poll.resume()
      self.poll = poll
      self.rescan()
    }
  }

  /// Stops watching, reporting nothing more, not even calls that were going.
  func stop() {
    queue.sync {
      if let listener = listListener {
        var address = CoreAudioQuery.property(kAudioHardwarePropertyProcessObjectList)
        AudioObjectRemovePropertyListenerBlock(CoreAudioQuery.system, &address, queue, listener)
      }
      listListener = nil
      poll?.cancel()
      poll = nil
      watching = false
      for (process, listeners) in watched { forget(process, listeners) }
      watched = [:]
      users = [:]
      players = [:]
      onItsMicrophone = [:]
    }
  }

  private func rescan() {
    guard watching else { return }
    let processes = CoreAudioQuery.objects(CoreAudioQuery.system, kAudioHardwarePropertyProcessObjectList)
    let present = Set(processes)
    for (process, listeners) in watched where !present.contains(process) {
      forget(process, listeners)
      watched[process] = nil
    }
    for process in processes where watched[process] == nil {
      var listeners: [(AudioObjectPropertySelector, AudioObjectPropertyListenerBlock)] = []
      for selector in Self.watchedProperties {
        var address = CoreAudioQuery.property(selector)
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.rescan() }
        if AudioObjectAddPropertyListenerBlock(process, &address, queue, listener) == noErr {
          listeners.append((selector, listener))
        }
      }
      watched[process] = listeners
    }

    var objects: [pid_t: AudioObjectID] = [:]
    let listening = running(processes, kAudioProcessPropertyIsRunningInput, known: users)
    let playing = running(processes, kAudioProcessPropertyIsRunningOutput, known: players, objects: &objects)
    var mine: [pid_t: Bool] = [:]
    for (pid, object) in objects where playing[pid] != nil { mine[pid] = Self.playsOnItsMicrophoneOnly(object) }
    for (pid, user) in users where listening[pid] == nil { onChange(.ended(user)) }
    for (pid, user) in players where playing[pid] == nil {
      onChange(.playing(user, false, onItsMicrophoneOnly: false))
    }
    for (pid, user) in playing where players[pid] == nil || onItsMicrophone[pid] != mine[pid] {
      onChange(.playing(user, true, onItsMicrophoneOnly: mine[pid] ?? false))
    }
    for (pid, user) in listening where users[pid] == nil { onChange(.started(user)) }
    users = listening
    players = playing
    onItsMicrophone = mine
  }

  /// Whether every device [process] runs output on is one it takes input
  /// from: no proof of sound, as above. False when the audio server doesn't
  /// say which devices.
  private static func playsOnItsMicrophoneOnly(_ process: AudioObjectID) -> Bool {
    let output = devices(process, kAudioObjectPropertyScopeOutput)
    guard !output.isEmpty else { return false }
    return Set(output).isSubset(of: Set(devices(process, kAudioObjectPropertyScopeInput)))
  }

  private static func devices(_ process: AudioObjectID, _ scope: AudioObjectPropertyScope) -> [AudioObjectID] {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioProcessPropertyDevices, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(process, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &ids) == noErr else { return [] }
    return ids
  }

  private static let watchedProperties = [
    kAudioProcessPropertyIsRunningInput, kAudioProcessPropertyIsRunningOutput,
  ]

  /// The processes, other than the ignored, whose [selector] says they are
  /// running, each as the app it lives in.
  private func running(
    _ processes: [AudioObjectID], _ selector: AudioObjectPropertySelector,
    known: [pid_t: MicUser]
  ) -> [pid_t: MicUser] {
    var objects: [pid_t: AudioObjectID] = [:]
    return running(processes, selector, known: known, objects: &objects)
  }

  /// [objects] gets each one's audio server object.
  private func running(
    _ processes: [AudioObjectID], _ selector: AudioObjectPropertySelector,
    known: [pid_t: MicUser], objects: inout [pid_t: AudioObjectID]
  ) -> [pid_t: MicUser] {
    var now: [pid_t: MicUser] = [:]
    for process in processes where CoreAudioQuery.uint32(process, selector) == 1 {
      guard let pid = CoreAudioQuery.pid(process), !ignored.contains(pid) else { continue }
      if let user = known[pid] ?? users[pid] ?? players[pid] ?? describe(pid: pid, process: process) {
        now[pid] = user
        objects[pid] = process
      }
    }
    return now
  }

  private func forget(
    _ process: AudioObjectID,
    _ listeners: [(AudioObjectPropertySelector, AudioObjectPropertyListenerBlock)]
  ) {
    for (selector, listener) in listeners {
      var address = CoreAudioQuery.property(selector)
      AudioObjectRemovePropertyListenerBlock(process, &address, queue, listener)
    }
  }

  /// The app a process belongs to: the outermost `.app` around it, so
  /// Google Chrome Helper is Google Chrome. Safari's sound goes through the
  /// system's WebKit, outside any app, in a process the system names for the
  /// app it works for, "Safari Graphics and Media": that app. Nil for Kapy
  /// Notes' own, which includes any helper inside it.
  private func describe(pid: pid_t, process: AudioObjectID) -> MicUser? {
    let running = NSRunningApplication(processIdentifier: pid)
    let reported = CoreAudioQuery.string(process, kAudioProcessPropertyBundleID) ?? ""
    let location = running?.bundleURL ?? running?.executableURL ?? Self.executable(of: pid)
    if let app = location.flatMap(Self.outermostApp) {
      if app.resolvingSymlinksInPath().standardizedFileURL == ownApp { return nil }
      // The sandbox may not let the app's Info.plist be read; the app
      // running there says who it is.
      let bundle = Bundle(url: app)
      let name = FileManager.default.displayName(atPath: app.path)
      return MicUser(
        pid: pid,
        bundleId: bundle?.bundleIdentifier ?? Self.runningApp(at: app)?.bundleIdentifier
          ?? running?.bundleIdentifier ?? reported,
        name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
    }
    if (running?.bundleIdentifier ?? reported).hasPrefix("com.apple.WebKit."),
      let host = Self.webKitHost(running?.localizedName), let id = host.bundleIdentifier
    {
      if id == Bundle.main.bundleIdentifier { return nil }
      return MicUser(pid: pid, bundleId: id, name: host.localizedName ?? "")
    }
    if reported == Bundle.main.bundleIdentifier { return nil }
    return MicUser(
      pid: pid,
      bundleId: running?.bundleIdentifier ?? reported,
      name: running?.localizedName ?? "")
  }

  /// The app a WebKit process works for, if it's running: the system names
  /// the process after it, "Safari Graphics and Media" in English, with the
  /// app's name in front or behind in other languages.
  private static func webKitHost(_ name: String?) -> NSRunningApplication? {
    guard let name else { return nil }
    let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
    guard let host = WebKitProcess.hostName(name, among: apps.compactMap(\.localizedName)) else { return nil }
    return apps.first { $0.localizedName == host }
  }

  /// Where [pid]'s program is, for a process that isn't an app of its own:
  /// Chrome's, Edge's and Brave's helpers, which hold the microphone for a
  /// call in them, live inside their app.
  private static func executable(of pid: pid_t) -> URL? {
    var path = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
    return URL(fileURLWithPath: String(cString: path))
  }

  /// The app running from [app], if one is.
  private static func runningApp(at app: URL) -> NSRunningApplication? {
    let path = app.resolvingSymlinksInPath().path
    return NSWorkspace.shared.runningApplications.first {
      $0.bundleURL?.resolvingSymlinksInPath().path == path
    }
  }

  private static func outermostApp(_ url: URL) -> URL? {
    var path = URL(fileURLWithPath: "/")
    for component in url.standardizedFileURL.pathComponents.dropFirst() {
      path.appendPathComponent(component)
      if component.hasSuffix(".app") { return path }
    }
    return nil
  }
}

/// Which running app a WebKit process works for, by the name the system
/// gives it: "Safari Graphics and Media" in English, with the app's name in
/// front or behind in other languages.
enum WebKitProcess {
  /// Of [names], the one [process] begins or ends with, the longest when
  /// more do: "Safari Technology Preview" over "Safari". Of two as long, the
  /// one in front: Safari's "Safari Grafik und Medien" isn't an app called
  /// Medien.
  static func hostName(_ process: String, among names: [String]) -> String? {
    names.compactMap { name -> (name: String, fit: Int)? in
      guard !name.isEmpty, name != process else { return nil }
      if process.hasPrefix(name) { return (name, name.count * 2 + 1) }
      if process.hasSuffix(name) { return (name, name.count * 2) }
      return nil
    }.max { $0.fit < $1.fit }?.name
  }
}
