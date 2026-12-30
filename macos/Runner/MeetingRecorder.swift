import AVFoundation
import Accelerate
import AppKit
import CoreAudio
import Foundation
import SoundAnalysis

/// What a meeting recording reports, on the recorder's own queue.
enum MeetingRecorderEvent {
  /// Both tracks began piece [index], [at] seconds after the start.
  case segment(index: Int, at: TimeInterval)
  /// The call's sound could not be got at all: from here on only the room.
  case callSoundLost
  /// Other apps are playing, yet the call's track has heard nothing but
  /// silence: most likely System Audio Recording is off or still being
  /// asked. False once it hears something. The track keeps recording.
  case callSilent(Bool)
  /// How loud the meeting is, the louder track's RMS since the last one, at
  /// most about eight times a second and only while on the record.
  case level(Float)
  /// This recording tells voices from other sound and reports them by
  /// `voice`. Not sent where the system's sound classifier can't be made.
  case voicesWatched
  /// Someone was heard speaking, on the call's track or the room's: a
  /// voice, not a fan or a keyboard. At most every 5 seconds per track,
  /// only while on the record.
  case voice(onCall: Bool)
  /// The disk is all but full; the recording has stopped.
  case diskFull
  /// The recording stopped on its own for another reason.
  case failed(String)
}

enum MeetingRecorderError: Error {
  case microphoneRefused
  case noMicrophone
  case noSpace
  case busy
  case failed(String)

  var code: String {
    switch self {
    case .microphoneRefused: return "microphoneRefused"
    case .noMicrophone: return "noMicrophone"
    case .noSpace: return "noSpace"
    case .busy: return "busy"
    case .failed(let why): return why
    }
  }
}

/// Records a meeting as two tracks: everything the Mac plays but Kapy Notes,
/// which is the call, and the microphone, which is the room. The rules over
/// it are in lib/meetings/meeting_recorder.dart; this only records.
///
/// The call is heard through a Core Audio process tap of every process but
/// this one (macOS 14.2 and later), so Kapy Notes' own sounds, a voice note
/// playing, never land in it. A sandboxed app may do this once the person
/// allows System Audio Recording, which macOS asks about the first time a tap
/// is made, so nothing asks before a recording does.
///
/// macOS says nothing of a refusal: the tap is made and then hears silence,
/// and while the question is up, making it waits (60 s on a CI runner, with
/// nobody to answer). A tap also gets no buffers at all while nothing plays.
/// So neither silence nor a gap means a refusal. What does is other apps
/// playing while the track has heard nothing: that is reported as
/// [MeetingRecorderEvent.callSilent], and the track keeps going.
///
/// Each track is written in pieces, `call-001.aac` and `room-001.aac` and
/// on, as ADTS: every AAC frame carries its own header, so a quit, a crash
/// or a full disk leaves a piece readable up to its last whole frame, and
/// lib/meetings/meeting_folder.dart joins them. A new piece starts at every
/// resume, wake and change of sound device. Off the record, asleep and
/// stopped, both sources are stopped outright: nothing is captured, not
/// captured and thrown away. Within a piece both tracks follow the clock: a
/// stretch a source gave nothing for (the call while nothing plays, or while
/// macOS asks) is written as silence, so the two stay lined up. The clock is
/// each buffer's own capture time, not when it reaches [queue], so a busy
/// Mac that holds buffers up only delays them.
///
/// Everything happens on [queue]; the sources' buffers are copied and sent
/// there, tagged with the piece they belong to, and any from a piece already
/// closed are dropped. The call's tap is made, started and stopped on
/// [callControl] instead, in order, because making and starting it can wait
/// on the person.
final class MeetingRecorder {
  /// Whether this Mac can hear other apps at all.
  static var hearsCalls: Bool {
    if #available(macOS 14.2, *) { return true }
    return false
  }

  /// Below this much free space a recording stops and keeps what it has,
  /// leaving room to join its pieces, which needs as much again as they
  /// take: an hour of both tracks is about 30 MB.
  static let reserveBytes: Int64 = 200 * 1024 * 1024

  /// Seconds of other apps playing while the call's track hears nothing
  /// before that is reported.
  static let callSilenceLimit = 10

  /// A track this far behind the clock is caught up with silence.
  static let lagLimit: Int64 = 1600

  /// Holds the recorder's queue for [seconds], as a busy Mac can. Only the
  /// Swift check on CI uses it.
  func hold(for seconds: TimeInterval) {
    queue.async { Thread.sleep(forTimeInterval: seconds) }
  }

  private let queue = DispatchQueue(label: "com.kapybara.kapynotes.meeting", qos: .userInitiated)
  private let callControl = DispatchQueue(label: "com.kapybara.kapynotes.meeting.tap", qos: .userInitiated)
  private let onEvent: (MeetingRecorderEvent) -> Void
  private let excluded: [pid_t]

  /// [alsoExcluded] keeps more processes out of the call's track than Kapy
  /// Notes itself. Only the Swift check on CI uses it.
  init(alsoExcluded: [pid_t] = [], onEvent: @escaping (MeetingRecorderEvent) -> Void) {
    excluded = [getpid()] + alsoExcluded
    self.onEvent = onEvent
  }

  private enum Track { case call, room }

  /// The call's tap, touched only on [callControl].
  private final class CallHandle {
    var source: AnyObject?
  }

  private var folder: URL?
  private var startedAt = Date()
  /// Host time when the current piece opened: the clock its buffers' capture
  /// times are measured on.
  private var pieceStartedAt: UInt64 = 0
  private var index = 0
  /// Changes whenever a piece opens or closes.
  private var generation = 0
  private var paused = false
  private var asleep = false
  private var room: RoomSound?
  private var roomWriter: TrackWriter?
  private var callHandle: CallHandle?
  private var callWriter: TrackWriter?
  /// False once the call's sound was lost, or on an older Mac.
  private var callWanted = false
  /// The call's track has had a sample that isn't zero.
  private var callHeardSound = false
  private var callSilentFor = 0
  private var callSilentReported = false
  private var health: DispatchSourceTimer?
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []
  private var systemListeners: [(AudioObjectPropertySelector, AudioObjectPropertyListenerBlock)] = []
  private var pendingRoll: DispatchWorkItem?
  private var voices: [Track: VoiceWatch] = [:]

  // MARK: - What the channel calls

  func start(folder: URL, done: @escaping (MeetingRecorderError?) -> Void) {
    queue.async {
      guard self.folder == nil else { return done(.busy) }
      guard Self.freeBytes(at: folder) >= Self.reserveBytes else { return done(.noSpace) }
      Self.microphoneAllowed { allowed in
        self.queue.async {
          guard allowed else { return done(.microphoneRefused) }
          guard self.folder == nil else { return done(.busy) }
          self.folder = folder
          self.startedAt = Date()
          self.index = 0
          self.paused = false
          self.asleep = false
          self.callWanted = Self.hearsCalls
          self.callHeardSound = false
          self.callSilentFor = 0
          self.callSilentReported = false
          do {
            try self.openPiece()
          } catch {
            self.closePiece()
            self.folder = nil
            return done(error as? MeetingRecorderError ?? .failed("start"))
          }
          self.watch()
          self.watchVoices()
          done(nil)
        }
      }
    }
  }

  /// Off the record.
  func pause(done: @escaping () -> Void) {
    queue.async {
      if self.folder != nil, !self.paused {
        self.paused = true
        self.closePiece()
      }
      done()
    }
  }

  func resume(done: @escaping () -> Void) {
    queue.async {
      if self.folder != nil, self.paused {
        self.paused = false
        if !self.asleep { self.reopen() }
      }
      done()
    }
  }

  func stop(done: @escaping () -> Void) {
    queue.async {
      self.end()
      done()
    }
  }

  // MARK: - Pieces

  private func openPiece() throws {
    guard let folder else { return }
    index += 1
    generation += 1
    let piece = generation
    pieceStartedAt = mach_absolute_time()
    roomWriter = try TrackWriter(url: folder.appendingPathComponent(Self.name(.room, index)))
    let room = RoomSound()
    room.onBuffer = { [weak self] buffer, time in
      self?.queue.async { self?.write(buffer, at: time, to: .room, piece: piece) }
    }
    room.onChange = { [weak self] in
      self?.queue.async { self?.soundDevicesChanged(piece: piece) }
    }
    try room.start()
    self.room = room
    if callWanted, #available(macOS 14.2, *) { startCall(piece: piece) }
    onEvent(.segment(index: index, at: Date().timeIntervalSince(startedAt)))
  }

  /// Stops both sources and closes both pieces, the shorter track filled out
  /// with silence to the longer. Buffers already on their way belong to a
  /// closed piece and are dropped.
  private func closePiece() {
    generation += 1
    pendingRoll?.cancel()
    pendingRoll = nil
    room?.stop()
    room = nil
    stopCall()
    if let roomWriter, let callWriter {
      let length = max(roomWriter.framesWritten, callWriter.framesWritten)
      try? roomWriter.writeSilence(frames: length - roomWriter.framesWritten)
      try? callWriter.writeSilence(frames: length - callWriter.framesWritten)
    }
    roomWriter?.close()
    roomWriter = nil
    callWriter?.close()
    callWriter = nil
  }

  /// A new piece in place of the current one, or the end of the recording if
  /// one can't open.
  private func reopen() {
    closePiece()
    do {
      try openPiece()
    } catch {
      end(with: .failed((error as? MeetingRecorderError)?.code ?? "reopen"))
    }
  }

  private func end(with event: MeetingRecorderEvent? = nil) {
    guard folder != nil else { return }
    closePiece()
    unwatch()
    for watch in voices.values { watch.stop() }
    voices = [:]
    folder = nil
    if let event { onEvent(event) }
  }

  private static func name(_ track: Track, _ index: Int) -> String {
    (track == .call ? "call-" : "room-") + String(format: "%03ld.aac", index)
  }

  /// [time] is the host time the buffer's first sample was captured.
  private func write(_ buffer: AVAudioPCMBuffer, at time: UInt64, to track: Track, piece: Int) {
    guard piece == generation, folder != nil, !paused, !asleep,
      let writer = track == .call ? callWriter : roomWriter
    else { return }
    if track == .call, !callHeardSound, buffer.hasSound {
      callHeardSound = true
      callSilentFor = 0
      if callSilentReported {
        callSilentReported = false
        onEvent(.callSilent(false))
      }
    }
    do {
      let since = time > pieceStartedAt
        ? AVAudioTime.seconds(forHostTime: time - pieceStartedAt) : 0
      let due = Int64(since * TrackWriter.sampleRate)
      if due - writer.framesWritten > Self.lagLimit {
        try writer.writeSilence(frames: due - writer.framesWritten)
      }
      try writer.write(buffer)
      noteLevel(buffer)
      voices[track]?.feed(buffer)
    } catch {
      guard let folder else { return }
      end(with: Self.freeBytes(at: folder) < Self.reserveBytes ? .diskFull : .failed("writeFailed"))
    }
  }

  /// One watch per track, so a voice on either counts.
  private func watchVoices() {
    guard VoiceWatch.possible else { return }
    for track in [Track.call, .room] {
      voices[track] = VoiceWatch { [weak self] in
        self?.queue.async {
          guard let self, self.folder != nil, !self.paused, !self.asleep else { return }
          self.onEvent(.voice(onCall: track == .call))
        }
      }
    }
    onEvent(.voicesWatched)
  }

  private var loudest: Float = 0
  private var levelSentAt = Date.distantPast

  private func noteLevel(_ buffer: AVAudioPCMBuffer) {
    loudest = max(loudest, buffer.rms)
    let now = Date()
    guard now.timeIntervalSince(levelSentAt) >= 0.12 else { return }
    levelSentAt = now
    onEvent(.level(loudest))
    loudest = 0
  }

  // MARK: - The call's track

  @available(macOS 14.2, *)
  private func startCall(piece: Int) {
    guard let folder else { return }
    do {
      callWriter = try TrackWriter(url: folder.appendingPathComponent(Self.name(.call, index)))
    } catch {
      return loseCall()
    }
    let handle = CallHandle()
    callHandle = handle
    let excluded = self.excluded
    callControl.async { [weak self] in
      do {
        // Waits while macOS asks the person, the first time.
        let source = try CallSound(excluding: excluded)
        source.onBuffer = { buffer, time in
          self?.queue.async { self?.write(buffer, at: time, to: .call, piece: piece) }
        }
        handle.source = source
        guard source.start() else { throw MeetingRecorderError.failed("tapStart") }
      } catch {
        (handle.source as? CallSound)?.stop()
        handle.source = nil
        self?.queue.async {
          guard let self, piece == self.generation else { return }
          self.loseCall()
        }
      }
    }
  }

  /// Stops the tap after anything already asked of it, without waiting.
  private func stopCall() {
    guard let handle = callHandle else { return }
    callHandle = nil
    callControl.async {
      if #available(macOS 14.2, *) { (handle.source as? CallSound)?.stop() }
      handle.source = nil
    }
  }

  private func loseCall() {
    stopCall()
    callWriter?.close()
    callWriter?.removeIfEmpty()
    callWriter = nil
    guard callWanted else { return }
    callWanted = false
    onEvent(.callSoundLost)
  }

  private func checkCall() {
    guard callWanted, callWriter != nil, !paused, !asleep, !callHeardSound, !callSilentReported else { return }
    guard #available(macOS 14.2, *), othersPlaying() else {
      callSilentFor = 0
      return
    }
    callSilentFor += 1
    if callSilentFor >= Self.callSilenceLimit {
      callSilentReported = true
      onEvent(.callSilent(true))
    }
  }

  /// Whether any process this recording doesn't leave out is playing sound.
  @available(macOS 14.2, *)
  private func othersPlaying() -> Bool {
    CoreAudioQuery.objects(CoreAudioQuery.system, kAudioHardwarePropertyProcessObjectList).contains {
      guard CoreAudioQuery.uint32($0, kAudioProcessPropertyIsRunningOutput) == 1,
        let pid = CoreAudioQuery.pid($0)
      else { return false }
      return !excluded.contains(pid)
    }
  }

  // MARK: - Sleep, devices, the disk, quitting

  private func watch() {
    let workspace = NSWorkspace.shared.notificationCenter
    observers = [
      (
        workspace,
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) {
          [weak self] _ in
          // Synchronously, so the pieces are closed before the Mac sleeps.
          guard let self else { return }
          self.queue.sync { self.fallAsleep() }
        }
      ),
      (
        workspace,
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) {
          [weak self] _ in
          guard let self else { return }
          self.queue.async { self.wakeUp() }
        }
      ),
      (
        NotificationCenter.default,
        NotificationCenter.default.addObserver(
          forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { [weak self] _ in
          // Synchronously, so every piece is closed before the app exits.
          guard let self else { return }
          self.queue.sync { self.end() }
        }
      ),
    ]
    // Headphones in or out, and a new default microphone.
    for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice] {
      var address = AudioObjectPropertyAddress(
        mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
      let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        guard let self else { return }
        self.soundDevicesChanged(piece: self.generation)
      }
      if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener) == noErr {
        systemListeners.append((selector, listener))
      }
    }
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now() + 1, repeating: 1)
    timer.setEventHandler { [weak self] in self?.checkHealth() }
    timer.resume()
    health = timer
  }

  private func unwatch() {
    for (center, observer) in observers { center.removeObserver(observer) }
    observers = []
    for (selector, listener) in systemListeners {
      var address = AudioObjectPropertyAddress(
        mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
      AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
    }
    systemListeners = []
    health?.cancel()
    health = nil
  }

  private func checkHealth() {
    guard let folder else { return }
    if Self.freeBytes(at: folder) < Self.reserveBytes { return end(with: .diskFull) }
    checkCall()
  }

  /// Headphones in or out, a headset dropping to its call mode: the room's
  /// engine may have stopped, and the call's sound may have changed format.
  /// A new piece rebuilds both, once the system has settled.
  private func soundDevicesChanged(piece: Int) {
    guard piece == generation, folder != nil, !paused, !asleep else { return }
    pendingRoll?.cancel()
    let roll = DispatchWorkItem { [weak self] in
      guard let self, piece == self.generation, self.folder != nil, !self.paused, !self.asleep else { return }
      self.reopen()
    }
    pendingRoll = roll
    queue.asyncAfter(deadline: .now() + 0.5, execute: roll)
  }

  private func fallAsleep() {
    guard folder != nil, !asleep else { return }
    asleep = true
    if !paused { closePiece() }
  }

  private func wakeUp() {
    guard folder != nil, asleep else { return }
    asleep = false
    if !paused { reopen() }
  }

  // MARK: - Helpers

  /// From the file system each time: a URL's resource values are cached.
  static func freeBytes(at url: URL) -> Int64 {
    var stats = statfs()
    guard statfs(url.path, &stats) == 0 else { return Int64.max }
    return Int64(stats.f_bavail) * Int64(stats.f_bsize)
  }

  /// Asks for the microphone only if the person hasn't answered yet.
  private static func microphoneAllowed(_ done: @escaping (Bool) -> Void) {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized: done(true)
    case .notDetermined: AVCaptureDevice.requestAccess(for: .audio, completionHandler: done)
    default: done(false)
    }
  }
}

/// One track's piece on disk: AAC-LC, 16 kHz mono, 32 kbps, as ADTS.
///
/// Takes buffers in any format, converting each to 16 kHz mono. A Bluetooth
/// headset that drops to its call mode, or a new output device, changes the
/// format between buffers, and the converter is rebuilt for it.
final class TrackWriter {
  static let sampleRate = 16000.0
  static let bitRate: UInt32 = 32000

  let url: URL
  /// 16 kHz frames handed to the encoder so far.
  private(set) var framesWritten: Int64 = 0
  private var file: ExtAudioFileRef?
  private let clientFormat = AVAudioFormat(
    commonFormat: .pcmFormatFloat32, sampleRate: TrackWriter.sampleRate, channels: 1, interleaved: false)!
  private var converter: AVAudioConverter?

  init(url: URL) throws {
    self.url = url
    var aac = AudioStreamBasicDescription()
    aac.mSampleRate = Self.sampleRate
    aac.mFormatID = kAudioFormatMPEG4AAC
    aac.mFormatFlags = AudioFormatFlags(MPEG4ObjectID.AAC_LC.rawValue)
    aac.mFramesPerPacket = 1024
    aac.mChannelsPerFrame = 1
    var ref: ExtAudioFileRef?
    let created = ExtAudioFileCreateWithURL(
      url as CFURL, kAudioFileAAC_ADTSType, &aac, nil, AudioFileFlags.eraseFile.rawValue, &ref)
    guard created == noErr, let ref else { throw MeetingRecorderError.failed("createFile") }
    file = ref
    var client = clientFormat.streamDescription.pointee
    let set = ExtAudioFileSetProperty(
      ref, kExtAudioFileProperty_ClientDataFormat,
      UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client)
    guard set == noErr else {
      close()
      throw MeetingRecorderError.failed("clientFormat")
    }
    var encoder: AudioConverterRef?
    var size = UInt32(MemoryLayout<AudioConverterRef?>.size)
    if ExtAudioFileGetProperty(ref, kExtAudioFileProperty_AudioConverter, &size, &encoder) == noErr,
      let encoder
    {
      var bitRate = Self.bitRate
      if AudioConverterSetProperty(
        encoder, kAudioConverterEncodeBitRate, UInt32(MemoryLayout<UInt32>.size), &bitRate) == noErr
      {
        // A null configuration makes the file pick up the converter's new
        // settings.
        var config: UnsafeRawPointer?
        ExtAudioFileSetProperty(
          ref, kExtAudioFileProperty_ConverterConfig, UInt32(MemoryLayout<UnsafeRawPointer?>.size), &config)
      }
    }
  }

  func write(_ buffer: AVAudioPCMBuffer) throws {
    guard file != nil, buffer.frameLength > 0 else { return }
    if converter?.inputFormat != buffer.format {
      converter = AVAudioConverter(from: buffer.format, to: clientFormat)
      converter?.downmix = true
    }
    guard let converter else { throw MeetingRecorderError.failed("convert") }
    let frames = (Double(buffer.frameLength) * Self.sampleRate / buffer.format.sampleRate).rounded(.up)
    guard let out = AVAudioPCMBuffer(pcmFormat: clientFormat, frameCapacity: AVAudioFrameCount(frames) + 1024)
    else { throw MeetingRecorderError.failed("convert") }
    var given = false
    var error: NSError?
    let status = converter.convert(to: out, error: &error) { _, inputStatus in
      if given {
        inputStatus.pointee = .noDataNow
        return nil
      }
      given = true
      inputStatus.pointee = .haveData
      return buffer
    }
    if status == .error { throw MeetingRecorderError.failed("convert") }
    try put(out)
  }

  /// [frames] of silence, for a stretch a source gave nothing for.
  func writeSilence(frames: Int64) throws {
    var left = frames
    while left > 0 {
      let count = AVAudioFrameCount(min(left, 16000))
      guard let out = AVAudioPCMBuffer(pcmFormat: clientFormat, frameCapacity: count) else { return }
      out.frameLength = count
      memset(out.floatChannelData![0], 0, Int(count) * MemoryLayout<Float>.size)
      try put(out)
      left -= Int64(count)
    }
  }

  private func put(_ out: AVAudioPCMBuffer) throws {
    guard let file, out.frameLength > 0 else { return }
    guard ExtAudioFileWrite(file, out.frameLength, out.audioBufferList) == noErr else {
      throw MeetingRecorderError.failed("writeFailed")
    }
    framesWritten += Int64(out.frameLength)
  }

  /// Writes out what the encoder still holds and closes the file.
  func close() {
    if let file { ExtAudioFileDispose(file) }
    file = nil
  }

  /// A piece that never got a frame.
  func removeIfEmpty() {
    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    if size < 7 { try? FileManager.default.removeItem(at: url) }
  }
}

/// The room: the default microphone, through AVAudioEngine.
final class RoomSound {
  /// A copied buffer, and the host time its first sample was captured.
  var onBuffer: ((AVAudioPCMBuffer, UInt64) -> Void)?
  /// The engine stopped, or the microphone's rate changed, because the sound
  /// devices changed.
  var onChange: (() -> Void)?

  private let engine = AVAudioEngine()
  private var observer: NSObjectProtocol?
  private var device = AudioObjectID(kAudioObjectUnknown)
  private var rateListener: AudioObjectPropertyListenerBlock?

  private static var rateAddress: AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
  }

  func start() throws {
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw MeetingRecorderError.noMicrophone }
    input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, when in
      let time = when.isHostTimeValid ? when.hostTime : mach_absolute_time()
      if let copy = buffer.copied() { self?.onBuffer?(copy, time) }
    }
    observer = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
    ) { [weak self] _ in self?.onChange?() }
    // A headset dropping to its call mode changes the microphone's rate
    // without the engine always saying so.
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr {
      var rate = Self.rateAddress
      let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.onChange?() }
      if AudioObjectAddPropertyListenerBlock(device, &rate, nil, listener) == noErr { rateListener = listener }
    }
    engine.prepare()
    do {
      try engine.start()
    } catch {
      stop()
      throw MeetingRecorderError.failed("microphoneStart")
    }
  }

  func stop() {
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
    if let listener = rateListener {
      var rate = Self.rateAddress
      AudioObjectRemovePropertyListenerBlock(device, &rate, nil, listener)
    }
    rateListener = nil
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
  }
}

/// The call: every process's sound but the excluded ones, through a private
/// process tap and a private aggregate device made of nothing but the tap,
/// so neither shows in Sound settings or any other app. Made, started and
/// stopped on one queue only, the recorder's tap queue.
@available(macOS 14.2, *)
final class CallSound {
  /// A copied buffer, and the host time its first sample was captured.
  var onBuffer: ((AVAudioPCMBuffer, UInt64) -> Void)?

  private var tap = AudioObjectID(kAudioObjectUnknown)
  private var aggregate = AudioObjectID(kAudioObjectUnknown)
  private var proc: AudioDeviceIOProcID?
  private var format: AVAudioFormat?
  private var formatListener: AudioObjectPropertyListenerBlock?
  /// Buffers arrive here, off the real-time thread, so copying one is safe.
  private let ioQueue = DispatchQueue(label: "com.kapybara.kapynotes.meeting.call", qos: .userInteractive)

  init(excluding pids: [pid_t]) throws {
    let processes = pids.compactMap(CoreAudioQuery.processObject(for:))
    let description = CATapDescription(stereoGlobalTapButExcludeProcesses: processes)
    description.name = "Kapy Notes meeting"
    description.isPrivate = true
    description.muteBehavior = .unmuted
    guard AudioHardwareCreateProcessTap(description, &tap) == noErr else {
      throw MeetingRecorderError.failed("tap")
    }
    format = Self.format(of: tap)
    guard format != nil else {
      stop()
      throw MeetingRecorderError.failed("tapFormat")
    }
    let settings: [String: Any] = [
      kAudioAggregateDeviceNameKey: "Kapy Notes meeting",
      kAudioAggregateDeviceUIDKey: UUID().uuidString,
      kAudioAggregateDeviceIsPrivateKey: true,
      kAudioAggregateDeviceTapAutoStartKey: true,
      kAudioAggregateDeviceTapListKey: [
        [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
      ],
    ]
    guard AudioHardwareCreateAggregateDevice(settings as CFDictionary, &aggregate) == noErr else {
      stop()
      throw MeetingRecorderError.failed("aggregate")
    }
    let created = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, ioQueue) {
      [weak self] _, input, inputTime, _, _ in
      self?.deliver(input, at: inputTime)
    }
    guard created == noErr else {
      stop()
      throw MeetingRecorderError.failed("ioProc")
    }
    var address = Self.formatAddress
    let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
      guard let self else { return }
      self.format = Self.format(of: self.tap) ?? self.format
    }
    if AudioObjectAddPropertyListenerBlock(tap, &address, ioQueue, listener) == noErr {
      formatListener = listener
    }
  }

  func start() -> Bool {
    guard let proc else { return false }
    return AudioDeviceStart(aggregate, proc) == noErr
  }

  func stop() {
    if let proc {
      AudioDeviceStop(aggregate, proc)
      AudioDeviceDestroyIOProcID(aggregate, proc)
    }
    proc = nil
    if let listener = formatListener {
      var address = Self.formatAddress
      AudioObjectRemovePropertyListenerBlock(tap, &address, ioQueue, listener)
    }
    formatListener = nil
    if aggregate != AudioObjectID(kAudioObjectUnknown) { AudioHardwareDestroyAggregateDevice(aggregate) }
    aggregate = AudioObjectID(kAudioObjectUnknown)
    if tap != AudioObjectID(kAudioObjectUnknown) { AudioHardwareDestroyProcessTap(tap) }
    tap = AudioObjectID(kAudioObjectUnknown)
  }

  private func deliver(_ input: UnsafePointer<AudioBufferList>, at stamp: UnsafePointer<AudioTimeStamp>) {
    let time = stamp.pointee.mFlags.contains(.hostTimeValid) ? stamp.pointee.mHostTime : mach_absolute_time()
    guard let format,
      let view = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil),
      let copy = view.copied()
    else { return }
    onBuffer?(copy, time)
  }

  private static var formatAddress: AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: kAudioTapPropertyFormat,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
  }

  private static func format(of tap: AudioObjectID) -> AVAudioFormat? {
    var address = formatAddress
    var description = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &description) == noErr else {
      return nil
    }
    return AVAudioFormat(streamDescription: &description)
  }
}

/// Reading the audio server's objects.
@available(macOS 14.2, *)
enum CoreAudioQuery {
  static let system = AudioObjectID(kAudioObjectSystemObject)

  static func property(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
  }

  static func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
    var address = property(selector)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
    return ids
  }

  static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
    var address = property(selector)
    var value: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
  }

  static func pid(_ process: AudioObjectID) -> pid_t? {
    var address = property(kAudioProcessPropertyPID)
    var value: pid_t = 0
    var size = UInt32(MemoryLayout<pid_t>.size)
    return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr ? value : nil
  }

  /// A string property, which the audio server hands over retained.
  static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var address = property(selector)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr, let value else {
      return nil
    }
    let string = value.takeRetainedValue() as String
    return string.isEmpty ? nil : string
  }

  /// The audio server's object for a process, which exists once the process
  /// has used sound at all.
  static func processObject(for pid: pid_t) -> AudioObjectID? {
    var address = property(kAudioHardwarePropertyTranslatePIDToProcessObject)
    var pid = pid
    var object = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    let status = AudioObjectGetPropertyData(
      system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
    return status == noErr && object != AudioObjectID(kAudioObjectUnknown) ? object : nil
  }
}

extension AVAudioPCMBuffer {
  /// Whether any sample isn't exactly zero. A tap macOS won't let hear
  /// anything delivers exact zeros; real sound, even quiet, almost never is.
  var hasSound: Bool {
    guard let channels = floatChannelData else { return false }
    let count = vDSP_Length(frameLength) * vDSP_Length(format.isInterleaved ? format.channelCount : 1)
    for channel in 0..<(format.isInterleaved ? 1 : Int(format.channelCount)) {
      var peak: Float = 0
      vDSP_maxmgv(channels[channel], 1, &peak, count)
      if peak > 0 { return true }
    }
    return false
  }

  /// The loudest channel's root mean square, 0 for silence and about 0.7 for
  /// a full-scale tone: a microphone on an interface's second input is heard
  /// as the file, which mixes every channel down, hears it.
  var rms: Float {
    guard let channels = floatChannelData, frameLength > 0 else { return 0 }
    let count = vDSP_Length(frameLength) * vDSP_Length(format.isInterleaved ? format.channelCount : 1)
    var loudest: Float = 0
    for channel in 0..<(format.isInterleaved ? 1 : Int(format.channelCount)) {
      var value: Float = 0
      vDSP_rmsqv(channels[channel], 1, &value, count)
      loudest = max(loudest, value)
    }
    return loudest
  }

  /// A copy that owns its samples, for a buffer valid only inside a callback.
  func copied() -> AVAudioPCMBuffer? {
    guard let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameLength) else { return nil }
    copy.frameLength = frameLength
    let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: audioBufferList))
    let target = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
    for (from, to) in zip(source, target) {
      guard let data = from.mData, let into = to.mData else { continue }
      memcpy(into, data, Int(min(from.mDataByteSize, to.mDataByteSize)))
    }
    return copy
  }
}

/// Tells voices from other sound on one track with the system's own sound
/// classifier, so a fan, a keyboard or music is nobody speaking however loud
/// it is. Fed the track's buffers on the recorder's queue; classifies each
/// 1.5 s on a queue of its own. The classifier answers on its own queue, one
/// per analyser, so what an answer reads is a constant, and what it changes
/// is behind [lock]: when the sound's format changes, as when AirPods come
/// in, the old analyser can still be answering while the new one starts.
final class VoiceWatch: NSObject, SNResultsObserving {
  /// Whether this Mac has the classifier (macOS 12 and later).
  static let possible: Bool = (try? SNClassifySoundRequest(classifierIdentifier: .version1)) != nil

  /// The classifier's labels that mean someone is there, by name.
  static func isVoice(_ label: String) -> Bool {
    label.contains("speech")
      || ["conversation", "narration_monologue", "whispering", "laughter"].contains(label)
  }

  /// The classifier's labels [isVoice] takes, the same for every request.
  private static let voiceLabels: Set<String> = Set(
    ((try? SNClassifySoundRequest(classifierIdentifier: .version1))?.knownClassifications ?? [])
      .filter(isVoice))

  private let analysis = DispatchQueue(label: "com.kapybara.kapynotes.voices", qos: .utility)
  private let onVoice: () -> Void
  /// Touched on [analysis] only.
  private var analyzer: SNAudioStreamAnalyzer?
  private var format: AVAudioFormat?
  private var position: AVAudioFramePosition = 0
  /// Behind [lock]: read and written by the classifier's answers, and
  /// [stopped] by [stop] too.
  private let lock = NSLock()
  private var heardAt = Date.distantPast
  private var stopped = false

  init(onVoice: @escaping () -> Void) {
    self.onVoice = onVoice
  }

  func feed(_ buffer: AVAudioPCMBuffer) {
    guard let copy = Self.copy(buffer) else { return }
    analysis.async { self.analyze(copy) }
  }

  func stop() {
    lock.lock()
    stopped = true
    lock.unlock()
    analysis.async {
      self.letGo()
    }
  }

  /// Ends the analyser's work before it goes: its answers are all given,
  /// on its own queue, before it is let go.
  private func letGo() {
    analyzer?.completeAnalysis()
    analyzer?.removeAllRequests()
    analyzer = nil
  }

  private var isStopped: Bool {
    lock.lock()
    defer { lock.unlock() }
    return stopped
  }

  private func analyze(_ buffer: AVAudioPCMBuffer) {
    guard !isStopped else { return letGo() }
    if analyzer == nil || format != buffer.format {
      letGo()
      guard let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return }
      request.windowDuration = Self.window(for: request)
      request.overlapFactor = 0
      let made = SNAudioStreamAnalyzer(format: buffer.format)
      do {
        try made.add(request, withObserver: self)
      } catch {
        return
      }
      analyzer = made
      format = buffer.format
      position = 0
    }
    analyzer?.analyze(buffer, atAudioFramePosition: position)
    position += AVAudioFramePosition(buffer.frameLength)
  }

  /// About 1.5 s, or the nearest the classifier allows.
  private static func window(for request: SNClassifySoundRequest) -> CMTime {
    let wanted = CMTime(seconds: 1.5, preferredTimescale: 1000)
    switch request.windowDurationConstraint {
    case .enumeratedDurations(let durations):
      return durations.min { abs($0.seconds - 1.5) < abs($1.seconds - 1.5) } ?? request.windowDuration
    case .durationRange(let range):
      return CMTimeClampToRange(wanted, range: range)
    @unknown default:
      return request.windowDuration
    }
  }

  func request(_ request: SNRequest, didProduce result: SNResult) {
    guard let result = result as? SNClassificationResult,
      result.classifications.contains(where: {
        Self.voiceLabels.contains($0.identifier) && $0.confidence >= 0.5
      })
    else { return }
    let now = Date()
    lock.lock()
    let due = !stopped && now.timeIntervalSince(heardAt) >= 5
    if due { heardAt = now }
    lock.unlock()
    if due { onVoice() }
  }

  func request(_ request: SNRequest, didFailWithError error: Error) {}

  /// The buffer's own copy: the source may reuse its memory once the
  /// writer has it.
  private static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
    guard buffer.frameLength > 0,
      let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength)
    else { return nil }
    copy.frameLength = buffer.frameLength
    let from = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
    let to = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
    guard from.count == to.count else { return nil }
    for (source, target) in zip(from, to) {
      guard let data = source.mData, let into = target.mData else { return nil }
      memcpy(into, data, Int(min(source.mDataByteSize, target.mDataByteSize)))
    }
    return copy
  }
}
