import AppKit
import FlutterMacOS

/// Backs the `kapynotes/screen_capture` channel on a Mac: while a link code
/// shows, the window's sharingType is none, which keeps it out of screenshots
/// and screen sharing that honour it. Newer capture APIs may not, so nothing
/// relies on it. See lib/core/screen_capture.dart.
enum ScreenCapture {
  static let channelName = "kapynotes/screen_capture"

  static func register(
    with messenger: FlutterBinaryMessenger,
    window: NSWindow
  ) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak window] call, result in
      guard call.method == "protect" else {
        result(FlutterMethodNotImplemented)
        return
      }
      window?.sharingType = call.arguments as? Bool == true ? .none : .readOnly
      result(false)
    }
    return channel
  }
}
