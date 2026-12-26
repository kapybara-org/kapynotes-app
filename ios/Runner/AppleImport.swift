import EventKit
import Flutter
import Foundation

/// Backs the `kapynotes/apple_import` channel on iPhone, where Import reads
/// Reminders through EventKit and changes nothing. Notes has no way in on
/// iPhone, so its notes come as the Markdown files Notes saves. This side
/// only fetches, in the shape of test/fixtures/import/reminders/
/// eventkit.json (lib/import/apple_channel.dart); what the reminders become
/// is decided in Dart. A refusal comes back as the error code `denied`.
enum AppleImport {
  static let channelName = "kapynotes/apple_import"

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "reminders" else {
        result(FlutterMethodNotImplemented)
        return
      }
      AppleReminders.read { value in DispatchQueue.main.async { result(value) } }
    }
    return channel
  }
}

/// Why a read stopped, as the channel's error codes say it.
enum AppleImportFault: Error {
  case denied

  var flutterError: FlutterError {
    FlutterError(code: "denied", message: nil, details: nil)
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
    if #available(iOS 17.0, *) {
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
