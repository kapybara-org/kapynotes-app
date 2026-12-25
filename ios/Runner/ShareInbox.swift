import Flutter
import Foundation

/// Backs the `kapynotes/share` channel on an iPhone or iPad: where the Share
/// extension (ios/ShareExtension) leaves what other apps shared, for
/// lib/core/share_inbox.dart to take, and word that something new is there.
///
/// The folder is in the App Group the app and the extension share. The
/// extension writes each share as `.tmp-<id>`, renamed to `<id>` once its
/// files and share.json are whole, and then posts a Darwin notification,
/// which this passes on as `arrived` while the app is running.
final class ShareInbox {
  static let shared = ShareInbox()
  static let channelName = "kapynotes/share"
  static let appGroup = "group.com.kapybara.kapynotes"
  static let folderName = "share_inbox"
  static let arrivedNotification = "com.kapybara.kapynotes.shared"

  private var channel: FlutterMethodChannel?

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "inbox": result(Self.folder()?.path)
      default: result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
    let observer = Unmanaged.passUnretained(self).toOpaque()
    CFNotificationCenterAddObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      observer,
      { _, observer, _, _, _ in
        guard let observer else { return }
        let inbox = Unmanaged<ShareInbox>.fromOpaque(observer).takeUnretainedValue()
        DispatchQueue.main.async { inbox.channel?.invokeMethod("arrived", arguments: nil) }
      },
      Self.arrivedNotification as CFString,
      nil,
      .deliverImmediately
    )
  }

  /// The inbox, made if it isn't there yet, or nil where the App Group
  /// isn't open to the app, as in a build signed without it.
  static func folder() -> URL? {
    guard
      let group = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup
      )
    else { return nil }
    let folder = group.appendingPathComponent(folderName, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }
}
