import AppKit
import FlutterMacOS

/// Backs the `kapynotes/one_copy` channel (lib/core/one_copy.dart): brings
/// forward the other copy of Kapy Notes that has the notes open, when this
/// one finds their lock taken.
///
/// The other copy is found by our bundle id, which the Mac App Store's copy
/// and the one from our site share, and opened again where it is, which
/// activates it and shows its window as a click on its Dock icon would.
enum OneCopy {
  static let channelName = "kapynotes/one_copy"

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "showOther" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(showOther())
    }
    return channel
  }

  private static func showOther() -> Bool {
    let me = ProcessInfo.processInfo.processIdentifier
    guard let id = Bundle.main.bundleIdentifier,
      let other = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        .first(where: { $0.processIdentifier != me && !$0.isTerminated }),
      let url = other.bundleURL
    else { return false }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    return true
  }
}
