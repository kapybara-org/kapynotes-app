import Flutter
import UIKit

/// The app's half of the widgets.
///
/// A widget opens `kapynotes://write`, `kapynotes://dictate`,
/// `kapynotes://capture` or `kapynotes://call`, a recording's Live Activity
/// `kapynotes://recording`, the Share extension `kapynotes://share`, and a
/// shortcut `kapynotes://new-note`, `kapynotes://new-voice-note`,
/// `kapynotes://new-task` or `kapynotes://take-photo`. UIKit hands that to
/// the scene, the scene parks it here, and Dart collects it once storage has
/// loaded. It is a single string because a single string is all a widget has
/// to say: not what to write, only which way the user arrived meaning to.
final class QuickCapture {
  static let shared = QuickCapture()

  /// The scheme every widget, control and Lock Screen button opens on.
  private static let scheme = "kapynotes"

  /// Each host a widget can arrive on, and the `LaunchIntent` name Dart knows
  /// it by — see the enum in lib/core/quick_capture.dart. `write` is
  /// `continueWriting` because that is what it does, and because it was named
  /// before there was anything else to tell it apart from.
  private static let launchNames = [
    "write": "continueWriting",
    "dictate": "dictate",
    "capture": "capture",
    "call": "call",
    "new-note": "newNote",
    "new-voice-note": "newVoiceNote",
    "new-task": "newTask",
    "take-photo": "takePhoto",
    "recording": "recording",
    "share": "share",
  ]

  private static let channelName = "kapynotes/quick_capture"

  private var pendingLaunch: String?
  private var pendingToken: String?
  private var channel: FlutterMethodChannel?

  private init() {}

  /// Notes that this launch, or this return to the foreground, came through a
  /// widget. Anything else in the set is left for the plugins that `super`
  /// goes on to offer it to. A warm arrival is pushed, so Dart can act before
  /// the next resume asks; a cold one is only parked, because Dart collects
  /// it as it starts.
  func absorb(_ urlContexts: Set<UIOpenURLContext>, push: Bool = false) {
    guard let name = urlContexts.lazy.compactMap({ Self.launchName(of: $0.url) }).first
    else { return }
    park(name, push: push)
  }

  /// Parks [name] for Dart, and pushes it when the channel is already up.
  /// A push before the channel exists is a no-op: the name stays parked, and
  /// the ask that names no token takes it.
  func park(_ name: String, push: Bool) {
    let token = UUID().uuidString
    pendingLaunch = name
    pendingToken = token
    if push {
      channel?.invokeMethod("lateIntent", arguments: token)
    }
  }

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "launchIntent" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(self?.take(token: call.arguments as? String))
    }
  }

  /// Answers once. A token collects only the tap it names, and leaves a
  /// different tap parked. With none, whatever is parked is taken, so a
  /// second launch from the icon cannot inherit the first one's reason for
  /// being open, and a Capture the app has already acted on cannot open the
  /// picker a second time when it next resumes.
  private func take(token: String?) -> String? {
    if let token, token != pendingToken { return nil }
    defer {
      pendingLaunch = nil
      pendingToken = nil
    }
    return pendingLaunch
  }

  private static func launchName(of url: URL) -> String? {
    guard url.scheme == scheme, let host = url.host else { return nil }
    return launchNames[host]
  }
}
