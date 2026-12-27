import Cocoa
import FlutterMacOS

/// The menu bar's File menu: the note commands that have shortcuts, then
/// Import…, Print… and Export…. Flutter owns what each does, whether it can be done
/// now and which keys it answers to, and sends them as "update"; a click
/// comes back as "choose".
///
/// The keys are shown here but answered by Flutter's own shortcuts, which a
/// person can change in Settings, so a key press never runs a command twice:
/// an item says it's off while its own keys are being matched against the
/// menu. Walking the menu from the keyboard still works.
final class FileMenu: NSObject, NSMenuItemValidation {
  static let channelName = "kapynotes/file_menu"

  private static let entries: [(title: String, id: String)] = [
    ("New Note", "newNote"),
    ("New Drawing", "newDrawing"),
    ("", ""),
    ("Close Tab", "closeTab"),
    ("Reopen Closed Tab", "reopenTab"),
    ("", ""),
    ("Import…", "importNotes"),
    ("", ""),
    ("Print…", "printNote"),
    ("Export…", "exportNote"),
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
    if let event = NSApp.currentEvent, event.type == .keyDown, FileMenu.isOwnKey(event, of: menuItem) {
      return false
    }
    return enabled.contains(id)
  }

  static func isOwnKey(_ event: NSEvent, of item: NSMenuItem) -> Bool {
    guard !item.keyEquivalent.isEmpty else { return false }
    let held = event.modifierFlags.intersection([.command, .shift, .option, .control])
    return held == item.keyEquivalentModifierMask
      && event.charactersIgnoringModifiers?.lowercased() == item.keyEquivalent
  }
}

/// The menu bar's View menu: Show or Hide Notes List, and Just the Note,
/// ticked while it is on, above the Enter Full Screen that MainMenu.xib gives it. They
/// work as the File menu's items do: Flutter owns what each does, its keys
/// and its tick, and sends them as "update"; a click comes back as "choose".
final class ViewMenu: NSObject, NSMenuItemValidation {
  static let channelName = "kapynotes/view_menu"

  private static let entries: [(title: String, id: String)] = [
    ("Show Notes List", "toggleSidebar"),
    ("Just the Note", "justTheNote"),
  ]

  private let channel: FlutterMethodChannel
  private var items: [String: NSMenuItem] = [:]
  private var enabled: Set<String> = []

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: ViewMenu.channelName, binaryMessenger: messenger)
    super.init()
    let view = NSApp.mainMenu?.items.first { $0.submenu?.title == "View" }?.submenu
    for (index, entry) in ViewMenu.entries.enumerated() {
      let item = NSMenuItem(title: entry.title, action: #selector(choose(_:)), keyEquivalent: "")
      item.target = self
      item.identifier = NSUserInterfaceItemIdentifier(entry.id)
      view?.insertItem(item, at: index)
      items[entry.id] = item
    }
    view?.insertItem(.separator(), at: ViewMenu.entries.count)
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
      item.state = entry["checked"] as? Bool == true ? .on : .off
      if let title = entry["title"] as? String { item.title = title }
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
    if let event = NSApp.currentEvent, event.type == .keyDown,
      FileMenu.isOwnKey(event, of: menuItem)
    {
      return false
    }
    return enabled.contains(id)
  }
}
