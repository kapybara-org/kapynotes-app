import Flutter
import StoreKit
import UIKit

/// Backs the `kapynotes/store_update` channel on an iPhone: `open` shows
/// Kapy Notes' App Store page over the app, with the store's own Update
/// button, and answers `closed` once the person closes it, back where they
/// were. When the page can't load (no network, the store erring, or a
/// simulator, which has no App Store), it goes away again and the answer is
/// `failed`, or `no-screen` when there was nothing to show it over, so Dart
/// opens the store's page in its own app instead.
///
/// `review` asks for a rating with the App Store's own request, which the
/// system shows at most three times a year and says nothing back about.
/// `reviewable` says whether a request here could reach a real rating: not
/// on a simulator, nor in a TestFlight build, where the request never shows.
final class StoreUpdate: NSObject, SKStoreProductViewControllerDelegate {
  static let shared = StoreUpdate()
  static let channelName = "kapynotes/store_update"

  private var pending: FlutterResult?

  func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: StoreUpdate.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "open":
        guard let id = (call.arguments as? [String: Any])?["id"] as? NSNumber else {
          result(FlutterMethodNotImplemented)
          return
        }
        self?.open(id, result)
      case "reviewable":
        result(StoreUpdate.fromAppStore)
      case "review":
        StoreUpdate.review(result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    return channel
  }

  private func open(_ id: NSNumber, _ result: @escaping FlutterResult) {
    // A second tap while the page is up: it is already there.
    guard pending == nil else {
      result("closed")
      return
    }
    guard let top = StoreUpdate.topViewController() else {
      result("no-screen")
      return
    }
    let page = SKStoreProductViewController()
    page.delegate = self
    pending = result
    top.present(page, animated: true)
    page.loadProduct(withParameters: [SKStoreProductParameterITunesItemIdentifier: id]) {
      [weak self, weak page] loaded, error in
      guard !loaded || error != nil else { return }
      NSLog("KapyNotes: the App Store page did not load: %@", String(describing: error))
      DispatchQueue.main.async {
        page?.dismiss(animated: true)
        self?.finish("failed")
      }
    }
  }

  func productViewControllerDidFinish(_ viewController: SKStoreProductViewController) {
    viewController.dismiss(animated: true)
    finish("closed")
  }

  private func finish(_ answer: String) {
    pending?(answer)
    pending = nil
  }

  /// Whether the App Store installed this copy: a TestFlight build's receipt
  /// is a sandbox one, and a simulator has no App Store at all.
  private static var fromAppStore: Bool {
    #if targetEnvironment(simulator)
      return false
    #else
      return Bundle.main.appStoreReceiptURL?.lastPathComponent != "sandboxReceipt"
    #endif
  }

  /// The App Store's rating request, over the scene in front. Answers once
  /// asked: whether it showed, the system doesn't say.
  private static func review(_ result: @escaping FlutterResult) {
    guard
      let scene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first(where: { $0.activationState == .foregroundActive })
    else {
      result(false)
      return
    }
    Task { @MainActor in
      if #available(iOS 16.0, *) {
        AppStore.requestReview(in: scene)
      } else {
        SKStoreReviewController.requestReview(in: scene)
      }
      result(true)
    }
  }

  /// Whatever is on screen, so the page opens over a sheet the app has up.
  private static func topViewController() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
      ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }
}
