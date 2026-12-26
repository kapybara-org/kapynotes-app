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

  /// Tells Dart, as the Share extension's `kapynotes://share` brings the
  /// running app back to the front, that a share is coming in: the page is
  /// covered until Kapy AI or the note picker is up over it.
  func opening(_ urlContexts: Set<UIOpenURLContext>) {
    let share = urlContexts.contains { $0.url.scheme == "kapynotes" && $0.url.host == "share" }
    if share { channel?.invokeMethod("opening", arguments: nil) }
  }

  /// The environment variable that tells Dart, as it starts, that shares
  /// are waiting: Kapy AI comes up first, with no note page before it.
  /// lib/core/quick_capture.dart reads it.
  static let launchVariable = "KAPYNOTES_LAUNCH"

  /// Names the launch a share's when one is waiting, as the Share extension
  /// leaves it and lib/core/share_inbox.dart takes it: a whole folder, or
  /// one a run took and never let go of, within the week it is kept. Set
  /// before Flutter starts, and a few file lookups long.
  static func nameLaunch() {
    guard
      let group = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup
      )
    else { return }
    let folder = group.appendingPathComponent(folderName, isDirectory: true)
    let manager = FileManager.default
    guard
      let entries = try? manager.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey]
      )
    else { return }
    let kept = Date().addingTimeInterval(-7 * 24 * 60 * 60)
    let waiting = entries.contains { entry in
      let name = entry.lastPathComponent
      guard !name.hasPrefix(".") || name.hasPrefix(".taking-") else { return false }
      let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
      guard values?.isDirectory == true, (values?.contentModificationDate ?? .distantPast) > kept
      else { return false }
      return manager.fileExists(atPath: entry.appendingPathComponent("share.json").path)
    }
    if waiting { setenv(launchVariable, "share", 1) }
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
