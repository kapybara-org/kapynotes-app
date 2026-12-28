import AVFoundation
import AppKit
import FlutterMacOS
import Foundation

/// Backs lib/meetings/mac_meeting_audio.dart: the `kapynotes/meeting_audio`
/// channel and its two event channels, one for a recording's events and one
/// for calls starting and ending.
///
/// Registering costs three handlers. The recorder exists from the first
/// `start`, and the call watcher only while Dart listens for calls.
enum MeetingAudio {
  static let channelName = "kapynotes/meeting_audio"
  static let eventsName = "kapynotes/meeting_audio/events"
  static let callsName = "kapynotes/meeting_audio/calls"

  fileprivate static let events = MeetingEvents()
  fileprivate static let calls = MeetingCalls()
  private static var recorder: MeetingRecorder?

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    FlutterEventChannel(name: eventsName, binaryMessenger: messenger).setStreamHandler(events)
    FlutterEventChannel(name: callsName, binaryMessenger: messenger).setStreamHandler(calls)
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let reply: (Any?) -> Void = { value in DispatchQueue.main.async { result(value) } }
      switch call.method {
      case "hearing":
        result(MeetingRecorder.hearsCalls ? "callAndRoom" : "roomOnly")
      case "start":
        guard let folder = (call.arguments as? [String: Any])?["folder"] as? String else {
          return result(FlutterError(code: "badArguments", message: nil, details: nil))
        }
        live().start(folder: URL(fileURLWithPath: folder, isDirectory: true)) { error in
          reply(error.map { FlutterError(code: $0.code, message: nil, details: nil) })
        }
      case "microphoneRefused":
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        result(status == .denied || status == .restricted)
      case "pause": live().pause { reply(nil) }
      case "resume": live().resume { reply(nil) }
      case "stop": live().stop { reply(nil) }
      case "appIcon":
        guard let id = (call.arguments as? [String: Any])?["bundleId"] as? String, !id.isEmpty,
          let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        else { return result(nil) }
        result(iconPNG(of: app).map { FlutterStandardTypedData(bytes: $0) })
      default: result(FlutterMethodNotImplemented)
      }
    }
    return channel
  }

  /// [app]'s icon drawn at 64 pixels square, as PNG: what Settings › Meetings
  /// shows beside its name.
  private static func iconPNG(of app: URL, side: Int = 64) -> Data? {
    let icon = NSWorkspace.shared.icon(forFile: app.path)
    guard
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0),
      let context = NSGraphicsContext(bitmapImageRep: bitmap)
    else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    icon.draw(
      in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy,
      fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])
  }

  private static func live() -> MeetingRecorder {
    if let recorder { return recorder }
    let made = MeetingRecorder { event in
      let message: [String: Any]
      switch event {
      case .segment(let index, let at):
        message = ["type": "segment", "index": index, "atMs": Int((at * 1000).rounded())]
      case .callSoundLost:
        message = ["type": "callSoundLost"]
      case .callSilent(let silent):
        message = ["type": "callSilent", "silent": silent]
      case .level(let level):
        message = ["type": "level", "value": Double(level)]
      case .voicesWatched:
        message = ["type": "voicesWatched"]
      case .voice(let onCall):
        message = ["type": "voice", "track": onCall ? "call" : "room"]
      case .diskFull:
        message = ["type": "diskFull"]
      case .failed(let code):
        message = ["type": "failed", "code": code]
      }
      DispatchQueue.main.async { events.send(message) }
    }
    recorder = made
    return made
  }
}

/// A recording's events. Dart listens before it calls `start`, and messages
/// on one messenger arrive in order, so none is missed.
private final class MeetingEvents: NSObject, FlutterStreamHandler {
  private var sink: FlutterEventSink?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    sink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  func send(_ event: [String: Any]) {
    sink?(event)
  }
}

/// Apps starting and stopping using the microphone or playing sound,
/// watched only while Dart listens. On a Mac
/// before 14.2 the stream stays empty.
private final class MeetingCalls: NSObject, FlutterStreamHandler {
  private var watcher: AnyObject?
  private var sink: FlutterEventSink?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    guard #available(macOS 14.2, *) else { return nil }
    sink = events
    let watcher = CallWatcher { [weak self] change in
      let message: [String: Any]
      switch change {
      case .started(let user):
        message = ["type": "started", "pid": Int(user.pid), "bundleId": user.bundleId, "name": user.name]
      case .ended(let user):
        message = ["type": "ended", "pid": Int(user.pid), "bundleId": user.bundleId, "name": user.name]
      case .playing(let user, let playing, let onItsMicrophoneOnly):
        message = [
          "type": "playing", "pid": Int(user.pid), "bundleId": user.bundleId, "name": user.name,
          "playing": playing, "onItsMicrophoneOnly": onItsMicrophoneOnly,
        ]
      }
      DispatchQueue.main.async { self?.sink?(message) }
    }
    watcher.start()
    self.watcher = watcher
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    if #available(macOS 14.2, *) { (watcher as? CallWatcher)?.stop() }
    watcher = nil
    sink = nil
    return nil
  }
}
