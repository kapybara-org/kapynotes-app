import AppKit
import FlutterMacOS

/// Backs the `kapynotes/transparency` channel: whether Reduce transparency is
/// on in System Settings › Accessibility › Display.
///
/// Flutter's macOS embedder never reports it, so Dart asks here once and is
/// told each time it changes, and the window's glass turns solid.
enum ReduceTransparency {
  static let channelName = "kapynotes/transparency"

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "reduceTransparency" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(current())
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
      object: nil,
      queue: .main
    ) { _ in
      channel.invokeMethod("changed", arguments: current())
    }
    return channel
  }

  private static func current() -> Bool {
    NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
  }
}
