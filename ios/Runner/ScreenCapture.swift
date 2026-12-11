import Flutter
import UIKit

/// Backs the `kapynotes/screen_capture` channel on iPhone and iPad.
///
/// iOS can't leave one view out of a recording or a mirrored screen, so it
/// says whether the screen is being captured now and each time that changes
/// while a link code shows, and the code hides itself meanwhile. See
/// lib/core/screen_capture.dart.
enum ScreenCapture {
  static let channelName = "kapynotes/screen_capture"
  private static var observer: NSObjectProtocol?

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "protect" else {
        result(FlutterMethodNotImplemented)
        return
      }
      if call.arguments as? Bool == true {
        if observer == nil {
          observer = NotificationCenter.default.addObserver(
            forName: UIScreen.capturedDidChangeNotification,
            object: nil,
            queue: .main
          ) { _ in
            channel.invokeMethod("captured", arguments: captured())
          }
        }
      } else if let watching = observer {
        NotificationCenter.default.removeObserver(watching)
        observer = nil
      }
      result(captured())
    }
    return channel
  }

  private static func captured() -> Bool {
    UIApplication.shared.connectedScenes.contains { scene in
      (scene as? UIWindowScene)?.screen.isCaptured ?? false
    }
  }
}
