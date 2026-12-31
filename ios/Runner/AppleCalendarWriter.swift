import CryptoKit
import EventKit
import Foundation

// The same file as macos/Runner/AppleCalendarWriter.swift: EventKit is the
// same on both, and tool/ci/apple_calendar_writer.sh fails when they differ.

/// Why nothing in [calendar] can be changed from here, named as Dart's
/// CalendarLock (lib/calendar/calendar_model.dart), or nil. Calendar tells
/// birthdays apart, but a holiday calendar is one more subscription to it.
func appleCalendarLock(_ calendar: EKCalendar) -> String? {
  switch calendar.type {
  case .birthday: return "holidays"
  case .subscription: return "subscribed"
  default: return calendar.allowsContentModifications ? nil : "readOnly"
  }
}

/// Why [event] can't be changed from here: its calendar's lock, or someone
/// else's meeting.
func appleEventLock(_ event: EKEvent) -> String? {
  if let calendar = event.calendar, let lock = appleCalendarLock(calendar) { return lock }
  if let organizer = event.organizer, !organizer.isCurrentUser { return "organizer" }
  return nil
}

/// A digest of what [event] says and when it last changed, the version a
/// change is written over: EventKit keeps no version of its own.
func appleEventVersion(_ event: EKEvent) -> String {
  let parts: [String] = [
    event.calendar?.calendarIdentifier ?? "",
    event.title ?? "",
    String(event.startDate?.timeIntervalSince1970 ?? 0),
    String(event.endDate?.timeIntervalSince1970 ?? 0),
    event.isAllDay ? "1" : "0",
    event.location ?? "",
    event.notes ?? "",
    String(event.status.rawValue),
    String(event.lastModifiedDate?.timeIntervalSince1970 ?? 0),
  ]
  let digest = SHA256.hash(data: Data(parts.joined(separator: "\u{1F}").utf8))
  return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
}

/// The channel's `change` and `delete` (lib/calendar/device_calendar.dart's
/// DeviceCalendarWriter): finds the event as Dart read it, writes only when
/// its digest is still the version read, and answers `{outcome, version,
/// event}`. All of a series is saved through its first occurrence with
/// EventKit's future events, the only span that reaches every one, and never
/// moved to another day in the series' own zone, where its rule names its
/// days. The account tells guests itself; nothing here can choose.
final class AppleCalendarWriter {
  private let store: EKEventStore
  private let shape: (EKEvent) -> [String: Any]?

  init(store: EKEventStore, shape: @escaping (EKEvent) -> [String: Any]?) {
    self.store = store
    self.shape = shape
  }

  func change(_ arguments: [String: Any]) -> [String: Any] {
    write(arguments) { event, all in
      guard let title = arguments["title"] as? String, let allDay = arguments["allDay"] as? Bool
      else { return nil }
      let target: EKEvent
      if all {
        guard let first = event.eventIdentifier.flatMap(store.event(withIdentifier:)),
          let shift = Self.millis(arguments["shiftMillis"]),
          let length = Self.millis(arguments["lengthMillis"])
        else { return nil }
        target = first
        if allDay {
          let days = Int((length / 86_400).rounded())
          let start = Calendar.current.startOfDay(for: first.startDate)
          target.endDate = Self.lastMoment(
            Calendar.current.date(byAdding: .day, value: days, to: start) ?? start)
        } else {
          let moved = first.startDate.addingTimeInterval(shift)
          guard Self.sameDay(first.startDate, moved, in: first.timeZone) else { return nil }
          target.startDate = moved
          target.endDate = moved.addingTimeInterval(length)
        }
      } else {
        target = event
        target.isAllDay = allDay
        if allDay {
          guard let start = Self.day(arguments["startDay"]), let end = Self.day(arguments["endDay"])
          else { return nil }
          target.startDate = start
          target.endDate = Self.lastMoment(end)
        } else {
          guard let start = Self.date(arguments["startMillis"]),
            let end = Self.date(arguments["endMillis"])
          else { return nil }
          target.startDate = start
          target.endDate = end
        }
      }
      target.title = title
      target.location = arguments["location"] as? String
      try store.save(target, span: all ? .futureEvents : .thisEvent, commit: true)
      return target
    }
  }

  func delete(_ arguments: [String: Any]) -> [String: Any] {
    write(arguments, removes: true) { event, all in
      let target =
        all ? event.eventIdentifier.flatMap(store.event(withIdentifier:)) ?? event : event
      try store.remove(target, span: all ? .futureEvents : .thisEvent, commit: true)
      return nil
    }
  }

  /// Whether [a] and [b] fall on one day in [zone], the series' own, or the
  /// device's for a floating series, whose times follow the device.
  static func sameDay(_ a: Date, _ b: Date, in zone: TimeZone?) -> Bool {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone ?? .current
    return calendar.isDate(a, inSameDayAs: b)
  }

  /// The event Dart names: by its id alone, or for an occurrence, the one
  /// the series started at `occurrenceMillis`, looked for around both that
  /// and `atMillis`, where it was when read.
  func find(_ arguments: [String: Any]) -> EKEvent? {
    guard let id = arguments["id"] as? String else { return nil }
    guard let occurrence = Self.date(arguments["occurrenceMillis"]) else {
      return store.event(withIdentifier: id)
    }
    let at = Self.date(arguments["atMillis"]) ?? occurrence
    let calendars = store.calendars(for: .event).filter {
      $0.calendarIdentifier == arguments["calendar"] as? String
    }
    guard !calendars.isEmpty else { return nil }
    let predicate = store.predicateForEvents(
      withStart: min(occurrence, at).addingTimeInterval(-2 * 86_400),
      end: max(occurrence, at).addingTimeInterval(2 * 86_400),
      calendars: calendars)
    return store.events(matching: predicate).first {
      $0.eventIdentifier == id && abs($0.occurrenceDate.timeIntervalSince(occurrence)) < 1
    }
  }

  private func write(
    _ arguments: [String: Any], removes: Bool = false,
    _ body: (EKEvent, Bool) throws -> EKEvent?
  ) -> [String: Any] {
    guard let event = find(arguments) else { return ["outcome": "gone"] }
    if appleEventLock(event) != nil { return ["outcome": "notAllowed"] }
    guard appleEventVersion(event) == arguments["version"] as? String else {
      return ["outcome": "changedElsewhere", "event": shape(event) ?? NSNull()]
    }
    let all = arguments["span"] as? String == "all" && (event.hasRecurrenceRules || event.isDetached)
    do {
      let written = try body(event, all)
      if removes { return ["outcome": "done"] }
      guard let written else { return ["outcome": "refused"] }
      written.refresh()
      return ["outcome": "done", "version": appleEventVersion(written)]
    } catch let error as EKError {
      switch error.code {
      case .calendarReadOnly, .calendarIsImmutable, .eventNotMutable, .calendarDoesNotAllowEvents,
        .invitesCannotBeMoved:
        return ["outcome": "notAllowed"]
      case .eventStoreNotAuthorized:
        return ["outcome": "needsPermission"]
      default:
        return ["outcome": "refused"]
      }
    } catch {
      return ["outcome": "refused"]
    }
  }

  private static func millis(_ value: Any?) -> TimeInterval? {
    (value as? NSNumber).map { $0.doubleValue / 1000 }
  }

  private static func date(_ value: Any?) -> Date? {
    millis(value).map(Date.init(timeIntervalSince1970:))
  }

  /// `YYYY-MM-DD`'s midnight in this device's calendar, where Calendar keeps
  /// all-day events.
  private static func day(_ value: Any?) -> Date? {
    guard let text = value as? String else { return nil }
    let parts = text.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return Calendar.current.date(
      from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
  }

  /// The last second before [end], an exclusive all-day end, as EventKit
  /// ends an all-day event.
  private static func lastMoment(_ end: Date) -> Date { end.addingTimeInterval(-1) }
}
