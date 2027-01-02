import Cocoa
import Darwin
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  /// Only now is the event that launched the app the current one, so the
  /// nib leaves the window off screen and it comes up here. A launch at login
  /// leaves it there and starts the app without it: the app starts in the
  /// menu bar, and lib/main.dart shows the window when Keep running is off
  /// (KAP-1049). Shown from the nib, it was on screen for a frame before this
  /// could put it away. FlutterAppDelegate has no version of this to call.
  /// While another copy is running, the window waits off screen too: this
  /// copy may only bring that one forward and quit, or show its "already
  /// open" page, and if it opens the notes after all, as after an update's
  /// restart, lib/main.dart shows the window as it does for any start that
  /// isn't at login.
  override func applicationDidFinishLaunching(_ notification: Notification) {
    CrashInbox.install()
    let window = NSApp.windows.first(where: { $0 is MainFlutterWindow }) as? MainFlutterWindow
    let atLogin = LoginItem.readLaunchEvent()
    if atLogin || OneCopy.otherCopy() != nil {
      window?.runOffScreen()
    } else {
      window?.makeKeyAndOrderFront(nil)
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // Keep the lightweight app alive so its global shortcut can reopen the
    // window after the user clicks the red close button. Quit still exits.
    return false
  }

  override func applicationShouldHandleReopen(
    _ sender: NSApplication,
    hasVisibleWindows flag: Bool
  ) -> Bool {
    if !flag {
      // The spelling, substitutions and languages panels live in
      // `sender.windows` for the whole session, hidden, once anything reads
      // `NSSpellChecker.spellingPanel`. Ordering every window front would
      // bring them up beside the notes window.
      sender.windows
        .first { $0 is MainFlutterWindow }?
        .makeKeyAndOrderFront(self)
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// The App menu's About item, which the nib now points here rather than
  /// straight at `NSApplication.orderFrontStandardAboutPanel(_:)`.
  ///
  /// The standard panel opens at the ordinary window level, so with "Keep on
  /// top" switched on it would open behind the window it was asked for from,
  /// and choosing About would look like it did nothing. The pin goes first,
  /// and the panel follows once it has: see WindowPin.
  ///
  /// It lands here because the responder chain hands menu actions to
  /// `NSApplication` before the delegate, and `NSApplication` implements
  /// `orderFrontStandardAboutPanel:` itself — an override of that would never
  /// be reached. A selector only this object answers to is.
  @objc func showAboutPanel(_ sender: Any?) {
    WindowPin.release { NSApp.orderFrontStandardAboutPanel(sender) }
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
