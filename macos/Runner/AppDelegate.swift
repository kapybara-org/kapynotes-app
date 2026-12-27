import AVFoundation
import Cocoa
import CoreAudio
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // Keep the lightweight app alive so its global shortcut can reopen the
    // window after the user clicks the red close button. Quit still exits.
    return false
  }

  override func applicationShouldHandleReopen(
    _ sender: NSApplication,
    hasVisibleWindows flag: Bool
  ) -> Bool {
    if !flag {
      // The spelling, substitutions and languages panels live in
      // `sender.windows` for the whole session, hidden, once anything reads
      // `NSSpellChecker.spellingPanel`. Ordering every window front would
      // bring them up beside the notes window.
      sender.windows
        .first { $0 is MainFlutterWindow }?
        .makeKeyAndOrderFront(self)
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// The App menu's About item, which the nib now points here rather than
  /// straight at `NSApplication.orderFrontStandardAboutPanel(_:)`.
  ///
  /// The standard panel opens at the ordinary window level, so with "Keep on
  /// top" switched on it would open behind the window it was asked for from,
  /// and choosing About would look like it did nothing. The pin goes first,
  /// and the panel follows once it has: see WindowPin.
  ///
  /// It lands here because the responder chain hands menu actions to
  /// `NSApplication` before the delegate, and `NSApplication` implements
  /// `orderFrontStandardAboutPanel:` itself — an override of that would never
  /// be reached. A selector only this object answers to is.
  @objc func showAboutPanel(_ sender: Any?) {
    WindowPin.release { NSApp.orderFrontStandardAboutPanel(sender) }
  }
}

// KAPY-292 film only (kapy292/film, never merged): plays the made-up
// person's lines into the microphone from inside Kapy Notes, which its call
// tap leaves out, as a voice in the room would be. Acts only once the film
// has made `kapy292-stage` in this app's temporary folder. A `<n>.say` file
// there holds an audio file's path and a gain; `<n>.began` gets the time it
// started, in ms since 1970.

enum StageHand {
  private static var engines: [AVAudioEngine] = []
  private static var timer: Timer?

  static func startIfStaged() {
    let stage = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("kapy292-stage")
    timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
      guard FileManager.default.fileExists(atPath: stage.path) else { return }
      let names = (try? FileManager.default.contentsOfDirectory(atPath: stage.path)) ?? []
      for name in names where name.hasSuffix(".say") {
        let order = stage.appendingPathComponent(name)
        let text = (try? String(contentsOf: order, encoding: .utf8)) ?? ""
        try? FileManager.default.removeItem(at: order)
        let parts = text.split(separator: "\n").map(String.init)
        guard let path = parts.first else { continue }
        let gain = Float(parts.count > 1 ? parts[1] : "1") ?? 1
        let began = play(path, gain: gain)
        try? "\(began)".write(
          to: stage.appendingPathComponent(name.replacingOccurrences(of: ".say", with: ".began")),
          atomically: true, encoding: .utf8)
      }
    }
  }

  private static func device(named name: String) -> AudioObjectID? {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size)
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids)
    for id in ids {
      var nameAddress = AudioObjectPropertyAddress(
        mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
      var value: Unmanaged<CFString>?
      var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
      if AudioObjectGetPropertyData(id, &nameAddress, 0, nil, &nameSize, &value) == noErr,
        let value, value.takeRetainedValue() as String == name
      {
        return id
      }
    }
    return nil
  }

  private static func play(_ path: String, gain: Float) -> Int {
    guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
      let id = device(named: "BlackHole 2ch")
    else { return -1 }
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: file.processingFormat)
    player.volume = gain
    do {
      try engine.outputNode.auAudioUnit.setDeviceID(id)
      try engine.start()
    } catch {
      return -1
    }
    engines.append(engine)
    player.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack) { _ in
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        engine.stop()
        engines.removeAll { $0 === engine }
      }
    }
    player.play()
    return Int(Date().timeIntervalSince1970 * 1000)
  }
}
