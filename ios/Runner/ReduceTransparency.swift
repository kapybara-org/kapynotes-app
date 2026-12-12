import Flutter
import UIKit

/// Backs the `kapynotes/transparency` channel: whether Reduce Transparency is
/// on in Settings › Accessibility › Display & Text Size.
///
/// Flutter reports Increase Contrast but not this, so Dart asks here once and
/// is told each time it changes, and the phone bar's glass turns solid.
enum ReduceTransparency {
  static let channelName = "kapynotes/transparency"

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "reduceTransparency" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(UIAccessibility.isReduceTransparencyEnabled)
    }
    NotificationCenter.default.addObserver(
      forName: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
      object: nil,
      queue: .main
    ) { _ in
      channel.invokeMethod("changed", arguments: UIAccessibility.isReduceTransparencyEnabled)
    }
    return channel
  }
}
