import AVFoundation
import AppKit
import CoreAudio
import Foundation

/// What a meeting recording reports, on the recorder's own queue.
enum MeetingRecorderEvent {
  /// Both tracks began piece [index], [at] seconds after the start.
  case segment(index: Int, at: TimeInterval)
  /// The call's track stopped for good: refused by the person, or lost.
  case callSoundLost(refused: Bool)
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
/// starts, so nothing asks before a recording does.
///
/// Each track is written in pieces, `call-001.aac` and `room-001.aac` and
/// on, as ADTS: every AAC frame carries its own header, so a quit, a crash
/// or a full disk leaves a piece readable up to its last whole frame, and
/// lib/meetings/meeting_folder.dart joins them. A new piece starts at every
/// resume, wake and change of sound device. Off the record, asleep and
/// stopped, both sources are stopped outright: nothing is captured, not
/// captured and thrown away.
///
/// Everything happens on [queue]; the sources' buffers are copied and sent
/// there, tagged with the piece they belong to, and any from a piece already
/// closed are dropped.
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

  /// How long the call's track may go without a buffer. A tap delivers
  /// silence while nothing plays, so a gap this long means it stopped, or,
  /// at the start, that the person refused it.
  static let callSilenceLimit: TimeInterval = 3

  private let queue = DispatchQueue(label: "com.kapybara.kapynotes.meeting", qos: .userInitiated)
  private let onEvent: (MeetingRecorderEvent) -> Void
  private let alsoExcluded: [pid_t]

  /// [alsoExcluded] keeps more processes out of the call's track than Kapy
  /// Notes itself. Only the Swift check on CI uses it.
  init(alsoExcluded: [pid_t] = [], onEvent: @escaping (MeetingRecorderEvent) -> Void) {
    self.alsoExcluded = alsoExcluded
    self.onEvent = onEvent
  }

  private enum Track { case call, room }

  private var folder: URL?
  private var startedAt = Date()
  private var index = 0
  /// Changes whenever a piece opens or closes.
  private var generation = 0
  private var paused = false
  private var asleep = false
  private var room: RoomSound?
  private var roomWriter: TrackWriter?
  private var callSource: AnyObject?
  private var callWriter: TrackWriter?
  /// False once the call's sound was refused or lost, or on an older Mac.
  private var callWanted = false
  private var callEverHeard = false
  private var callRetried = false
  /// When the call's track last had a buffer, or its source last started.
  /// Nil while macOS may be asking the person.
  private var callLastHeard: Date?
  private var health: DispatchSourceTimer?
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []
  private var outputListener: AudioObjectPropertyListenerBlock?
  private var pendingRoll: DispatchWorkItem?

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
          self.callEverHeard = false
          self.callRetried = false
          do {
            try self.openPiece()
          } catch {
            self.closePiece()
            self.folder = nil
            return done(error as? MeetingRecorderError ?? .failed("start"))
          }
          self.watch()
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
    roomWriter = try TrackWriter(url: folder.appendingPathComponent(Self.name(.room, index)))
    let room = RoomSound()
    room.onBuffer = { [weak self] buffer in
      self?.queue.async { self?.write(buffer, to: .room, piece: piece) }
    }
    room.onChange = { [weak self] in
      self?.queue.async { self?.soundDevicesChanged(piece: piece) }
    }
    try room.start()
    self.room = room
    if callWanted, #available(macOS 14.2, *) { startCall(piece: piece) }
    onEvent(.segment(index: index, at: Date().timeIntervalSince(startedAt)))
  }

  /// Stops both sources and closes both pieces. Buffers already on their way
  /// belong to a closed piece and are dropped.
  private func closePiece() {
    generation += 1
    pendingRoll?.cancel()
    pendingRoll = nil
    room?.stop()
    room = nil
    stopCall()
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
    folder = nil
    if let event { onEvent(event) }
  }

  private static func name(_ track: Track, _ index: Int) -> String {
    (track == .call ? "call-" : "room-") + String(format: "%03ld.aac", index)
  }

  private func write(_ buffer: AVAudioPCMBuffer, to track: Track, piece: Int) {
    guard piece == generation, folder != nil, !paused, !asleep else { return }
    if track == .call {
      callLastHeard = Date()
      callEverHeard = true
      callRetried = false
    }
    do {
      try (track == .call ? callWriter : roomWriter)?.write(buffer)
    } catch {
      guard let folder else { return }
      end(with: Self.freeBytes(at: folder) < Self.reserveBytes ? .diskFull : .failed("writeFailed"))
    }
  }

  // MARK: - The call's track

  @available(macOS 14.2, *)
  private func startCall(piece: Int) {
    guard let folder else { return }
    do {
      callWriter = try TrackWriter(url: folder.appendingPathComponent(Self.name(.call, index)))
      let source = try CallSound(excluding: [getpid()] + alsoExcluded)
      source.onBuffer = { [weak self] buffer in
        self?.queue.async { self?.write(buffer, to: .call, piece: piece) }
      }
      callSource = source
      callLastHeard = nil
      // The first start waits while macOS asks the person, so it can't hold
      // this queue.
      DispatchQueue.global(qos: .userInitiated).async {
        let started = source.start()
        self.queue.async {
          guard piece == self.generation else { return }
          if started {
            self.callLastHeard = Date()
          } else {
            self.loseCall(refused: false)
          }
        }
      }
    } catch {
      loseCall(refused: false)
    }
  }

  private func stopCall() {
    if #available(macOS 14.2, *) { (callSource as? CallSound)?.stop() }
    callSource = nil
    callLastHeard = nil
  }

  private func loseCall(refused: Bool) {
    stopCall()
    callWriter?.close()
    callWriter?.removeIfEmpty()
    callWriter = nil
    guard callWanted else { return }
    callWanted = false
    onEvent(.callSoundLost(refused: refused))
  }

  /// A call track gone quiet: never heard at all is a refusal; heard and then
  /// lost is tried once more in a new piece, then given up.
  private func checkCall() {
    guard callWanted, callSource != nil, !paused, !asleep, let last = callLastHeard,
      Date().timeIntervalSince(last) > Self.callSilenceLimit
    else { return }
    if !callEverHeard {
      loseCall(refused: true)
    } else if !callRetried {
      callRetried = true
      reopen()
    } else {
      loseCall(refused: false)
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
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
      guard let self else { return }
      self.soundDevicesChanged(piece: self.generation)
    }
    if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener) == noErr {
      outputListener = listener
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
    if let listener = outputListener {
      var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
      AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
    }
    outputListener = nil
    health?.cancel()
    health = nil
  }

  private func checkHealth() {
    guard let folder else { return }
    if Self.freeBytes(at: folder) < Self.reserveBytes { return end(with: .diskFull) }
    checkCall()
  }

  /// Headphones in or out, a headset taking over: the room's engine has
  /// stopped, and the call's sound may have changed format. A new piece
  /// rebuilds both, once the system has settled.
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

  static func freeBytes(at url: URL) -> Int64 {
    let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey])
    return Int64(values?.volumeAvailableCapacity ?? Int.max)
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
        var config: CFArray?
        ExtAudioFileSetProperty(
          ref, kExtAudioFileProperty_ConverterConfig, UInt32(MemoryLayout<CFArray?>.size), &config)
      }
    }
  }

  func write(_ buffer: AVAudioPCMBuffer) throws {
    guard let file, buffer.frameLength > 0 else { return }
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
    guard out.frameLength > 0 else { return }
    guard ExtAudioFileWrite(file, out.frameLength, out.audioBufferList) == noErr else {
      throw MeetingRecorderError.failed("writeFailed")
    }
  }

  /// Writes out what the encoder still holds and closes the file.
  func close() {
    if let file { ExtAudioFileDispose(file) }
    file = nil
  }

  /// A piece that never got a frame, as when the call's sound was refused.
  func removeIfEmpty() {
    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    if size < 7 { try? FileManager.default.removeItem(at: url) }
  }
}

/// The room: the default microphone, through AVAudioEngine.
final class RoomSound {
  var onBuffer: ((AVAudioPCMBuffer) -> Void)?
  /// The engine stopped because the sound devices changed.
  var onChange: (() -> Void)?

  private let engine = AVAudioEngine()
  private var observer: NSObjectProtocol?

  func start() throws {
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw MeetingRecorderError.noMicrophone }
    input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
      if let copy = buffer.copied() { self?.onBuffer?(copy) }
    }
    observer = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
    ) { [weak self] _ in self?.onChange?() }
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
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
  }
}

/// The call: every process's sound but the excluded ones, through a private
/// process tap and a private aggregate device made of nothing but the tap,
/// so neither shows in Sound settings or any other app.
@available(macOS 14.2, *)
final class CallSound {
  var onBuffer: ((AVAudioPCMBuffer) -> Void)?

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
      [weak self] _, input, _, _, _ in
      self?.deliver(input)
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

  /// Waits while macOS asks the person, the first time. Answers whether the
  /// device started; a refusal starts it too, and then delivers nothing.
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

  private func deliver(_ input: UnsafePointer<AudioBufferList>) {
    guard let format,
      let view = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil),
      let copy = view.copied()
    else { return }
    onBuffer?(copy)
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
