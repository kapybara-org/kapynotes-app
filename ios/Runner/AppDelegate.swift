import Darwin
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
  private var crashChannel: FlutterMethodChannel?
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
    // Before Flutter starts Dart, so a crash while opening still leaves a file.
    CrashInbox.install()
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
    crashChannel = CrashInbox.register(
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

@_silgen_name("backtrace")
private func crashBacktrace(
  _ buffer: UnsafeMutablePointer<UnsafeMutableRawPointer?>!,
  _ size: Int32
) -> Int32

@_silgen_name("dladdr")
private func crashDladdr(_ addr: UnsafeRawPointer?, _ info: UnsafeMutablePointer<Dl_info>) -> Int32

private let crashSignalHandler: @convention(c) (Int32) -> Void = { sig in
  Darwin.signal(sig, SIG_DFL)
  CrashInbox.writeSignal(sig)
  raise(sig)
}

private let crashExceptionHandler: @convention(c) (NSException) -> Void = { exception in
  CrashInbox.writeException(exception.name.rawValue)
}

/// A crash file the next open reads. Module names and offsets only, then the
/// system gets the crash. MetricKit can arrive a day later, so it is not what
/// opens the card, including a crash while the app was opening.
enum CrashInbox {
  static let channelName = "kapynotes/crashes"
  private static var inboxPath = [CChar](repeating: 0, count: 512)
  private static let crashBody = UnsafeMutablePointer<CChar>.allocate(capacity: 8192)

  static func install() {
    remember()
    for sig in [SIGSEGV, SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGTRAP] {
      _ = Darwin.signal(sig, crashSignalHandler)
    }
    NSSetUncaughtExceptionHandler(crashExceptionHandler)
    #if DEBUG
    if ProcessInfo.processInfo.environment["KAPYNOTES_CRASH"] == "segv" {
      raise(SIGSEGV)
    }
    #endif
  }

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    if inboxPath[0] == 0 { remember() }
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "take":
        result(readInbox())
      case "ack":
        deleteAcked(call.arguments)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    return channel
  }

  fileprivate static func writeSignal(_ sig: Int32) {
    guard inboxPath[0] != 0, let name = signalName(sig) else { return }
    var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 32)
    let count = frames.withUnsafeMutableBufferPointer { buffer in
      crashBacktrace(buffer.baseAddress, 32)
    }
    var used = 0
    func add(_ text: String) {
      for byte in text.utf8 where used < 8191 {
        crashBody[used] = CChar(bitPattern: byte)
        used += 1
      }
    }
    var id = [CChar](repeating: 0, count: 37)
    writeId(&id)
    add("{\"id\":\"")
    add(String(cString: id))
    add("\",\"kind\":\"native\",\"signal\":\"")
    add(name)
    add("\",\"frames\":[")
    var written = 0
    if count > 0 {
      for index in 0..<Int(count) {
        guard let pointer = frames[index] else { continue }
        var info = Dl_info()
        guard crashDladdr(UnsafeRawPointer(pointer), &info) != 0, let fname = info.dli_fname else {
          continue
        }
        var module = [CChar](repeating: 0, count: 65)
        guard copyModule(fname, &module), moduleOk(module) else { continue }
        let address = UInt(bitPattern: pointer)
        let base = info.dli_fbase.map { UInt(bitPattern: $0) } ?? 0
        let offset = address >= base ? address - base : address
        if written > 0 { add(",") }
        add("{\"module\":\"")
        add(String(cString: module))
        add("\",\"offset\":\"")
        add(String(offset, radix: 16))
        add("\"}")
        written += 1
        if written == 32 { break }
      }
    }
    add("]}")
    if used < 8192 { crashBody[used] = 0 }
    writeBody(id, used)
  }

  fileprivate static func writeException(_ name: String) {
    let type = name.replacingOccurrences(of: "$", with: ".")
    guard typeOk(type), inboxPath[0] != 0 else { return }
    let id = UUID().uuidString.lowercased()
    guard idOk(id) else { return }
    let body =
      "{\"id\":\"\(id)\",\"kind\":\"closed\",\"type\":\"\(type)\",\"code\":\"unknown\",\"frames\":[]}"
    let url = URL(fileURLWithPath: String(cString: inboxPath)).appendingPathComponent("\(id).json")
    try? Data(body.utf8).write(to: url)
  }

  private static func remember() {
    let home = NSHomeDirectory()
    guard !home.isEmpty, !home.contains("\n"), home.count < 400 else { return }
    let base = (home as NSString).appendingPathComponent(
      "Library/Application Support/KapyNotes/crashes/inbox")
    try? FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
    let bytes = base.utf8CString
    guard bytes.count < inboxPath.count else { return }
    for (index, byte) in bytes.enumerated() {
      inboxPath[index] = byte
    }
  }

  private static func signalName(_ sig: Int32) -> String? {
    switch sig {
    case SIGSEGV: return "SIGSEGV"
    case SIGABRT: return "SIGABRT"
    case SIGBUS: return "SIGBUS"
    case SIGFPE: return "SIGFPE"
    case SIGILL: return "SIGILL"
    case SIGTRAP: return "SIGTRAP"
    default: return nil
    }
  }

  private static func writeId(_ out: UnsafeMutablePointer<CChar>) {
    var bytes = [UInt8](repeating: 0, count: 16)
    let random = Darwin.open("/dev/urandom", O_RDONLY)
    if random >= 0 {
      _ = Darwin.read(random, &bytes, 16)
      Darwin.close(random)
    }
    bytes[6] = (bytes[6] & 0x0f) | 0x40
    bytes[8] = (bytes[8] & 0x3f) | 0x80
    let digits = Array("0123456789abcdef".utf8)
    var at = 0
    for index in 0..<16 {
      if index == 4 || index == 6 || index == 8 || index == 10 {
        out[at] = 45
        at += 1
      }
      out[at] = CChar(bitPattern: digits[Int(bytes[index] >> 4)])
      at += 1
      out[at] = CChar(bitPattern: digits[Int(bytes[index] & 0x0f)])
      at += 1
    }
    out[at] = 0
  }

  private static func copyModule(
    _ path: UnsafePointer<CChar>,
    _ out: UnsafeMutablePointer<CChar>
  ) -> Bool {
    var last = path
    var cursor = path
    while cursor.pointee != 0 {
      if cursor.pointee == 47 { last = cursor.advanced(by: 1) }
      cursor = cursor.advanced(by: 1)
    }
    var count = 0
    while last[count] != 0 && count < 64 {
      out[count] = last[count]
      count += 1
    }
    if last[count] != 0 { return false }
    out[count] = 0
    return count > 0
  }

  private static func moduleOk(_ name: UnsafePointer<CChar>) -> Bool {
    if name[0] == 0 { return false }
    var length = 0
    var cursor = name
    while cursor.pointee != 0 {
      let character = cursor.pointee
      let letter = (character >= 65 && character <= 90) || (character >= 97 && character <= 122)
      let digit = character >= 48 && character <= 57
      let mark = character == 46 || character == 95 || character == 43 || character == 45
      if length == 0 && !letter && !digit { return false }
      if !letter && !digit && !mark { return false }
      length += 1
      if length > 64 { return false }
      cursor = cursor.advanced(by: 1)
    }
    return true
  }

  private static func typeOk(_ name: String) -> Bool {
    guard let first = name.utf8.first, name.utf8.count <= 80 else { return false }
    let letter = (first >= 65 && first <= 90) || (first >= 97 && first <= 122)
    let digit = first >= 48 && first <= 57
    if !letter && !digit { return false }
    return name.utf8.allSatisfy { byte in
      let letter = (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
      let digit = byte >= 48 && byte <= 57
      return letter || digit || byte == 46 || byte == 95
    }
  }

  private static func writeBody(_ id: UnsafePointer<CChar>, _ used: Int) {
    var path = [CChar](repeating: 0, count: 640)
    var at = 0
    while inboxPath[at] != 0 && at < 500 {
      path[at] = inboxPath[at]
      at += 1
    }
    if at == 0 || at >= 500 { return }
    path[at] = 47
    at += 1
    var cursor = id
    while cursor.pointee != 0 && at < 600 {
      path[at] = cursor.pointee
      at += 1
      cursor = cursor.advanced(by: 1)
    }
    for byte in [UInt8](".json".utf8) where at < 638 {
      path[at] = CChar(bitPattern: byte)
      at += 1
    }
    path[at] = 0
    let file = Darwin.open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
    if file < 0 { return }
    var left = used
    var sent = 0
    while left > 0 {
      let wrote = Darwin.write(file, crashBody.advanced(by: sent), left)
      if wrote < 0 {
        if errno == EINTR { continue }
        break
      }
      sent += wrote
      left -= wrote
    }
    Darwin.close(file)
  }

  private static func readInbox() -> [String] {
    guard inboxPath[0] != 0 else { return [] }
    let dir = String(cString: inboxPath)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
    var found: [String] = []
    for name in names where name.hasSuffix(".json") {
      let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
      guard let data = try? Data(contentsOf: url), data.count > 0, data.count < 65536,
        !data.contains(0)
      else { continue }
      if let text = String(data: data, encoding: .utf8) { found.append(text) }
    }
    return found
  }

  private static func deleteAcked(_ arguments: Any?) {
    guard inboxPath[0] != 0, let ids = arguments as? [String] else { return }
    let dir = String(cString: inboxPath)
    for id in ids where idOk(id) {
      let url = URL(fileURLWithPath: dir).appendingPathComponent("\(id).json")
      try? FileManager.default.removeItem(at: url)
    }
  }

  private static func idOk(_ id: String) -> Bool {
    let groups = [8, 4, 4, 4, 12]
    var at = id.startIndex
    for (group, length) in groups.enumerated() {
      if group > 0 {
        guard at < id.endIndex, id[at] == "-" else { return false }
        at = id.index(after: at)
      }
      for _ in 0..<length {
        guard at < id.endIndex else { return false }
        let byte = id[at].asciiValue ?? 0
        let hex = (byte >= 48 && byte <= 57) || (byte >= 97 && byte <= 102)
        if !hex { return false }
        at = id.index(after: at)
      }
    }
    return at == id.endIndex
  }
}
