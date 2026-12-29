import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var richClipboardChannel: FlutterMethodChannel?
  private var summariesChannel: FlutterMethodChannel?
  private var transcriptionChannel: FlutterMethodChannel?
  private var liveTranslationChannel: FlutterMethodChannel?
  private var talkAudio: TalkAudio?
  private var audioDecodeChannel: FlutterMethodChannel?
  private var aiMediaChannel: FlutterMethodChannel?
  private var systemRegionChannel: FlutterMethodChannel?
  private var reduceTransparencyChannel: FlutterMethodChannel?
  private var appleImportChannel: FlutterMethodChannel?
  private var fileExportChannel: FlutterMethodChannel?
  private var systemShareChannel: FlutterMethodChannel?
  private var cameraSupportChannel: FlutterMethodChannel?
  private var videoShrinkChannel: FlutterMethodChannel?
  private var reminderClock: ReminderClock?
  private var noiseBackgroundChannel: FlutterMethodChannel?
  private var storeUpdateChannel: FlutterMethodChannel?
  private var permissionsChannel: FlutterMethodChannel?
  private var appleCalendar: AppleCalendar?
  private var screenCaptureChannel: FlutterMethodChannel?
  private var webAuthSessionChannel: FlutterMethodChannel?
  private var appleSignInChannel: FlutterMethodChannel?
  private var uprightChannel: FlutterMethodChannel?
  /// Whether a full-screen photo or video is open, which an iPhone turns
  /// while it is: everything else stands upright, as Info.plist starts it.
  private var letsTurn = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Reminders: lets flutter_local_notifications show one while the app is
    // in front, and hear a tap on one.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    // Before Flutter starts Dart, which reads it as it draws its first frame.
    ShareInbox.nameLaunch()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    QuickCapture.shared.register(with: engineBridge.applicationRegistrar.messenger())
    richClipboardChannel = RichClipboard.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    summariesChannel = Summaries.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    transcriptionChannel = Transcription.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    liveTranslationChannel = LiveTranslation.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    talkAudio = TalkAudio.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    audioDecodeChannel = AudioDecode.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    aiMediaChannel = AiMedia.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    systemRegionChannel = SystemRegion.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    reduceTransparencyChannel = ReduceTransparency.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    appleImportChannel = AppleImport.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    fileExportChannel = FileExport.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    systemShareChannel = SystemShare.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    cameraSupportChannel = CameraSupport.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    videoShrinkChannel = VideoShrink.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    noiseBackgroundChannel = NoiseBackground.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    storeUpdateChannel = StoreUpdate.shared.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    permissionsChannel = Permissions.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    appleCalendar = AppleCalendar.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    screenCaptureChannel = ScreenCapture.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    webAuthSessionChannel = WebAuthSession.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    appleSignInChannel = AppleSignIn.register(
      with: engineBridge.applicationRegistrar.messenger()
    )
    RecordingActivity.shared.register(with: engineBridge.applicationRegistrar.messenger())
    ShareInbox.shared.register(with: engineBridge.applicationRegistrar.messenger())
    reminderClock = ReminderClock(messenger: engineBridge.applicationRegistrar.messenger())
    uprightChannel = FlutterMethodChannel(
      name: "kapynotes/upright",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    uprightChannel?.setMethodCallHandler { [weak self] call, result in
      guard call.method == "letTurn", let turn = call.arguments as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.letTurn(turn)
      result(nil)
    }
  }

  override func application(
    _ application: UIApplication,
    supportedInterfaceOrientationsFor window: UIWindow?
  ) -> UIInterfaceOrientationMask {
    if UIDevice.current.userInterfaceIdiom == .pad { return .all }
    return letsTurn ? .allButUpsideDown : .portrait
  }

  /// Asks UIKit for the sides again, so a phone already held on its side
  /// turns as a photo opens, and stands upright again as it closes.
  private func letTurn(_ turn: Bool) {
    letsTurn = turn
    if #available(iOS 16.0, *) {
      for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
        for window in scene.windows {
          window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
      }
    } else {
      UIViewController.attemptRotationToDeviceOrientation()
    }
  }

  override func applicationWillTerminate(_ application: UIApplication) {
    super.applicationWillTerminate(application)
    RecordingActivity.shared.endBeforeExit()
    TalkActivity.shared.endBeforeExit()
  }
}

/// Tells lib/notify when the time zone or the clock changes, on the
/// `kapynotes/reminders` channel, so the reminders are handed over again: iOS
/// holds each one as an instant, and a reminder is the person's own time.
final class ReminderClock {
  private let channel: FlutterMethodChannel
  private var observers: [NSObjectProtocol] = []

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "kapynotes/reminders", binaryMessenger: messenger)
    for name in [Notification.Name.NSSystemTimeZoneDidChange, .NSSystemClockDidChange] {
      observers.append(
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
          [weak self] _ in self?.channel.invokeMethod("clockChanged", arguments: nil)
        })
    }
  }

  deinit {
    for observer in observers {
      NotificationCenter.default.removeObserver(observer)
    }
  }
}
