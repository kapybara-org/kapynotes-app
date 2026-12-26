import AVFoundation
import Carbon
import EventKit
import FlutterMacOS
import Foundation
import Speech

/// Backs the `kapynotes/permissions` channel: where each permission Settings
/// lists stands with macOS (lib/core/permissions.dart).
///
/// `read` answers `{microphone, speechRecognition, camera, reminders,
/// calendars, appleNotes}`, each `allowed`, `denied`, `notAsked` or `restricted`. It
/// only asks for the current status and never shows macOS's question. The
/// pages that change an answer are opened from Dart.
///
/// Notes is the odd one: it is automation, which macOS only reports while
/// Notes is running, and then without asking. With Notes closed there is
/// nothing to read, so it answers `notAsked`.
enum Permissions {
  static let channelName = "kapynotes/permissions"
  private static let notesBundleId = "com.apple.Notes"

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "read" else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let answer = current()
        DispatchQueue.main.async { result(answer) }
      }
    }
    return channel
  }

  private static func current() -> [String: String] {
    [
      "microphone": capture(.audio),
      "speechRecognition": speech(),
      "camera": capture(.video),
      "reminders": reminders(),
      "calendars": calendars(),
      "appleNotes": notes(),
    ]
  }

  private static func capture(_ media: AVMediaType) -> String {
    switch AVCaptureDevice.authorizationStatus(for: media) {
    case .authorized: return "allowed"
    case .denied: return "denied"
    case .restricted: return "restricted"
    case .notDetermined: return "notAsked"
    @unknown default: return "notAsked"
    }
  }

  private static func speech() -> String {
    switch SFSpeechRecognizer.authorizationStatus() {
    case .authorized: return "allowed"
    case .denied: return "denied"
    case .restricted: return "restricted"
    case .notDetermined: return "notAsked"
    @unknown default: return "notAsked"
    }
  }

  /// Full access reads reminders, which is all the app uses them for.
  /// Write-only access, from macOS 14, can't, so it counts as refused.
  /// Before 14 the one granted status is `authorized`.
  private static func reminders() -> String {
    let status = EKEventStore.authorizationStatus(for: .reminder)
    switch status {
    case .notDetermined: return "notAsked"
    case .restricted: return "restricted"
    case .denied: return "denied"
    default:
      if #available(macOS 14.0, *), status == .writeOnly { return "denied" }
      return "allowed"
    }
  }

  /// Full access reads events, which is all the calendar uses them for, as
  /// with reminders. Also what the `kapynotes/calendar` channel answers.
  static func calendars() -> String {
    let status = EKEventStore.authorizationStatus(for: .event)
    switch status {
    case .notDetermined: return "notAsked"
    case .restricted: return "restricted"
    case .denied: return "denied"
    default:
      if #available(macOS 14.0, *), status == .writeOnly { return "denied" }
      return "allowed"
    }
  }

  /// Asks macOS whether Kapy Notes may control Notes without letting it ask
  /// the person. Anything but a yes or a no (Notes not running, or consent
  /// not yet asked) is the question still to come.
  private static func notes() -> String {
    let target = NSAppleEventDescriptor(bundleIdentifier: notesBundleId)
    let status = AEDeterminePermissionToAutomateTarget(
      target.aeDesc, AEEventClass(typeWildCard), AEEventID(typeWildCard), false)
    switch status {
    case OSStatus(noErr): return "allowed"
    case OSStatus(errAEEventNotPermitted): return "denied"
    default: return "notAsked"
    }
  }
}
