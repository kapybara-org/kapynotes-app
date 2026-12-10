import BackgroundTasks
import Flutter
import UIKit
import UserNotifications

/// Backs the "kapynotes/noise_background" channel: Remove noise carrying on
/// while the app is out of sight (lib/audio/noise_background.dart). The
/// cleaning runs in Dart; this only asks iOS for the time.
///
/// Every run holds a background task, for the time iOS gives an app that
/// leaves mid-run, and takes another each time the app leaves again. A run
/// somebody started just now also asks for a continued processing task on
/// iOS 26 and later, which the system shows with its own progress and lets
/// run on. When iOS takes the time back, the app is suspended mid-run and the
/// run goes on when it comes back; if iOS ends the app instead, the next
/// launch carries on from the pieces it finished. A run that ends out of sight
/// says so in a notification, where the person already allows them.
enum NoiseBackground {
  static let channelName = "kapynotes/noise_background"
  private static var runs: [String: Run] = [:]
  private static var leaving: NSObjectProtocol?

  private final class Run {
    let name: String
    var percent = 0
    var background = UIBackgroundTaskIdentifier.invalid
    /// The continued processing task's identifier, once it was submitted.
    var identifier: String?
    /// A BGContinuedProcessingTask, once the system started it.
    var task: BGTask?

    init(name: String) {
      self.name = name
    }
  }

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      guard let hash = args["hash"] as? String else { return result(nil) }
      switch call.method {
      case "begin":
        begin(hash: hash, name: args["name"] as? String ?? "", asked: args["asked"] as? Bool ?? false)
      case "progress":
        progress(hash: hash, percent: args["percent"] as? Int ?? 0)
      case "end":
        end(hash: hash, removed: args["removed"] as? Bool ?? false)
        if args["notify"] as? Bool == true { tell(name: args["name"] as? String ?? "") }
      default:
        return result(FlutterMethodNotImplemented)
      }
      result(nil)
    }
    leaving = NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { _ in
      for run in runs.values where run.background == .invalid { hold(run) }
    }
    return channel
  }

  private static func begin(hash: String, name: String, asked: Bool) {
    if runs[hash] != nil { return }
    let run = Run(name: name)
    runs[hash] = run
    hold(run)
    if asked, #available(iOS 26.0, *) { submit(run, hash: hash) }
  }

  private static func hold(_ run: Run) {
    var held = UIBackgroundTaskIdentifier.invalid
    held = UIApplication.shared.beginBackgroundTask(withName: "Remove noise") {
      UIApplication.shared.endBackgroundTask(held)
      if run.background == held { run.background = .invalid }
    }
    run.background = held
  }

  @available(iOS 26.0, *)
  private static func submit(_ run: Run, hash: String) {
    guard let bundle = Bundle.main.bundleIdentifier else { return }
    let identifier = "\(bundle).noise.\(UUID().uuidString)"
    let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
      guard let task = task as? BGContinuedProcessingTask, let run = runs[hash], run.identifier == identifier
      else {
        // The run ended before the system started its task.
        task.setTaskCompleted(success: true)
        return
      }
      NSLog("KapyNotes: noise removal goes on as continued processing")
      run.task = task
      task.progress.totalUnitCount = 100
      task.progress.completedUnitCount = Int64(run.percent)
      task.expirationHandler = {
        DispatchQueue.main.async {
          guard run.task === task else { return }
          run.task = nil
          task.setTaskCompleted(success: false)
        }
      }
    }
    guard registered else {
      NSLog("KapyNotes: noise removal could not register for continued processing")
      return
    }
    let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: "Removing noise", subtitle: run.name)
    request.strategy = .fail
    run.identifier = identifier
    do {
      try BGTaskScheduler.shared.submit(request)
      NSLog("KapyNotes: noise removal asked for continued processing")
    } catch {
      NSLog("KapyNotes: noise removal asked for no continued processing: %@", "\(error)")
      run.identifier = nil
    }
  }

  private static func progress(hash: String, percent: Int) {
    guard let run = runs[hash] else { return }
    run.percent = percent
    if #available(iOS 26.0, *), let task = run.task as? BGContinuedProcessingTask {
      task.progress.completedUnitCount = Int64(min(percent, 99))
    }
  }

  private static func end(hash: String, removed: Bool) {
    guard let run = runs.removeValue(forKey: hash) else { return }
    if #available(iOS 26.0, *), let task = run.task as? BGContinuedProcessingTask {
      if removed { task.progress.completedUnitCount = 100 }
      task.setTaskCompleted(success: removed)
    }
    run.task = nil
    if run.background != .invalid {
      UIApplication.shared.endBackgroundTask(run.background)
      run.background = .invalid
    }
  }

  /// "Noise removed", only where notifications are already allowed: this
  /// never asks for them.
  private static func tell(name: String) {
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { settings in
      switch settings.authorizationStatus {
      case .authorized, .provisional, .ephemeral:
        let content = UNMutableNotificationContent()
        content.title = "Noise removed"
        content.body = name
        center.add(
          UNNotificationRequest(identifier: "noise-removed-\(UUID().uuidString)", content: content, trigger: nil))
      default:
        return
      }
    }
  }
}
