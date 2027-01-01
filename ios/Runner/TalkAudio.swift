import AVFoundation
import Foundation
#if os(iOS)
import Flutter
#else
import FlutterMacOS
#endif

/// A talk's sound (lib/ai/talk/channel_talk_audio.dart): the microphone at
/// 16 kHz and Kapy's voice at 24 kHz through one `AVAudioEngine` with voice
/// processing on, as a call has it, so the system takes the voice back out
/// of what the microphone hears.
///
/// Frames of 20 ms go to Dart over the event channel on the main thread. The
/// voice is scheduled on one player node; a cut-in stops it, which drops
/// whatever is scheduled, and says how much of the turn was played.
final class TalkAudio: NSObject, FlutterStreamHandler {
  private static let channelName = "kapynotes/talk_audio"
  private static let eventsName = "kapynotes/talk_audio/sound"
  private static let inRate = 16_000.0
  private static let outRate = 24_000.0
  /// 20 ms of 16-bit mono at [inRate].
  private static let frameBytes = Int(inRate) * 2 / 50

  private var sink: FlutterEventSink?
  private var channel: FlutterMethodChannel?
  private var interruptions: NSObjectProtocol?
  /// Headphones in or out, a Bluetooth route, the media services reset:
  /// each stops the engine, and an app with no sound going is put to sleep.
  private var configChanges: NSObjectProtocol?
  private var resets: NSObjectProtocol?
  private var resigns: NSObjectProtocol?
  private var engine: AVAudioEngine?
  private var player: AVAudioPlayerNode?
  /// `stop()` and deactivating the session sit on the simulator's main
  /// thread once voice processing is on. The method channel runs there, and
  /// a picture of the screen after End waits on that same thread, so close
  /// queues the slow part and returns. The channel answers only once that
  /// queue is done, back here, so a new call does not open sound the old
  /// one then switches off.
  private let teardown = DispatchQueue(label: "kapynotes.talk.teardown")
  /// How many times close has been asked. hear notes it when asked and
  /// answers false if it has changed when its turn comes, so it does not
  /// open the microphone of a call that is already over.
  private var closes = 0
  /// The connecting ring, on its own player so a cut-in of the voice leaves it.
  private var ringer: AVAudioPlayerNode?
  private var ringBuffer: AVAudioPCMBuffer?
  private var converter: AVAudioConverter?
  private var carry = Data()

  /// Frames scheduled since the player last started, and where each turn began.
  private var scheduled: AVAudioFramePosition = 0
  private var turnStarts: [Int: AVAudioFramePosition] = [:]
  private var stoppedTurn = -1

  private let voiceFormat = AVAudioFormat(
    commonFormat: .pcmFormatFloat32, sampleRate: outRate, channels: 1, interleaved: false)!
  private let heardFormat = AVAudioFormat(
    commonFormat: .pcmFormatInt16, sampleRate: inRate, channels: 1, interleaved: true)!

  static func register(with messenger: FlutterBinaryMessenger) -> TalkAudio {
    let talk = TalkAudio()
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in talk.handle(call, result) }
    talk.channel = channel
    #if os(iOS)
      TalkActivity.shared.channel = channel
    #endif
    FlutterEventChannel(name: eventsName, binaryMessenger: messenger).setStreamHandler(talk)
    return talk
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: Any]
    switch call.method {
    case "hear":
      let seen = closes
      afterTeardown { [weak self] in
        guard let self, self.closes == seen else {
          result(false)
          return
        }
        result(self.hear())
      }
    case "play":
      guard let turn = arguments?["turn"] as? Int,
        let pcm = arguments?["pcm"] as? FlutterStandardTypedData
      else { return result(nil) }
      play(turn: turn, pcm: pcm.data)
      result(nil)
    case "stop":
      result(stop(turn: arguments?["turn"] as? Int ?? -1))
    case "ring":
      ring(pcm: (arguments?["pcm"] as? FlutterStandardTypedData)?.data)
      result(nil)
    case "playing":
      result(player?.isPlaying ?? false)
    case "close":
      close(recording: (call.arguments as? [String: Any])?["recording"] as? Bool ?? false)
      afterTeardown { result(nil) }
    case "carryOn":
      result(carryOn())
    #if os(iOS)
      case "showOutside":
        let began = (arguments?["began"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970 * 1000
        TalkActivity.shared.show(
          state: arguments?["state"] as? String ?? "listening",
          began: Date(timeIntervalSince1970: began / 1000))
        result(nil)
      case "hideOutside":
        TalkActivity.shared.hide()
        result(nil)
    #endif
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// A teardown still going is waited for on its own queue, so this thread
  /// stays free for the picture after End. [answer] runs back here once that
  /// queue is done: close answers then, and hear waits its turn behind it.
  private func afterTeardown(_ answer: @escaping () -> Void) {
    teardown.async {
      DispatchQueue.main.async(execute: answer)
    }
  }

  private func hear() -> Bool {
    if engine != nil { return true }
    #if os(iOS)
      let session = AVAudioSession.sharedInstance()
      // A headset's microphone as a call uses it: \`allowBluetooth\`, renamed
      // \`allowBluetoothHFP\` in iOS 26, by its value so either SDK builds it.
      let bluetoothHeadset = AVAudioSession.CategoryOptions(rawValue: 0x4)
      do {
        try session.setCategory(
          .playAndRecord, mode: .voiceChat,
          options: [.defaultToSpeaker, bluetoothHeadset, .allowBluetoothA2DP])
        try session.setActive(true)
      } catch {
        return false
      }
      // A phone call takes the sound: the talk pauses for it. When iOS
      // gives it back after, the talk carries on by itself; otherwise one tap
      // does, or opening the app (V5).
      if interruptions == nil {
        interruptions = NotificationCenter.default.addObserver(
          forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { [weak self] note in
          guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: raw)
          else { return }
          switch type {
          case .began:
            self?.channel?.invokeMethod("pressed", arguments: "call")
          case .ended:
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
              .map(AVAudioSession.InterruptionOptions.init(rawValue:))
            if options?.contains(.shouldResume) == true {
              self?.channel?.invokeMethod("pressed", arguments: "carryOn")
            }
          @unknown default:
            break
          }
        }
      }
      if resets == nil {
        resets = NotificationCenter.default.addObserver(
          forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.rebuild() }
      }
      // Going behind the lock screen or another app: a talk whose sound
      // isn't running there would be put to sleep, so it is started again
      // first.
      if resigns == nil {
        resigns = NotificationCenter.default.addObserver(
          forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.keepRunning() }
      }
    #endif
    let engine = AVAudioEngine()
    let input = engine.inputNode
    do {
      try input.setVoiceProcessingEnabled(true)
    } catch {
      // Without it the talk still works; on speakers Kapy may hear itself.
    }
    let player = AVAudioPlayerNode()
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: voiceFormat)
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, let converter = AVAudioConverter(from: format, to: heardFormat) else {
      return false
    }
    self.converter = converter
    input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 50), format: format) {
      [weak self] buffer, _ in
      self?.heard(buffer)
    }
    do {
      try engine.start()
    } catch {
      input.removeTap(onBus: 0)
      return false
    }
    player.play()
    self.engine = engine
    self.player = player
    resumeRing()
    configChanges = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
    ) { [weak self] _ in self?.restart() }
    return true
  }

  /// The route changed under the engine (AirPods in or out) and it stopped.
  /// The microphone may now come at another rate, so its tap and converter
  /// are made again before it starts, and Kapy's voice queue starts afresh.
  private func restart() {
    guard let engine = engine, let player = player else { return }
    let input = engine.inputNode
    input.removeTap(onBus: 0)
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, let converter = AVAudioConverter(from: format, to: heardFormat) else {
      return
    }
    self.converter = converter
    carry = Data()
    input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 50), format: format) {
      [weak self] buffer, _ in
      self?.heard(buffer)
    }
    if !engine.isRunning {
      do {
        try engine.start()
      } catch {
        return
      }
    }
    player.stop()
    player.play()
    scheduled = 0
    turnStarts = [:]
    resumeRing()
  }

  /// The engine running as the app leaves the front, or started again.
  private func keepRunning() {
    guard let engine = engine, !engine.isRunning else { return }
    NSLog("KapyNotes: talk: the sound wasn't running as the app went away; starting it again")
    #if os(iOS)
      try? AVAudioSession.sharedInstance().setActive(true)
    #endif
    restart()
  }

  /// The media services reset: nothing the engine held is left. All of it
  /// is made again, the talk's sound going on to the same listener.
  private func rebuild() {
    guard engine != nil else { return }
    stopEngine()
    _ = hear()
  }

  /// After a call paused the talk: the session and the engine, which the
  /// interruption stopped, going again. False while the phone still holds
  /// the sound.
  private func carryOn() -> Bool {
    guard let engine = engine, let player = player else { return false }
    #if os(iOS)
      do {
        try AVAudioSession.sharedInstance().setActive(true)
      } catch {
        return false
      }
    #endif
    if !engine.isRunning {
      do {
        try engine.start()
      } catch {
        return false
      }
    }
    player.stop()
    player.play()
    scheduled = 0
    turnStarts = [:]
    resumeRing()
    return true
  }

  /// [buffer], as the microphone gives it, turned to 16 kHz mono and sent in
  /// 20 ms pieces.
  private func heard(_ buffer: AVAudioPCMBuffer) {
    guard let converter = converter else { return }
    let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Self.inRate / buffer.format.sampleRate) + 16
    guard let out = AVAudioPCMBuffer(pcmFormat: heardFormat, frameCapacity: capacity) else { return }
    var given = false
    var error: NSError?
    converter.convert(to: out, error: &error) { _, status in
      if given {
        status.pointee = .noDataNow
        return nil
      }
      given = true
      status.pointee = .haveData
      return buffer
    }
    guard error == nil, let samples = out.int16ChannelData else { return }
    carry.append(Data(bytes: samples[0], count: Int(out.frameLength) * 2))
    while carry.count >= Self.frameBytes {
      let frame = carry.prefix(Self.frameBytes)
      carry.removeFirst(Self.frameBytes)
      let typed = FlutterStandardTypedData(bytes: Data(frame))
      DispatchQueue.main.async { [weak self] in self?.sink?(typed) }
    }
  }

  private func play(turn: Int, pcm: Data) {
    // A player told to play while its engine is stopped, as during a phone
    // call, ends the app.
    guard turn != stoppedTurn, let player = player, engine?.isRunning == true else { return }
    guard let buffer = voiceBuffer(pcm) else { return }
    let frames = Int(buffer.frameLength)
    if !player.isPlaying && scheduled > 0 {
      // The player stops when its buffers run out, and the next sentence
      // then starts late or not at all. A short silence, not counted as
      // heard, starts it again before the voice.
      let pad = AVAudioFrameCount(Self.outRate / 8)
      if let silence = AVAudioPCMBuffer(pcmFormat: voiceFormat, frameCapacity: pad) {
        silence.frameLength = pad
        player.scheduleBuffer(silence, completionHandler: nil)
      }
    }
    if turnStarts[turn] == nil { turnStarts[turn] = scheduled }
    scheduled += AVAudioFramePosition(frames)
    player.scheduleBuffer(buffer, completionHandler: nil)
    if !player.isPlaying { player.play() }
  }

  /// Loops [pcm] on its own player until the next call with nil. A silenced
  /// phone plays nothing; the words stay. Never the voice player, so a
  /// cut-in leaves it, and it is never a turn.
  private func ring(pcm: Data?) {
    endRing()
    ringBuffer = nil
    guard let pcm, !pcm.isEmpty, !silenced(), let buffer = voiceBuffer(pcm) else { return }
    ringBuffer = buffer
    resumeRing()
  }

  private func resumeRing() {
    guard let buffer = ringBuffer, let engine = engine, engine.isRunning else { return }
    if let ringer = ringer {
      if !ringer.isPlaying {
        ringer.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
        ringer.play()
      }
      return
    }
    let node = AVAudioPlayerNode()
    engine.attach(node)
    engine.connect(node, to: engine.mainMixerNode, format: voiceFormat)
    node.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
    node.play()
    ringer = node
  }

  private func endRing() {
    ringer?.stop()
    if let ringer { engine?.detach(ringer) }
    self.ringer = nil
  }

  /// The mute switch, as far as the system will say: secondary sound should
  /// stay quiet. The words still show.
  private func silenced() -> Bool {
    #if os(iOS)
      return AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
    #else
      return false
    #endif
  }

  private func voiceBuffer(_ pcm: Data) -> AVAudioPCMBuffer? {
    let frames = pcm.count / 2
    guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: voiceFormat, frameCapacity: AVAudioFrameCount(frames))
    else { return nil }
    buffer.frameLength = AVAudioFrameCount(frames)
    let out = buffer.floatChannelData![0]
    pcm.withUnsafeBytes { raw in
      let samples = raw.bindMemory(to: Int16.self)
      for index in 0..<frames {
        out[index] = Float(Int16(littleEndian: samples[index])) / 32768
      }
    }
    return buffer
  }

  /// Stops [turn] at once and returns the milliseconds of it heard.
  private func stop(turn: Int) -> Int {
    stoppedTurn = turn
    guard let player = player, let start = turnStarts[turn] else { return 0 }
    var played: AVAudioFramePosition = 0
    if let time = player.lastRenderTime, let playerTime = player.playerTime(forNodeTime: time) {
      played = playerTime.sampleTime
    }
    player.stop()
    if engine?.isRunning == true { player.play() }
    scheduled = 0
    turnStarts = [:]
    return Int(max(0, min(played, scheduledEnd(start)) - start) * 1000 / AVAudioFramePosition(Self.outRate))
  }

  private func scheduledEnd(_ start: AVAudioFramePosition) -> AVAudioFramePosition {
    max(start, scheduled == 0 ? start : scheduled)
  }

  /// [andWait] is for a media-services reset, which makes the engine again
  /// at once. Closing does not: the slow stop is queued, so the thread that
  /// asked is free for the picture taken after End.
  private func stopEngine(andWait: Bool = true) {
    if let configChanges = configChanges { NotificationCenter.default.removeObserver(configChanges) }
    configChanges = nil
    let stopping = engine
    if let stopping {
      stopping.inputNode.removeTap(onBus: 0)
      player?.stop()
    }
    endRing()
    ringBuffer = nil
    engine = nil
    player = nil
    converter = nil
    carry = Data()
    scheduled = 0
    turnStarts = [:]
    guard let stopping else { return }
    let stop = {
      stopping.stop()
    }
    if andWait {
      stop()
    } else {
      teardown.async(execute: stop)
    }
  }

  /// With `recording`, the app still records, or plays a recording or a
  /// video, and keeps the phone's sound.
  func close(recording: Bool = false) {
    closes += 1
    stopEngine(andWait: false)
    stoppedTurn = -1
    #if os(iOS)
      TalkActivity.shared.hide()
      if let interruptions = interruptions { NotificationCenter.default.removeObserver(interruptions) }
      interruptions = nil
      if let resets = resets { NotificationCenter.default.removeObserver(resets) }
      resets = nil
      if let resigns = resigns { NotificationCenter.default.removeObserver(resigns) }
      resigns = nil
      if !recording {
        teardown.async {
          try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
      }
    #endif
  }
}
