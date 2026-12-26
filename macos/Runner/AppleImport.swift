import Carbon
import Cocoa
import EventKit
import FlutterMacOS

/// Backs the `kapynotes/apple_import` channel: Import reads Notes over Apple
/// Events and Reminders through EventKit, and changes neither. This side only
/// fetches, in the shapes of test/fixtures/import/apple-notes/
/// apple-events.json and test/fixtures/import/reminders/eventkit.json
/// (lib/import/apple_channel.dart). What they become is decided in Dart.
///
/// A refusal comes back as the error code `denied`; anything else that stops
/// a read as `failed`.
enum AppleImport {
  static let channelName = "kapynotes/apple_import"

  /// Apple Events wait for Notes to answer, so they never run on the main
  /// thread, and one at a time.
  private static let notesQueue = DispatchQueue(
    label: "kapynotes.apple-import.notes", qos: .userInitiated)

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let reply: (Any?) -> Void = { value in DispatchQueue.main.async { result(value) } }
      switch call.method {
      case "reminders":
        AppleReminders.read(reply)
      case "notesIndex":
        notesQueue.async { reply(AppleNotes.index()) }
      case "notesPage":
        let ids = call.arguments as? [String] ?? []
        notesQueue.async { reply(AppleNotes.page(ids)) }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    return channel
  }
}

/// Why a read stopped, as the channel's error codes say it.
enum AppleImportFault: Error {
  case denied
  case failed(String)

  var flutterError: FlutterError {
    switch self {
    case .denied: return FlutterError(code: "denied", message: nil, details: nil)
    case .failed(let why): return FlutterError(code: "failed", message: why, details: nil)
    }
  }
}

private let isoFormatter = ISO8601DateFormatter()

func appleImportDate(_ date: Date?) -> Any {
  orNull(date.map { isoFormatter.string(from: $0) })
}

/// [value], or the null the channel sends for none.
func orNull(_ value: Any?) -> Any {
  value ?? NSNull()
}

/// Reminders, through EventKit.
enum AppleReminders {
  /// Asks for the person's leave the first time, then reads every list and
  /// reminder. A fresh store each time, so leave given in Settings since the
  /// last read counts.
  static func read(_ reply: @escaping (Any?) -> Void) {
    let store = EKEventStore()
    let answered: (Bool, Error?) -> Void = { granted, _ in
      guard granted else {
        reply(AppleImportFault.denied.flutterError)
        return
      }
      fetch(store, reply)
    }
    if #available(macOS 14.0, *) {
      store.requestFullAccessToReminders(completion: answered)
    } else {
      store.requestAccess(to: .reminder, completion: answered)
    }
  }

  private static func fetch(_ store: EKEventStore, _ reply: @escaping (Any?) -> Void) {
    let lists = store.calendars(for: .reminder).map {
      ["id": $0.calendarIdentifier, "title": $0.title]
    }
    store.fetchReminders(matching: store.predicateForReminders(in: nil)) { reminders in
      reply(["lists": lists, "reminders": (reminders ?? []).map(shape)])
    }
  }

  /// One reminder as `{id, list, title, notes, completed, completionDate,
  /// due, recurrence, alarm, created, modified, url}`. A due date with a
  /// time becomes the instant it falls at; one without stays a day. The
  /// recurrence is the first rule whole: its weekdays (1 for Sunday) with
  /// their week numbers, days of the month, months, set positions, first
  /// weekday and end, so the import can tell which repeats it can follow.
  private static func shape(_ reminder: EKReminder) -> [String: Any] {
    var due: Any = NSNull()
    if let parts = reminder.dueDateComponents {
      if parts.hour != nil, let at = Calendar.current.date(from: parts) {
        due = ["at": appleImportDate(at)]
      } else if let year = parts.year, let month = parts.month, let day = parts.day {
        due = ["date": String(format: "%04ld-%02ld-%02ld", year, month, day)]
      }
    }
    var recurrence: Any = NSNull()
    if let rule = reminder.recurrenceRules?.first {
      let frequency: String
      switch rule.frequency {
      case .daily: frequency = "daily"
      case .weekly: frequency = "weekly"
      case .monthly: frequency = "monthly"
      case .yearly: frequency = "yearly"
      @unknown default: frequency = ""
      }
      var end: Any = NSNull()
      if let ending = rule.recurrenceEnd {
        if let date = ending.endDate {
          end = ["date": appleImportDate(date)]
        } else if ending.occurrenceCount > 0 {
          end = ["count": ending.occurrenceCount]
        }
      }
      recurrence = [
        "frequency": frequency,
        "interval": rule.interval,
        "weekdays": (rule.daysOfTheWeek ?? []).map { $0.dayOfTheWeek.rawValue },
        "weekNumbers": (rule.daysOfTheWeek ?? []).map { $0.weekNumber },
        "monthDays": (rule.daysOfTheMonth ?? []).map { $0.intValue },
        "months": (rule.monthsOfTheYear ?? []).map { $0.intValue },
        "setPositions": (rule.setPositions ?? []).map { $0.intValue },
        "firstWeekday": rule.firstDayOfTheWeek,
        "end": end,
      ]
    }
    return [
      "id": reminder.calendarItemIdentifier,
      "list": orNull(reminder.calendar?.calendarIdentifier),
      "title": orNull(reminder.title),
      "notes": orNull(reminder.notes),
      "completed": reminder.isCompleted,
      "completionDate": appleImportDate(reminder.completionDate),
      "due": due,
      "recurrence": recurrence,
      "alarm": reminder.hasAlarms,
      "created": appleImportDate(reminder.creationDate),
      "modified": appleImportDate(reminder.lastModifiedDate),
      "url": orNull(reminder.url?.absoluteString),
    ]
  }
}

/// Notes, read with AppleScript: Notes publishes no other way in.
private enum AppleNotes {
  static let bundleId = "com.apple.Notes"

  /// Folders nest, so each is walked for its own; the parent is asked of
  /// every folder rather than assumed, so a Notes that lists nested folders
  /// at the top as well gives the same answer once Swift drops repeats.
  static let source = """
    on listFolders()
      set out to {}
      tell application id "com.apple.Notes"
        with timeout of 300 seconds
          repeat with anAccount in accounts
            set accountName to name of anAccount
            repeat with aFolder in folders of anAccount
              my walk(aFolder, accountName, out)
            end repeat
          end repeat
        end timeout
      end tell
      return out
    end listFolders

    on walk(aFolder, accountName, out)
      tell application id "com.apple.Notes"
        set end of out to {id of aFolder, name of aFolder, id of container of aFolder, accountName}
        repeat with child in folders of aFolder
          my walk(child, accountName, out)
        end repeat
      end tell
    end walk

    on listNotes()
      tell application id "com.apple.Notes"
        with timeout of 300 seconds
          return id of every note
        end timeout
      end tell
    end listNotes

    on readNotes(noteIds)
      set out to {}
      tell application id "com.apple.Notes"
        with timeout of 300 seconds
          repeat with noteId in noteIds
            try
              set aNote to note id (contents of noteId)
              set isLocked to password protected of aNote
              set theBody to missing value
              if not isLocked then set theBody to body of aNote
              set fileNames to {}
              try
                set fileNames to name of attachments of aNote
              end try
              -- Notes can't answer "id of container of note id …" in one go.
              set folderId to missing value
              try
                set theFolder to container of aNote
                set folderId to id of theFolder
              end try
              set end of out to {id of aNote, name of aNote, folderId, isLocked, creation date of aNote, modification date of aNote, theBody, fileNames}
            on error errText
              set end of out to {contents of noteId, errText}
            end try
          end repeat
        end timeout
      end tell
      return out
    end readNotes
    """

  static let script: NSAppleScript? = {
    let script = NSAppleScript(source: source)
    var error: NSDictionary?
    return script?.compileAndReturnError(&error) == true ? script : nil
  }()

  /// `{folders: [{id, name, parent, account, trash}], notes: [id]}`.
  static func index() -> Any? {
    do {
      try allow()
      var seen = Set<String>()
      var folders: [[String: Any]] = []
      for row in try items(call("listfolders")) {
        let cells = items(row)
        guard cells.count == 4, let id = cells[0].stringValue, seen.insert(id).inserted
        else { continue }
        let name = cells[1].stringValue ?? ""
        folders.append([
          "id": id,
          "name": name,
          "parent": orNull(cells[2].stringValue),
          "account": orNull(cells[3].stringValue),
          // Notes says nothing else about its bin, and names it in the
          // Mac's language, so elsewhere its notes come in as a folder.
          "trash": name == "Recently Deleted",
        ])
      }
      let notes = try items(call("listnotes")).compactMap(\.stringValue)
      return ["folders": folders, "notes": notes]
    } catch {
      return (error as? AppleImportFault ?? .failed("\(error)")).flutterError
    }
  }

  /// The notes with these ids, as `{id, folder, name, locked, created,
  /// modified, body, attachments}`, or `{id, error}` for one Notes wouldn't
  /// give.
  static func page(_ ids: [String]) -> Any? {
    let list = NSAppleEventDescriptor.list()
    for (i, id) in ids.enumerated() {
      list.insert(NSAppleEventDescriptor(string: id), at: i + 1)
    }
    do {
      return try items(call("readnotes", list)).map { row -> [String: Any] in
        let cells = items(row)
        func text(_ i: Int) -> Any { orNull(i < cells.count ? string(cells[i]) : nil) }
        func date(_ i: Int) -> Any { appleImportDate(i < cells.count ? cells[i].dateValue : nil) }
        if cells.count == 2 { return ["id": text(0), "error": text(1)] }
        return [
          "id": text(0),
          "name": text(1),
          "folder": text(2),
          "locked": cells.count > 3 && cells[3].booleanValue,
          "created": date(4),
          "modified": date(5),
          "body": text(6),
          "attachments": cells.count > 7 ? items(cells[7]).compactMap(\.stringValue) : [],
        ]
      }
    } catch {
      return (error as? AppleImportFault ?? .failed("\(error)")).flutterError
    }
  }

  /// Asks macOS whether Kapy Notes may control Notes, which shows the
  /// person the question the first time. Notes has to be running for macOS
  /// to answer, so it opens hidden first.
  static func allow() throws {
    if NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty {
      guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
      else { throw AppleImportFault.failed("Notes isn't on this Mac") }
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.activates = false
      configuration.hides = true
      let opened = DispatchSemaphore(value: 0)
      NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in
        opened.signal()
      }
      _ = opened.wait(timeout: .now() + 20)
    }
    let target = NSAppleEventDescriptor(bundleIdentifier: bundleId)
    for _ in 0..<20 {
      let status = AEDeterminePermissionToAutomateTarget(
        target.aeDesc, AEEventClass(typeWildCard), AEEventID(typeWildCard), true)
      switch status {
      case OSStatus(noErr):
        return
      case OSStatus(errAEEventNotPermitted):
        throw AppleImportFault.denied
      case OSStatus(procNotFound):
        Thread.sleep(forTimeInterval: 0.5)
      default:
        throw AppleImportFault.failed("Automation check failed: \(status)")
      }
    }
    throw AppleImportFault.failed("Notes didn't open")
  }

  static func call(_ handler: String, _ argument: NSAppleEventDescriptor? = nil) throws
    -> NSAppleEventDescriptor
  {
    guard let script else { throw AppleImportFault.failed("The Notes script didn't compile") }
    let event = NSAppleEventDescriptor(
      eventClass: AEEventClass(kASAppleScriptSuite),
      eventID: AEEventID(kASSubroutineEvent),
      targetDescriptor: .currentProcess(),
      returnID: AEReturnID(kAutoGenerateReturnID),
      transactionID: AETransactionID(kAnyTransactionID))
    event.setParam(
      NSAppleEventDescriptor(string: handler), forKeyword: AEKeyword(keyASSubroutineName))
    let arguments = NSAppleEventDescriptor.list()
    if let argument { arguments.insert(argument, at: 1) }
    event.setParam(arguments, forKeyword: AEKeyword(keyDirectObject))
    var error: NSDictionary?
    let result = script.executeAppleEvent(event, error: &error)
    if let error {
      let number = error[NSAppleScript.errorNumber] as? Int
      if number == Int(errAEEventNotPermitted) { throw AppleImportFault.denied }
      throw AppleImportFault.failed("AppleScript error \(number ?? 0)")
    }
    return result
  }

  static func items(_ list: NSAppleEventDescriptor) -> [NSAppleEventDescriptor] {
    guard list.numberOfItems > 0 else { return [] }
    return (1...list.numberOfItems).compactMap { list.atIndex($0) }
  }

  /// Text, or nil for AppleScript's missing value.
  static func string(_ value: NSAppleEventDescriptor) -> String? {
    if value.descriptorType == DescType(typeType), value.typeCodeValue == OSType(cMissingValue) {
      return nil
    }
    return value.stringValue
  }
}
