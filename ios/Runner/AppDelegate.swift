import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var richClipboardChannel: FlutterMethodChannel?
  private var summariesChannel: FlutterMethodChannel?
  private var transcriptionChannel: FlutterMethodChannel?
  private var liveTranslationChannel: FlutterMethodChannel?
  private var audioDecodeChannel: FlutterMethodChannel?
  private var aiMediaChannel: FlutterMethodChannel?
  private var systemRegionChannel: FlutterMethodChannel?
  private var reduceTransparencyChannel: FlutterMethodChannel?
  private var appleImportChannel: FlutterMethodChannel?
  private var fileExportChannel: FlutterMethodChannel?
  private var cameraSupportChannel: FlutterMethodChannel?
  private var videoShrinkChannel: FlutterMethodChannel?
  private var noiseBackgroundChannel: FlutterMethodChannel?
  private var storeUpdateChannel: FlutterMethodChannel?
  private var permissionsChannel: FlutterMethodChannel?
  private var screenCaptureChannel: FlutterMethodChannel?
  private var webAuthSessionChannel: FlutterMethodChannel?
  private var appleSignInChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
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
  }

  override func applicationWillTerminate(_ application: UIApplication) {
    super.applicationWillTerminate(application)
    RecordingActivity.shared.endBeforeExit()
  }
}
