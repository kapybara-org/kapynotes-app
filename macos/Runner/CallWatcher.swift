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
    case playing(MicUser, Bool)
  }

  private let queue = DispatchQueue(label: "com.kapybara.kapynotes.calls")
  private let onChange: (Change) -> Void
  private let ignored: Set<pid_t>
  private let ownApp = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL

  private var users: [pid_t: MicUser] = [:]
  private var players: [pid_t: MicUser] = [:]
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

    let listening = running(processes, kAudioProcessPropertyIsRunningInput, known: users)
    let playing = running(processes, kAudioProcessPropertyIsRunningOutput, known: players)
    for (pid, user) in users where listening[pid] == nil { onChange(.ended(user)) }
    for (pid, user) in players where playing[pid] == nil { onChange(.playing(user, false)) }
    for (pid, user) in playing where players[pid] == nil { onChange(.playing(user, true)) }
    for (pid, user) in listening where users[pid] == nil { onChange(.started(user)) }
    users = listening
    players = playing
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
    var now: [pid_t: MicUser] = [:]
    for process in processes where CoreAudioQuery.uint32(process, selector) == 1 {
      guard let pid = CoreAudioQuery.pid(process), !ignored.contains(pid) else { continue }
      if let user = known[pid] ?? users[pid] ?? players[pid] ?? describe(pid: pid, process: process) {
        now[pid] = user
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
  /// Google Chrome Helper is Google Chrome. Nil for Kapy Notes' own, which
  /// includes any helper inside it.
  private func describe(pid: pid_t, process: AudioObjectID) -> MicUser? {
    let running = NSRunningApplication(processIdentifier: pid)
    let reported = CoreAudioQuery.string(process, kAudioProcessPropertyBundleID) ?? ""
    let location = running?.bundleURL ?? running?.executableURL
    if let app = location.flatMap(Self.outermostApp) {
      if app.resolvingSymlinksInPath().standardizedFileURL == ownApp { return nil }
      let bundle = Bundle(url: app)
      let name = FileManager.default.displayName(atPath: app.path)
      return MicUser(
        pid: pid,
        bundleId: bundle?.bundleIdentifier ?? running?.bundleIdentifier ?? reported,
        name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
    }
    if reported == Bundle.main.bundleIdentifier { return nil }
    return MicUser(
      pid: pid,
      bundleId: running?.bundleIdentifier ?? reported,
      name: running?.localizedName ?? "")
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
