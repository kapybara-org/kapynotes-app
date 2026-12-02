import Cocoa
import FlutterMacOS

/// The menu bar's File menu: the note commands that have shortcuts, then
/// Print…. Flutter owns what each does, whether it can be done now and which
/// keys it answers to, and sends them as "update"; a click comes back as
/// "choose".
///
/// The keys are shown here but answered by Flutter's own shortcuts, which a
/// person can change in Settings, so a key press never runs a command twice:
/// items say they're off while a key is being matched against the menu.
final class FileMenu: NSObject, NSMenuItemValidation {
  static let channelName = "kapynotes/file_menu"

  private static let entries: [(title: String, id: String)] = [
    ("New Note", "newNote"),
    ("New Drawing", "newDrawing"),
    ("", ""),
    ("Close Tab", "closeTab"),
    ("Reopen Closed Tab", "reopenTab"),
    ("", ""),
    ("Print…", "printNote"),
  ]

  private let channel: FlutterMethodChannel
  private var items: [String: NSMenuItem] = [:]
  private var enabled: Set<String> = []

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: FileMenu.channelName, binaryMessenger: messenger)
    super.init()
    let menu = NSMenu(title: "File")
    for entry in FileMenu.entries {
      if entry.id.isEmpty {
        menu.addItem(.separator())
        continue
      }
      let item = NSMenuItem(title: entry.title, action: #selector(choose(_:)), keyEquivalent: "")
      item.target = self
      item.identifier = NSUserInterfaceItemIdentifier(entry.id)
      menu.addItem(item)
      items[entry.id] = item
    }
    let file = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
    file.submenu = menu
    NSApp.mainMenu?.insertItem(file, at: 1)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "update", let entries = call.arguments as? [[String: Any]] else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.update(entries)
      result(nil)
    }
  }

  private func update(_ entries: [[String: Any]]) {
    enabled = []
    for entry in entries {
      guard let id = entry["id"] as? String, let item = items[id] else { continue }
      if entry["enabled"] as? Bool == true { enabled.insert(id) }
      item.keyEquivalent = entry["key"] as? String ?? ""
      var mask: NSEvent.ModifierFlags = []
      if entry["meta"] as? Bool == true { mask.insert(.command) }
      if entry["shift"] as? Bool == true { mask.insert(.shift) }
      if entry["alt"] as? Bool == true { mask.insert(.option) }
      if entry["control"] as? Bool == true { mask.insert(.control) }
      item.keyEquivalentModifierMask = mask
    }
  }

  @objc private func choose(_ sender: NSMenuItem) {
    guard let id = sender.identifier?.rawValue else { return }
    channel.invokeMethod("choose", arguments: id)
  }

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    guard let id = menuItem.identifier?.rawValue else { return false }
    if NSApp.currentEvent?.type == .keyDown { return false }
    return enabled.contains(id)
  }
}
