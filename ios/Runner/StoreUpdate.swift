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
final class StoreUpdate: NSObject, SKStoreProductViewControllerDelegate {
  static let shared = StoreUpdate()
  static let channelName = "kapynotes/store_update"

  private var pending: FlutterResult?

  func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: StoreUpdate.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "open",
        let id = (call.arguments as? [String: Any])?["id"] as? NSNumber
      else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.open(id, result)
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
