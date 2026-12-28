import Cocoa
import FlutterMacOS

/// The menus on the menu bar that Flutter keeps: File, the top of View, Note
/// after View, and Keep on Top in Window. Flutter owns each item's title,
/// what it does, whether it can be done now, whether it is ticked and which
/// keys it answers to, and sends every menu's groups as "update"; a click
/// comes back as "choose".
///
/// The keys are shown here but answered by Flutter's own shortcuts, which a
/// person can change in Settings, so a key press never runs a command twice:
/// an item says it's off while its own keys are being matched against the
/// menu. Walking the menu from the keyboard still works.
final class MenuBar: NSObject, NSMenuItemValidation {
  static let channelName = "kapynotes/menu_bar"

  /// Where a menu's items go: the menu, the item they follow, if any, and
  /// whether a line sets them apart from the menu's own items before or
  /// after them.
  private struct Place {
    let menu: NSMenu
    let after: NSMenuItem?
    let lineBefore: Bool
    let lineAfter: Bool
  }

  private let channel: FlutterMethodChannel
  private var places: [String: Place] = [:]
  private var owned: [String: [NSMenuItem]] = [:]
  private var enabled: Set<String> = []

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: MenuBar.channelName, binaryMessenger: messenger)
    super.init()
    if let main = NSApp.mainMenu {
      let file = NSMenu(title: "File")
      let fileItem = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
      fileItem.submenu = file
      main.insertItem(fileItem, at: 1)
      places["file"] = Place(menu: file, after: nil, lineBefore: false, lineAfter: false)
      if let viewIndex = main.items.firstIndex(where: { $0.submenu?.title == "View" }),
        let view = main.items[viewIndex].submenu
      {
        places["view"] = Place(menu: view, after: nil, lineBefore: false, lineAfter: true)
        let note = NSMenu(title: "Note")
        let noteItem = NSMenuItem(title: "Note", action: nil, keyEquivalent: "")
        noteItem.submenu = note
        main.insertItem(noteItem, at: viewIndex + 1)
        places["note"] = Place(menu: note, after: nil, lineBefore: false, lineAfter: false)
      }
      if let window = main.items.first(where: { $0.submenu?.title == "Window" })?.submenu {
        let zoom = window.items.first { $0.action == #selector(NSWindow.performZoom(_:)) }
        places["window"] = Place(menu: window, after: zoom, lineBefore: true, lineAfter: false)
      }
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "update", let menus = call.arguments as? [String: [[[String: Any]]]] else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.update(menus)
      result(nil)
    }
  }

  private func update(_ menus: [String: [[[String: Any]]]]) {
    enabled = []
    for (name, groups) in menus {
      guard let place = places[name] else { continue }
      for item in owned[name] ?? [] { place.menu.removeItem(item) }
      var items: [NSMenuItem] = []
      for group in groups where !group.isEmpty {
        if !items.isEmpty || place.lineBefore { items.append(.separator()) }
        for entry in group {
          guard let id = entry["id"] as? String else { continue }
          items.append(item(id: id, entry))
        }
      }
      if place.lineAfter, !items.isEmpty { items.append(.separator()) }
      var index = place.after.map { place.menu.index(of: $0) + 1 } ?? 0
      for item in items {
        place.menu.insertItem(item, at: index)
        index += 1
      }
      owned[name] = items
    }
  }

  private func item(id: String, _ entry: [String: Any]) -> NSMenuItem {
    let item = NSMenuItem(
      title: entry["title"] as? String ?? "", action: #selector(choose(_:)),
      keyEquivalent: entry["key"] as? String ?? "")
    item.target = self
    item.identifier = NSUserInterfaceItemIdentifier(id)
    if entry["enabled"] as? Bool == true { enabled.insert(id) }
    item.state = entry["checked"] as? Bool == true ? .on : .off
    var mask: NSEvent.ModifierFlags = []
    if entry["meta"] as? Bool == true { mask.insert(.command) }
    if entry["shift"] as? Bool == true { mask.insert(.shift) }
    if entry["alt"] as? Bool == true { mask.insert(.option) }
    if entry["control"] as? Bool == true { mask.insert(.control) }
    item.keyEquivalentModifierMask = mask
    return item
  }

  @objc private func choose(_ sender: NSMenuItem) {
    guard let id = sender.identifier?.rawValue else { return }
    channel.invokeMethod("choose", arguments: id)
  }

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    guard let id = menuItem.identifier?.rawValue else { return false }
    if let event = NSApp.currentEvent, event.type == .keyDown, MenuBar.isOwnKey(event, of: menuItem) {
      return false
    }
    return enabled.contains(id)
  }

  /// Whether [event] is the item's own keys. The Delete key types the
  /// delete character, which a menu shows as ⌫ only from the backspace one.
  static func isOwnKey(_ event: NSEvent, of item: NSMenuItem) -> Bool {
    guard !item.keyEquivalent.isEmpty else { return false }
    let held = event.modifierFlags.intersection([.command, .shift, .option, .control])
    let typed = event.charactersIgnoringModifiers?.lowercased()
    return held == item.keyEquivalentModifierMask
      && (typed == item.keyEquivalent || typed == "\u{7F}" && item.keyEquivalent == "\u{8}")
  }
}
