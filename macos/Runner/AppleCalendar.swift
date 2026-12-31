import AppKit
import EventKit
import FlutterMacOS
import Foundation

/// Backs the `kapynotes/calendar` channel: the Mac's own calendars through
/// EventKit (lib/calendar/apple_calendar.dart).
///
/// `status` and `request` answer `allowed`, `denied`, `notAsked` or
/// `restricted`; `request` shows macOS's question the first time. `calendars`
/// lists every event calendar with the account System Settings files it
/// under, and `events` reads the events of some calendars between two
/// instants. While Dart is `watch`ing, EventKit's change notice is passed on
/// as `changed`, with nothing in it: Dart reads again. Nothing is kept here.
/// `change` and `delete` write one event, or all of a series, over the
/// version Dart read (AppleCalendarWriter.swift); nothing in the app calls
/// them yet.
///
/// `add` is Add to calendar (lib/calendar/add_to_calendar.dart): it opens the
/// .ics file at `path`, which Dart wrote in the app's own temporary folder,
/// with Calendar, which asks the person where to add the event. The app
/// writes nothing to a calendar and needs no access for it.
final class AppleCalendar {
  static let channelName = "kapynotes/calendar"

  private let channel: FlutterMethodChannel
  private var store = EKEventStore()
  private var observer: NSObjectProtocol?
  private let queue = DispatchQueue(label: "kapynotes.calendar", qos: .userInitiated)
  private static let iso = ISO8601DateFormatter()

  private init(channel: FlutterMethodChannel) {
    self.channel = channel
  }

  static func register(with messenger: FlutterBinaryMessenger) -> AppleCalendar {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    let calendar = AppleCalendar(channel: channel)
    channel.setMethodCallHandler { [weak calendar] call, result in
      guard let calendar else {
        result(FlutterMethodNotImplemented)
        return
      }
      calendar.handle(call, result)
    }
    return calendar
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let reply: (Any?) -> Void = { value in DispatchQueue.main.async { result(value) } }
    switch call.method {
    case "status":
      reply(Permissions.calendars())
    case "request":
      request(reply)
    case "calendars":
      guard Permissions.calendars() == "allowed" else {
        reply([Any]())
        return
      }
      queue.async { reply(self.calendars()) }
    case "events":
      guard Permissions.calendars() == "allowed" else {
        reply([Any]())
        return
      }
      let arguments = call.arguments as? [String: Any] ?? [:]
      let ids = Set(arguments["calendars"] as? [String] ?? [])
      guard
        let start = (arguments["start"] as? String).flatMap(AppleCalendar.iso.date(from:)),
        let end = (arguments["end"] as? String).flatMap(AppleCalendar.iso.date(from:)),
        start < end
      else {
        reply(FlutterError(code: "failed", message: "no window", details: nil))
        return
      }
      queue.async { reply(self.events(ids, start, end)) }
    case "add":
      add((call.arguments as? [String: Any])?["path"] as? String, reply)
    case "change", "delete":
      guard Permissions.calendars() == "allowed" else {
        reply(["outcome": "needsPermission"])
        return
      }
      let arguments = call.arguments as? [String: Any] ?? [:]
      queue.async {
        let writer = AppleCalendarWriter(store: self.store, shape: self.shape)
        reply(call.method == "change" ? writer.change(arguments) : writer.delete(arguments))
      }
    case "watch":
      watch()
      result(nil)
    case "unwatch":
      unwatch()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Opens the .ics file at [path] with Calendar, or with whatever opens
  /// calendar files here when Calendar is missing. Answers whether it opened.
  private func add(_ path: String?, _ reply: @escaping (Any?) -> Void) {
    guard let path, path.hasSuffix(".ics"), FileManager.default.fileExists(atPath: path) else {
      reply(false)
      return
    }
    let file = URL(fileURLWithPath: path)
    guard
      let calendar = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal")
    else {
      reply(NSWorkspace.shared.open(file))
      return
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    NSWorkspace.shared.open([file], withApplicationAt: calendar, configuration: configuration) {
      _, error in
      reply(error == nil)
    }
  }

  /// Full access on macOS 14 and later; before that, the one kind there was.
  /// A fresh store afterwards, so the answer counts at once.
  private func request(_ reply: @escaping (Any?) -> Void) {
    let answered: (Bool, Error?) -> Void = { [weak self] _, _ in
      DispatchQueue.main.async {
        guard let self else { return }
        let watching = self.observer != nil
        self.unwatch()
        self.store = EKEventStore()
        if watching { self.watch() }
        reply(Permissions.calendars())
      }
    }
    if #available(macOS 14.0, *) {
      store.requestFullAccessToEvents(completion: answered)
    } else {
      store.requestAccess(to: .event, completion: answered)
    }
  }

  private func calendars() -> [[String: Any]] {
    store.calendars(for: .event).map { calendar in
      [
        "id": calendar.calendarIdentifier,
        "name": calendar.title,
        "color": orNull(hex(calendar.color)),
        "group": calendar.source?.title ?? "",
        "groupKind": groupKind(calendar.source?.sourceType),
        "lock": orNull(appleCalendarLock(calendar)),
      ]
    }
  }

  private func events(_ ids: Set<String>, _ start: Date, _ end: Date) -> [[String: Any]] {
    let calendars = store.calendars(for: .event).filter { ids.contains($0.calendarIdentifier) }
    guard !calendars.isEmpty else { return [] }
    let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
    return store.events(matching: predicate).compactMap(shape)
  }

  /// One event as `{calendar, id, occurrence, title, start, end, allDay,
  /// startDay, endDay, location, url, notes, cancelled, organizer,
  /// attendees, sharedId, lock, version}`. An occurrence of a repeating
  /// event shares the series' id, and `occurrence` is the start the series
  /// gave it. `sharedId`
  /// is the id the calendar's server gives the event, which other calendars
  /// with the same event know it by. An all-day event also
  /// carries its dates as Calendar shows them, `YYYY-MM-DD`, the end
  /// exclusive: Calendar keeps all-day events floating, in the Mac's own
  /// calendar, so they're read there and never through an instant.
  private func shape(_ event: EKEvent) -> [String: Any]? {
    guard let id = event.eventIdentifier, let calendar = event.calendar else { return nil }
    let repeats = event.hasRecurrenceRules || event.isDetached
    return [
      "calendar": calendar.calendarIdentifier,
      "id": id,
      "occurrence": repeats ? appleImportDate(event.occurrenceDate) : NSNull(),
      "title": event.title ?? "",
      "start": appleImportDate(event.startDate),
      "end": appleImportDate(event.endDate),
      "allDay": event.isAllDay,
      "startDay": event.isAllDay ? day(event.startDate) : NSNull(),
      "endDay": event.isAllDay ? day(event.endDate, after: true) : NSNull(),
      "location": orNull(event.location),
      "url": orNull(event.url?.absoluteString),
      "notes": orNull(event.notes),
      "cancelled": event.status == .canceled,
      "organizer": orNull(event.organizer.map(person)),
      "attendees": (event.attendees ?? []).map(person),
      "sharedId": orNull(event.calendarItemExternalIdentifier),
      "lock": orNull(appleEventLock(event)),
      "version": appleEventVersion(event),
    ]
  }

  /// The date [date] falls on in the Mac's calendar. With [after], the day
  /// after the one its last moment falls on: EventKit ends an all-day event
  /// at the last second of its last day, or at the next midnight.
  private func day(_ date: Date, after: Bool = false) -> Any {
    let calendar = Calendar.current
    var day = calendar.startOfDay(for: after ? date.addingTimeInterval(-1) : date)
    if after, let next = calendar.date(byAdding: .day, value: 1, to: day) { day = next }
    let parts = calendar.dateComponents([.year, .month, .day], from: day)
    guard let year = parts.year, let month = parts.month, let dayOfMonth = parts.day else {
      return NSNull()
    }
    return String(format: "%04ld-%02ld-%02ld", year, month, dayOfMonth)
  }

  private func person(_ participant: EKParticipant) -> [String: Any] {
    let link = participant.url.absoluteString
    let email = link.lowercased().hasPrefix("mailto:") ? String(link.dropFirst(7)) : nil
    let status: String
    switch participant.participantStatus {
    case .accepted: status = "accepted"
    case .declined: status = "declined"
    case .tentative: status = "tentative"
    default: status = "none"
    }
    return [
      "name": orNull(participant.name),
      "email": orNull(email),
      "status": status,
      "self": participant.isCurrentUser,
      "room": participant.participantType == .room || participant.participantType == .resource,
    ]
  }

  private func groupKind(_ type: EKSourceType?) -> String {
    switch type {
    case .local: return "local"
    case .calDAV: return "calDAV"
    case .exchange: return "exchange"
    case .subscribed: return "subscribed"
    case .birthdays: return "birthdays"
    default: return "other"
    }
  }

  private func hex(_ color: NSColor?) -> String? {
    guard let rgb = color?.usingColorSpace(.sRGB) else { return nil }
    let r = Int((rgb.redComponent * 255).rounded())
    let g = Int((rgb.greenComponent * 255).rounded())
    let b = Int((rgb.blueComponent * 255).rounded())
    return String(format: "#%02X%02X%02X", r, g, b)
  }

  private func watch() {
    guard observer == nil else { return }
    observer = NotificationCenter.default.addObserver(
      forName: .EKEventStoreChanged, object: store, queue: .main
    ) { [weak self] _ in
      self?.channel.invokeMethod("changed", arguments: nil)
    }
  }

  private func unwatch() {
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
  }
}
