import Cocoa
import FlutterMacOS

/// Backs the `kapynotes/system_share` channel: "Other apps…", the Mac's own
/// share picker, for a note's text or a file. See lib/core/system_share.dart.
///
/// `NSSharingServicePicker` lists Messages, Mail, AirDrop and whatever else
/// the person has, and opens beside the button that asked. Answers true once
/// the service they picked says it shared, and false when the picker closed
/// with nothing chosen or the service was cancelled.
final class SystemShare: NSObject, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
  static let channelName = "kapynotes/system_share"

  /// Held for the app's lifetime by whoever registered it: the picker's and
  /// the service's delegates are weak.
  private static var shared: SystemShare?

  /// The Flutter view, whose top left the button's rect is measured from.
  private weak var view: NSView?

  /// The call being answered, cleared the moment it is.
  private var pending: FlutterResult?

  /// Kept while it is on screen, and the subject for the service it hands to.
  private var picker: NSSharingServicePicker?
  private var subject: String?

  static func register(with messenger: FlutterBinaryMessenger, view: NSView) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    let handler = SystemShare()
    handler.view = view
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
    guard let view, view.window != nil else {
      result(FlutterError(code: "no-window", message: "Nothing to show the picker from.", details: nil))
      return
    }

    // A share still waiting can't be answered any more; the picker about to
    // open is the only one the person can see.
    finish(false)
    pending = result
    subject = arguments["subject"] as? String

    let picker = NSSharingServicePicker(items: [item])
    picker.delegate = self
    self.picker = picker
    // Below the button, whichever way up the view counts.
    picker.show(
      relativeTo: rect(arguments["from"] as? [String: Any], in: view),
      of: view,
      preferredEdge: view.isFlipped ? .maxY : .minY
    )
  }

  /// Flutter's rect, in logical pixels from the view's top left, in the
  /// view's own coordinates: logical pixels are points on a Mac, and an
  /// unflipped view counts up from its bottom. The middle of the view when
  /// the caller gave none.
  private func rect(_ from: [String: Any]?, in view: NSView) -> NSRect {
    let bounds = view.bounds
    guard
      let x = (from?["x"] as? NSNumber)?.doubleValue,
      let y = (from?["y"] as? NSNumber)?.doubleValue,
      let width = (from?["width"] as? NSNumber)?.doubleValue,
      let height = (from?["height"] as? NSNumber)?.doubleValue
    else {
      return NSRect(x: bounds.midX, y: bounds.midY, width: 1, height: 1)
    }
    let top = view.isFlipped ? y : bounds.height - y - height
    return NSRect(x: x, y: top, width: max(width, 1), height: max(height, 1))
  }

  /// Answers the waiting call once.
  private func finish(_ shared: Bool) {
    picker = nil
    guard let result = pending else { return }
    pending = nil
    result(shared)
  }

  func sharingServicePicker(
    _ sharingServicePicker: NSSharingServicePicker,
    delegateFor sharingService: NSSharingService
  ) -> NSSharingServiceDelegate? {
    self
  }

  /// Nil when the picker closed with nothing chosen.
  func sharingServicePicker(
    _ sharingServicePicker: NSSharingServicePicker,
    didChoose service: NSSharingService?
  ) {
    guard let service else {
      finish(false)
      return
    }
    picker = nil
    if let subject {
      service.subject = subject
    }
  }

  func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
    finish(true)
  }

  func sharingService(
    _ sharingService: NSSharingService,
    didFailToShareItems items: [Any],
    error: Error
  ) {
    let error = error as NSError
    if error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError {
      finish(false)
      return
    }
    picker = nil
    guard let result = pending else { return }
    pending = nil
    result(FlutterError(code: "share-failed", message: error.localizedDescription, details: nil))
  }
}
