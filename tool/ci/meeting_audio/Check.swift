// The Mac recorder's check on a CI runner: tool/ci/meeting_audio/run.sh
// builds this with macos/Runner/MeetingRecorder.swift and CallWatcher.swift
// into a small app and runs it once per mode. Each mode prints PASS and FAIL
// lines and exits non-zero on a failure.
//
//   record   two tracks, each with its own tone; off the record; a sample
//            rate change on the microphone; a sleep; then checks each piece
//   watch    the call watcher sees another app take the microphone, never
//            this one, which holds it too
//   writer   the track writer across format changes, as a headset's call
//            mode makes
//   idle     nothing playing at all: no call buffers come, and the call's
//            piece is still as long as the room's
//   refused  System Audio Recording not answered, another app playing: the
//            call's silence is reported and the room carries on
//   denied   the same with System Audio Recording turned off
//   kill     records, then dies by SIGKILL; verify-kill reads what is left
//   quit     records, then quits normally; verify-quit reads it
//   disk     records onto a small disk and fills it
//   stall    the recorder's queue held up three times for 0.5 s while both
//            tracks hear a tone: no hole in either, nothing added, and each
//            tone ends in the file when it ended in the room
//   only     a question, not the recorder: a tap of the call app's process
//            alone, beside another app's sound, and what it misses when the
//            call moves to a new process
import AVFoundation
import AppKit
import CoreAudio

func say(_ line: String) {
  print(line)
  fflush(stdout)
}

var failures = 0
func expect(_ ok: Bool, _ what: String) {
  say((ok ? "PASS " : "FAIL ") + what)
  if !ok { failures += 1 }
}

let arguments = CommandLine.arguments
let mode = arguments.count > 1 ? arguments[1] : "record"
let folder = URL(
  fileURLWithPath: arguments.count > 2
    ? arguments[2] : NSHomeDirectory() + "/check-" + mode.replacingOccurrences(of: "verify-", with: ""),
  isDirectory: true)
let loopback = "BlackHole 2ch"

final class Events {
  private let lock = NSLock()
  private var all: [MeetingRecorderEvent] = []
  func add(_ event: MeetingRecorderEvent) {
    lock.lock()
    all.append(event)
    lock.unlock()
    say("event \(event)")
  }
  var list: [MeetingRecorderEvent] {
    lock.lock()
    defer { lock.unlock() }
    return all
  }
}

func wait(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

func spawn(_ name: String, _ args: [String]) -> Process {
  let process = Process()
  process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/\(name)")
  process.arguments = args
  try? process.run()
  wait(1)
  return process
}

func start(_ recorder: MeetingRecorder) -> MeetingRecorderError? {
  let done = DispatchSemaphore(value: 0)
  var failure: MeetingRecorderError?
  recorder.start(folder: folder) { error in
    failure = error
    done.signal()
  }
  done.wait()
  return failure
}

func call(_ action: (@escaping () -> Void) -> Void) {
  let done = DispatchSemaphore(value: 0)
  action { done.signal() }
  done.wait()
}

func sizes() -> [String: Int] {
  var all: [String: Int] = [:]
  for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
    all[name] = (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)[.size] as? Int) ?? 0
  }
  return all
}

/// A piece read back: its length, and how loud each tone is in it.
struct Heard {
  let seconds: Double
  /// 1 kHz, the call on the default output.
  let low: Double
  /// 2 kHz, a second call app on another output.
  let mid: Double
  /// 3 kHz, the room.
  let high: Double
}

func goertzel(_ samples: [Float], _ rate: Double, _ hertz: Double) -> Double {
  let k = 2 * cos(2 * .pi * hertz / rate)
  var a = 0.0, b = 0.0
  for sample in samples {
    let c = Double(sample) + k * a - b
    b = a
    a = c
  }
  return (a * a + b * b - k * a * b) / Double(max(samples.count, 1))
}

func hear(_ url: URL) -> Heard? {
  guard let file = try? AVAudioFile(forReading: url),
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
    (try? file.read(into: buffer)) != nil, let data = buffer.floatChannelData
  else { return nil }
  let rate = file.processingFormat.sampleRate
  let samples = Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
  return Heard(
    seconds: Double(buffer.frameLength) / rate,
    low: goertzel(samples, rate, 1000),
    mid: goertzel(samples, rate, 2000),
    high: goertzel(samples, rate, 3000))
}

/// How loud [hertz] is between [from] and [to] seconds into a file.
func loudness(_ url: URL, _ hertz: Double, from: Double, to: Double) -> Double {
  guard let file = try? AVAudioFile(forReading: url),
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
    (try? file.read(into: buffer)) != nil, let data = buffer.floatChannelData
  else { return -1 }
  let rate = file.processingFormat.sampleRate
  let start = min(Int(from * rate), Int(buffer.frameLength))
  let end = min(Int(to * rate), Int(buffer.frameLength))
  return goertzel(Array(UnsafeBufferPointer(start: data[0] + start, count: max(0, end - start))), rate, hertz)
}

/// How loud [hertz] is in each 20 ms of a file.
func windows(_ url: URL, _ hertz: Double) -> [Double] {
  guard let file = try? AVAudioFile(forReading: url),
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
    (try? file.read(into: buffer)) != nil, let data = buffer.floatChannelData
  else { return [] }
  let size = Int(file.processingFormat.sampleRate / 50)
  return stride(from: 0, to: Int(buffer.frameLength) - size, by: size).map {
    goertzel(Array(UnsafeBufferPointer(start: data[0] + $0, count: size)), file.processingFormat.sampleRate, hertz)
  }
}

/// Whole ADTS frames in a piece, and whether anything follows the last.
func frames(_ url: URL) -> (count: Int, whole: Bool) {
  guard let bytes = try? [UInt8](Data(contentsOf: url)) else { return (0, false) }
  var at = 0, count = 0
  while at + 7 <= bytes.count, bytes[at] == 0xFF, bytes[at + 1] & 0xF6 == 0xF0 {
    let length = (Int(bytes[at + 3] & 3) << 11) | (Int(bytes[at + 4]) << 3) | (Int(bytes[at + 5]) >> 5)
    if length < 7 || at + length > bytes.count { break }
    at += length
    count += 1
  }
  return (count, at == bytes.count)
}

func pieces(_ track: String) -> [URL] {
  ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    .filter { $0.hasPrefix(track + "-") && $0.hasSuffix(".aac") }
    .sorted()
    .map { folder.appendingPathComponent($0) }
}

func deviceNamed(_ name: String) -> AudioObjectID? {
  var address = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain)
  var size: UInt32 = 0
  AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size)
  var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
  AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids)
  return ids.first { id in
    var nameAddress = AudioObjectPropertyAddress(
      mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var value: Unmanaged<CFString>?
    var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    return AudioObjectGetPropertyData(id, &nameAddress, 0, nil, &nameSize, &value) == noErr
      && (value?.takeRetainedValue() as String?) == name
  }
}

/// What a headset does when a call starts: its microphone's rate changes
/// under a running recording.
func changeRate(of name: String) -> Bool {
  guard let device = deviceNamed(name) else { return false }
  var address = AudioObjectPropertyAddress(
    mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain)
  var rate: Float64 = 0
  var size = UInt32(MemoryLayout<Float64>.size)
  AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate)
  var next: Float64 = rate == 48000 ? 44100 : 48000
  let status = AudioObjectSetPropertyData(device, &address, 0, nil, size, &next)
  say("rate of \(name): \(rate) -> \(next), status \(status)")
  return status == noErr
}

func segments(_ events: [MeetingRecorderEvent]) -> Int {
  events.filter { if case .segment = $0 { return true } else { return false } }.count
}

func lost(_ events: [MeetingRecorderEvent]) -> Bool {
  events.contains { if case .callSoundLost = $0 { return true } else { return false } }
}

func silent(_ events: [MeetingRecorderEvent]) -> Bool? {
  var last: Bool?
  for event in events { if case .callSilent(let value) = event { last = value } }
  return last
}

func checkWriter() {
  let url = folder.appendingPathComponent("writer.aac")
  guard let writer = try? TrackWriter(url: url) else { return expect(false, "writer opens") }
  // A second each: the Mac's usual 48 kHz stereo, a headset's 16 kHz call
  // mode, then 24 kHz.
  for (rate, channels) in [(48000.0, 2), (16000.0, 1), (24000.0, 1)] as [(Double, AVAudioChannelCount)] {
    let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
    var phase = 0.0
    for _ in 0..<10 {
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate / 10))!
      buffer.frameLength = buffer.frameCapacity
      for frame in 0..<Int(buffer.frameLength) {
        for channel in 0..<Int(channels) { buffer.floatChannelData![channel][frame] = Float(0.3 * sin(phase)) }
        phase += 2 * .pi * 1000 / rate
      }
      do { try writer.write(buffer) } catch { return expect(false, "writes at \(rate) Hz: \(error)") }
    }
  }
  writer.close()
  let heard = hear(url)
  say("writer: \(String(describing: heard))")
  expect(heard.map { abs($0.seconds - 3) < 0.15 } == true, "three seconds written across three formats")
  expect(heard.map { $0.low > 100 * $0.high } == true, "still the 1 kHz tone after each change")
  expect(frames(url).whole, "every frame whole")
}

func checkRecord() {
  let events = Events()
  let room = spawn("tone", ["3000", loopback])
  let recorder = MeetingRecorder(alsoExcluded: [room.processIdentifier], onEvent: events.add)
  let began = Date()
  expect(start(recorder) == nil, "starts")
  wait(5)
  expect(!lost(events.list) && silent(events.list) == nil, "only an excluded app playing for 5 s: nothing said about the call")
  let others = spawn("tone", ["1000"])
  // Two outputs at once: another app playing to a device that isn't the
  // default. The loopback carries it to the microphone too, which is fine;
  // what matters is that the call's track has it.
  let elsewhere = spawn("tone", ["2000", loopback])
  wait(4)
  call(recorder.pause)
  let before = sizes()
  wait(3)
  expect(sizes() == before, "off the record for 3 s: not a byte written")
  call(recorder.resume)
  wait(3)
  if !changeRate(of: loopback) { say("SKIP the rate change: the device refused it") }
  wait(4)
  DispatchQueue.main.sync {
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
  }
  let asleep = sizes()
  wait(2)
  expect(sizes() == asleep, "asleep for 2 s: not a byte written")
  DispatchQueue.main.sync {
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
  }
  wait(3)
  call(recorder.stop)
  let wall = Date().timeIntervalSince(began)
  others.terminate()
  elsewhere.terminate()
  room.terminate()

  let list = events.list
  expect(!lost(list) && silent(list) != true, "the call's sound was never lost or silent")
  expect(segments(list) >= 4, "a piece for the start, the resume, the rate change and the wake (\(segments(list)))")
  let calls = pieces("call"), rooms = pieces("room")
  expect(calls.count == rooms.count && calls.count >= 4, "\(calls.count) call and \(rooms.count) room pieces")
  var total = 0.0
  for (callURL, roomURL) in zip(calls, rooms) {
    guard let c = hear(callURL), let r = hear(roomURL) else {
      expect(false, "reads \(callURL.lastPathComponent) and \(roomURL.lastPathComponent)")
      continue
    }
    say(String(format: "%@: %.2f s, 1k %.2e, 2k %.2e, 3k %.2e | %@: %.2f s, 1k %.2e, 2k %.2e, 3k %.2e",
      callURL.lastPathComponent, c.seconds, c.low, c.mid, c.high,
      roomURL.lastPathComponent, r.seconds, r.low, r.mid, r.high))
    expect(c.mid > 10 * max(c.high, 1e-12), "\(callURL.lastPathComponent): an app on a second output is in the call")
    expect(abs(c.seconds - r.seconds) < 0.25, "\(callURL.lastPathComponent) as long as its room piece")
    expect(c.high * 100 < max(c.low, 1e-9), "\(callURL.lastPathComponent): the room's tone is not in the call")
    expect(r.low * 100 < max(r.high, 1e-9), "\(roomURL.lastPathComponent): the call's tone is not in the room")
    total += r.seconds
  }
  say(String(format: "recorded %.1f s of %.1f s", total, wall))
  expect(total > 15 && total < wall - 4.5, "the 5 s off the record and asleep are left out")
}

func checkWatch() {
  let events = Events()
  say("own pid \(getpid())")
  guard #available(macOS 14.2, *) else { return expect(false, "macOS 14.2") }
  let watcher = CallWatcher { change in say("call \(change)") }
  watcher.start()
  // Kapy Notes' own use of the microphone, which must not count.
  let own = RoomSound()
  do { try own.start() } catch { expect(false, "own microphone: \(error)") }
  wait(12)
  own.stop()
  wait(2)
  watcher.stop()
  _ = events
}

/// System Audio Recording not allowed, while another app plays.
func checkRefused() {
  let events = Events()
  let others = spawn("tone", ["1000"])
  let recorder = MeetingRecorder(onEvent: events.add)
  let began = Date()
  expect(start(recorder) == nil, "starts without System Audio Recording")
  expect(Date().timeIntervalSince(began) < 5, "and doesn't wait on the question to start the room")
  wait(15)
  call(recorder.stop)
  others.terminate()
  say("stopped \(String(format: "%.1f", Date().timeIntervalSince(began))) s after starting")
  expect(silent(events.list) == true, "the call's silence is reported while another app plays")
  expect(!lost(events.list), "and the call isn't given up")
  let room = pieces("room").first.flatMap(hear)
  expect(room.map { $0.seconds > 12 } == true, "the room recorded on (\(room?.seconds ?? 0) s)")
  for url in pieces("call") {
    let heard = hear(url)
    say("\(url.lastPathComponent): \(String(describing: heard))")
    expect(heard.map { $0.low < 1e-9 } ?? true, "\(url.lastPathComponent) holds none of the other app's sound")
  }
}

/// Nothing playing anywhere: a tap gets no buffers then.
func checkIdle() {
  let events = Events()
  let recorder = MeetingRecorder(onEvent: events.add)
  expect(start(recorder) == nil, "starts")
  wait(6)
  call(recorder.stop)
  expect(!lost(events.list) && silent(events.list) == nil, "six silent seconds: nothing said about the call")
  let c = pieces("call").first.flatMap(hear), r = pieces("room").first.flatMap(hear)
  say("idle: call \(String(describing: c)), room \(String(describing: r))")
  expect(c != nil && r != nil && abs(c!.seconds - r!.seconds) < 0.25, "the call's piece is filled out to the room's length")
}

func checkKill() {
  let events = Events()
  let room = spawn("tone", ["3000", loopback])
  let recorder = MeetingRecorder(alsoExcluded: [room.processIdentifier], onEvent: events.add)
  _ = spawn("tone", ["1000"])
  expect(start(recorder) == nil, "starts")
  wait(5)
  say("killing")
  kill(getpid(), SIGKILL)
}

func verifyKill() {
  for url in pieces("call") + pieces("room") {
    let read = frames(url)
    let seconds = Double(read.count) * 1024 / 16000
    say(String(format: "%@: %d whole frames, %.2f s, tail %@", url.lastPathComponent, read.count, seconds, read.whole ? "none" : "cut"))
    expect(seconds > 3.5, "\(url.lastPathComponent) kept what was recorded before the kill")
  }
  expect(!pieces("room").isEmpty, "a room piece exists")
}

/// Held past checkQuit's return, as the app holds its recorder, so it is
/// still there to close its pieces when the app quits.
var quitting: MeetingRecorder?

func checkQuit() {
  let events = Events()
  let recorder = MeetingRecorder(onEvent: events.add)
  quitting = recorder
  expect(start(recorder) == nil, "starts")
  wait(4)
  say("quitting")
  DispatchQueue.main.async { NSApp.terminate(nil) }
}

func verifyQuit() {
  for url in pieces("room") + pieces("call") {
    let read = frames(url)
    expect(read.whole && read.count > 50, "\(url.lastPathComponent) closed whole by the quit (\(read.count) frames)")
  }
  expect(!pieces("room").isEmpty, "a room piece exists")
}

func checkDisk() {
  let events = Events()
  let recorder = MeetingRecorder(onEvent: events.add)
  expect(start(recorder) == nil, "starts with \(MeetingRecorder.freeBytes(at: folder) / 1_000_000) MB free")
  wait(3)
  let filler = folder.deletingLastPathComponent().appendingPathComponent("filler")
  let free = MeetingRecorder.freeBytes(at: folder)
  let size = max(0, free - MeetingRecorder.reserveBytes + 20_000_000)
  FileManager.default.createFile(atPath: filler.path, contents: Data(count: Int(size)))
  say("filled \(size / 1_000_000) MB, \(MeetingRecorder.freeBytes(at: folder) / 1_000_000) MB free")
  wait(4)
  let full = events.list.contains { if case .diskFull = $0 { return true } else { return false } }
  expect(full, "the recording stops as the disk fills")
  call(recorder.stop)
  for url in pieces("room") {
    let read = frames(url)
    expect(read.whole && Double(read.count) * 1024 / 16000 > 2.5, "\(url.lastPathComponent) kept, whole")
  }
  try? FileManager.default.removeItem(at: filler)
}

/// A tap of [pids] alone, recorded into [url] while [during] runs.
@available(macOS 14.2, *)
func tapOnly(_ pids: [pid_t], into url: URL, during: () -> Void) {
  let processes = pids.compactMap(CoreAudioQuery.processObject(for:))
  say("tapping only \(pids) -> audio objects \(processes)")
  let description = CATapDescription(stereoMixdownOfProcesses: processes)
  description.isPrivate = true
  description.muteBehavior = .unmuted
  var tap = AudioObjectID(kAudioObjectUnknown)
  guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { return expect(false, "tap") }
  var address = CoreAudioQuery.property(kAudioTapPropertyFormat)
  var asbd = AudioStreamBasicDescription()
  var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
  AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &asbd)
  let format = AVAudioFormat(streamDescription: &asbd)!
  let settings: [String: Any] = [
    kAudioAggregateDeviceNameKey: "kapy292 only", kAudioAggregateDeviceUIDKey: UUID().uuidString,
    kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceTapAutoStartKey: true,
    kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]],
  ]
  var aggregate = AudioObjectID(kAudioObjectUnknown)
  AudioHardwareCreateAggregateDevice(settings as CFDictionary, &aggregate)
  let writer = try! TrackWriter(url: url)
  let queue = DispatchQueue(label: "only")
  var proc: AudioDeviceIOProcID?
  AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, queue) { _, input, _, _, _ in
    if let view = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil) {
      try? writer.write(view)
    }
  }
  AudioDeviceStart(aggregate, proc)
  during()
  AudioDeviceStop(aggregate, proc)
  AudioDeviceDestroyIOProcID(aggregate, proc!)
  queue.sync {}
  writer.close()
  AudioHardwareDestroyAggregateDevice(aggregate)
  AudioHardwareDestroyProcessTap(tap)
}

func checkOnly() {
  guard #available(macOS 14.2, *) else { return expect(false, "macOS 14.2") }
  // The call app and another app, both on the default output.
  let callApp = spawn("tone", ["1000"])
  let other = spawn("tone", ["2000"])
  let first = folder.appendingPathComponent("only.aac")
  tapOnly([callApp.processIdentifier], into: first) { wait(4) }
  let heard = hear(first)
  say("only the call app: \(String(describing: heard))")
  expect(heard.map { $0.low > 100 * max($0.mid, 1e-12) } == true, "a tap of the call app alone leaves the other app out")
  expect(heard.map { $0.low > 1e-6 } == true, "and hears the call app")

  // The call moves to a new process halfway, as a browser can when a tab's
  // audio moves between helpers: the tap keeps listening to the old one.
  let moved = folder.appendingPathComponent("moved.aac")
  var next: Process?
  tapOnly([callApp.processIdentifier], into: moved) {
    wait(2)
    callApp.terminate()
    next = spawn("tone", ["1500"])
    wait(2)
  }
  let after = hear(moved)
  say("after the call moved: \(String(describing: after))")
  let before = loudness(moved, 1000, from: 0.3, to: 1.8)
  let gone = loudness(moved, 1000, from: 3.3, to: 4.8)
  let replacement = loudness(moved, 1500, from: 3.3, to: 4.8)
  say(String(format: "RESULT one-process tap, call moved to a new process: old call before %.2e, after %.2e; new process after %.2e (%.1f s recorded)", before, gone, replacement, after?.seconds ?? 0))
  next?.terminate()
  other.terminate()
}

/// A busy Mac: the recorder's queue held up while both tracks hear a tone.
/// Each track must be as long as the time it covered, with no hole where
/// the queue was held, and each tone must stop in the file where it stopped
/// in the room. Timing a buffer by when it reached the queue would instead
/// put half a second of silence in at each hold.
func checkStall() {
  let events = Events()
  let room = spawn("tone", ["3000", loopback])
  let recorder = MeetingRecorder(alsoExcluded: [room.processIdentifier], onEvent: events.add)
  let others = spawn("tone", ["1000"])
  let began = Date()
  expect(start(recorder) == nil, "starts")
  wait(2)
  for _ in 0..<3 {
    recorder.hold(for: 0.5)
    wait(1.5)
  }
  let silenced = Date().timeIntervalSince(began)
  others.terminate()
  room.terminate()
  wait(2)
  call(recorder.stop)
  let stopped = Date().timeIntervalSince(began)
  var opened = 0.0
  for event in events.list { if case .segment(1, let at) = event { opened = at } }
  expect(segments(events.list) == 1, "one piece: holding the queue is not a change of device")
  var ends: [Double] = []
  for (track, hertz) in [("call", 1000.0), ("room", 3000.0)] {
    guard let url = pieces(track).first else {
      expect(false, "a \(track) piece")
      continue
    }
    let levels = windows(url, hertz)
    let seconds = Double(levels.count) / 50
    let loud = levels.max() ?? 0
    // Where the tone should play: from 0.5 s in until just before it stopped.
    let playing = levels.indices.filter { i in
      let t = Double(i) / 50
      return t > 0.5 && t < silenced - opened - 0.3
    }
    var hole = 0, run = 0
    for i in playing {
      run = levels[i] < loud / 100 ? run + 1 : 0
      hole = max(hole, run)
    }
    let end = (levels.lastIndex { $0 >= loud / 100 }).map { Double($0 + 1) / 50 } ?? 0
    say(String(format: "%@: %.2f s for %.2f s recorded, longest hole %d ms, tone ends at %.2f s, stopped at %.2f s",
      track, seconds, stopped - opened, hole * 20, end, silenced - opened))
    expect(abs(seconds - (stopped - opened)) < 0.35, "\(track): as long as the time it covered, nothing added for the holds")
    expect(hole * 20 < 100, "\(track): no hole where the queue was held")
    // A tone process takes a moment to die, and the AAC encoder's priming
    // puts 0.13 s in front: 0.35 s late on macos-15, the same on both
    // tracks. Arrival timing would make it 1.5 s.
    expect(end - (silenced - opened) < 0.6, "\(track): the tone ends in the file about when it ended in the room")
    ends.append(end)
  }
  expect(ends.count == 2 && abs(ends[0] - ends[1]) < 0.1, "both tones end at the same place in their tracks")
}

final class Check: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    say("macOS \(ProcessInfo.processInfo.operatingSystemVersionString), mode \(mode), folder \(folder.path)")
    if !mode.hasPrefix("verify") {
      try? FileManager.default.removeItem(at: folder)
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    DispatchQueue.global().async {
      switch mode {
      case "record": checkRecord()
      case "watch": checkWatch()
      case "writer": checkWriter()
      case "refused", "denied": checkRefused()
      case "idle": checkIdle()
      case "stall": checkStall()
      case "kill": checkKill()
      case "verify-kill": verifyKill()
      case "quit": checkQuit(); return
      case "verify-quit": verifyQuit()
      case "disk": checkDisk()
      case "only": checkOnly()
      default: expect(false, "a mode named \(mode)")
      }
      say(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
      exit(failures == 0 ? 0 : 1)
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 90) {
      say("FAIL hard stop after 90 s")
      exit(1)
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    say("terminating")
  }
}

let app = NSApplication.shared
let check = Check()
app.delegate = check
app.setActivationPolicy(.accessory)
app.run()
