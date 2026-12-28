// Only in the Mac App Store build: the copy from our site has no App Store
// to ask for a rating on.
#if KAPY_MAC_APP_STORE

import Cocoa
import FlutterMacOS
import StoreKit

/// Backs the `kapynotes/store_update` channel in the Mac App Store's copy,
/// for the rating request alone; the Store keeps this copy up to date, so
/// there is no update page to open.
///
/// `review` asks for a rating with the App Store's own request, which the
/// system shows at most three times a year and says nothing back about.
/// `reviewable` says whether a request here could reach a real rating: only
/// in a copy the App Store installed, not one from TestFlight or Xcode.
enum StoreReview {
  static let channelName = "kapynotes/store_update"

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "reviewable":
        result(fromAppStore)
      case "review":
        review(result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    return channel
  }

  /// A copy the App Store installed carries its receipt; TestFlight's is a
  /// sandbox one, and a build from Xcode has none.
  private static var fromAppStore: Bool {
    guard let receipt = Bundle.main.appStoreReceiptURL else { return false }
    return receipt.lastPathComponent != "sandboxReceipt"
      && FileManager.default.fileExists(atPath: receipt.path)
  }

  /// The App Store's rating request, over the window in front. Answers once
  /// asked: whether it showed, the system doesn't say.
  private static func review(_ result: @escaping FlutterResult) {
    Task { @MainActor in
      let window = NSApp.keyWindow ?? NSApp.mainWindow
      if #available(macOS 13.0, *), let controller = window?.contentViewController {
        AppStore.requestReview(in: controller)
      } else {
        SKStoreReviewController.requestReview()
      }
      result(true)
    }
  }
}

#endif
