import Flutter
import UIKit

/// Backs the `kapynotes/system_share` channel: "Other apps…", the share
/// sheet iOS draws, for a note's text or a file. See
/// lib/core/system_share.dart.
///
/// Answers true when the person sent it somewhere and false when they closed
/// the sheet. An iPad shows the sheet as a popover pointing at the button
/// that opened it.
final class SystemShare {
  static let channelName = "kapynotes/system_share"

  /// Held for the app's lifetime by whoever registered it, so the sheet's
  /// completion has somewhere to report to.
  private static var shared: SystemShare?

  /// The call being answered, cleared the moment it is. The sheet is modal,
  /// so only one can be open.
  private var pending: FlutterResult?

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    let handler = SystemShare()
    shared = handler
    channel.setMethodCallHandler { call, result in
      handler.handle(call, result)
    }
    return channel
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard call.method == "text" || call.method == "file" else {
      result(FlutterMethodNotImplemented)
      return
    }
    let arguments = call.arguments as? [String: Any] ?? [:]
    let item: Any
    if call.method == "text" {
      guard let text = arguments["text"] as? String else {
        result(FlutterError(code: "arguments", message: "Nothing to share.", details: nil))
        return
      }
      item = text
    } else {
      guard let path = arguments["path"] as? String else {
        result(FlutterError(code: "arguments", message: "No file to share.", details: nil))
        return
      }
      guard FileManager.default.fileExists(atPath: path) else {
        result(FlutterError(code: "missing", message: "That file is no longer there.", details: nil))
        return
      }
      item = URL(fileURLWithPath: path)
    }
    guard let place = Self.presenter() else {
      result(FlutterError(code: "no-window", message: "Nothing to present from.", details: nil))
      return
    }
    let (presenter, flutterView) = place

    // A share still waiting can't be answered any more; the sheet about to
    // open is the only one the person can see.
    finish(false)
    pending = result

    let sheet = UIActivityViewController(
      activityItems: [SharedItem(item, subject: arguments["subject"] as? String)],
      applicationActivities: nil
    )
    sheet.completionWithItemsHandler = { [weak self] _, completed, _, error in
      guard let self else { return }
      if let error {
        guard let result = self.pending else { return }
        self.pending = nil
        result(FlutterError(code: "share-failed", message: error.localizedDescription, details: nil))
        return
      }
      self.finish(completed)
    }
    if let popover = sheet.popoverPresentationController {
      // Flutter's logical pixels are the view's points, from its top left.
      if let from = arguments["from"] as? [String: Any], let rect = Self.rect(from) {
        popover.sourceView = flutterView
        popover.sourceRect = rect
      } else {
        popover.sourceView = presenter.view
        popover.sourceRect = CGRect(
          x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
        popover.permittedArrowDirections = []
      }
    }
    presenter.present(sheet, animated: true)
  }

  /// Answers the waiting call once.
  private func finish(_ shared: Bool) {
    guard let result = pending else { return }
    pending = nil
    result(shared)
  }

  private static func rect(_ from: [String: Any]) -> CGRect? {
    guard
      let x = (from["x"] as? NSNumber)?.doubleValue,
      let y = (from["y"] as? NSNumber)?.doubleValue,
      let width = (from["width"] as? NSNumber)?.doubleValue,
      let height = (from["height"] as? NSNumber)?.doubleValue
    else { return nil }
    return CGRect(x: x, y: y, width: width, height: height)
  }

  /// Whatever is on screen, so the sheet opens over a settings sheet rather
  /// than behind it, and the Flutter view the button's rect is measured in.
  private static func presenter() -> (UIViewController, UIView)? {
    let scene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
      ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    guard let root = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
    else { return nil }
    var top = root
    while let presented = top.presentedViewController {
      top = presented
    }
    return (top, root.view)
  }
}

/// The text or file URL, with a subject for the apps that take one, such as
/// Mail.
private final class SharedItem: NSObject, UIActivityItemSource {
  private let item: Any
  private let subject: String?

  init(_ item: Any, subject: String?) {
    self.item = item
    self.subject = subject
  }

  func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController)
    -> Any
  {
    item
  }

  func activityViewController(
    _ activityViewController: UIActivityViewController,
    itemForActivityType activityType: UIActivity.ActivityType?
  ) -> Any? {
    item
  }

  func activityViewController(
    _ activityViewController: UIActivityViewController,
    subjectForActivityType activityType: UIActivity.ActivityType?
  ) -> String {
    subject ?? ""
  }
}
