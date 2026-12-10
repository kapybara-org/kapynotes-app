import AVFoundation
import EventKit
import Flutter
import Foundation
import Speech

/// Backs the `kapynotes/permissions` channel: where each permission Settings
/// lists stands with iOS (lib/core/permissions.dart).
///
/// `read` answers `{microphone, speechRecognition, camera, reminders,
/// calendars}`, each
/// `allowed`, `denied`, `notAsked` or `restricted`. It only asks for the
/// current status and never shows iOS's question. The app's page in Settings,
/// where an answer is changed, is opened by `kapynotes/camera`'s
/// `openSettings`.
enum Permissions {
  static let channelName = "kapynotes/permissions"

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "read" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(current())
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
  /// Write-only access, from iOS 17, can't, so it counts as refused. Before
  /// 17 the one granted status is `authorized`.
  private static func reminders() -> String {
    let status = EKEventStore.authorizationStatus(for: .reminder)
    switch status {
    case .notDetermined: return "notAsked"
    case .restricted: return "restricted"
    case .denied: return "denied"
    default:
      if #available(iOS 17.0, *), status == .writeOnly { return "denied" }
      return "allowed"
    }
  }

  /// The same for calendars (ios/Runner/AppleCalendar.swift), which only
  /// reads them.
  static func calendars() -> String {
    let status = EKEventStore.authorizationStatus(for: .event)
    switch status {
    case .notDetermined: return "notAsked"
    case .restricted: return "restricted"
    case .denied: return "denied"
    default:
      if #available(iOS 17.0, *), status == .writeOnly { return "denied" }
      return "allowed"
    }
  }
}
