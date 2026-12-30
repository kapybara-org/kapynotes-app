import EventKit
import EventKitUI
import Flutter
import Foundation
import UIKit

/// Backs the `kapynotes/calendar` channel: the iPhone's own calendars through
/// EventKit (lib/calendar/apple_calendar.dart). The same channel as
/// macos/Runner/AppleCalendar.swift, which this copies but for the colours and
/// the system's version checks.
///
/// `status` and `request` answer `allowed`, `denied`, `notAsked` or
/// `restricted`; `request` shows iOS's question the first time. `calendars`
/// lists every event calendar with the account System Settings files it
/// under, and `events` reads the events of some calendars between two
/// instants. While Dart is `watch`ing, EventKit's change notice is passed on
/// as `changed`, with nothing in it: Dart reads again. Nothing is kept here.
/// `change` and `delete` write one event, or all of a series, over the
/// version Dart read (AppleCalendarWriter.swift); nothing in the app calls
/// them yet.
///
/// `add` is Add to calendar (lib/calendar/add_to_calendar.dart): Apple's own
/// event editor over the app, filled in with `{title, notes, startMillis,
/// endMillis, allDay}`, where the person saves or cancels. The app writes
/// nothing. From iOS 17 the editor runs outside the app and needs no calendar
/// access; before that it needs the access the Calendar may already have, and
/// `canAdd` says which.
final class AppleCalendar {
  static let channelName = "kapynotes/calendar"

  private let channel: FlutterMethodChannel
  private var store = EKEventStore()
  private var observer: NSObjectProtocol?
  private let queue = DispatchQueue(label: "kapynotes.calendar", qos: .userInitiated)
  private var editor: EventEditor?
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
    case "canAdd":
      result(AppleCalendar.canAdd())
    case "add":
      add(call.arguments as? [String: Any] ?? [:], result)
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

  /// Whether Apple's event editor opens without asking: always from iOS 17,
  /// and before that only with calendar access already given.
  private static func canAdd() -> Bool {
    if #available(iOS 17.0, *) { return true }
    return Permissions.calendars() == "allowed"
  }

  /// Presents Apple's event editor with the event filled in, on a store of
  /// its own so the reader's is left alone. Answers true once it's on screen.
  /// An all-day end comes as the next midnight, which EventKit would show as
  /// a second day, so it ends a second before.
  private func add(_ arguments: [String: Any], _ result: @escaping FlutterResult) {
    guard
      AppleCalendar.canAdd(),
      let start = (arguments["startMillis"] as? NSNumber).map(AppleCalendar.date),
      let end = (arguments["endMillis"] as? NSNumber).map(AppleCalendar.date),
      start <= end,
      let presenter = AppleCalendar.topViewController()
    else {
      result(false)
      return
    }
    let editStore = EKEventStore()
    let event = EKEvent(eventStore: editStore)
    event.title = arguments["title"] as? String
    event.notes = arguments["notes"] as? String
    let allDay = arguments["allDay"] as? Bool ?? false
    event.isAllDay = allDay
    event.startDate = start
    event.endDate = allDay ? max(start, end.addingTimeInterval(-1)) : end
    if Permissions.calendars() == "allowed" {
      event.calendar = editStore.defaultCalendarForNewEvents
    }
    let controller = EKEventEditViewController()
    controller.eventStore = editStore
    controller.event = event
    let editor = EventEditor { [weak self] in self?.editor = nil }
    self.editor = editor
    controller.editViewDelegate = editor
    presenter.present(controller, animated: true)
    result(true)
  }

  private static func date(_ millis: NSNumber) -> Date {
    Date(timeIntervalSince1970: millis.doubleValue / 1000)
  }

  /// Whatever is on screen, so the editor opens over a sheet it came from.
  private static func topViewController() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
      ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }

  /// Full access on iOS 17 and later; before that, the one kind there was.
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
    if #available(iOS 17.0, *) {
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
        "color": orNull(hex(calendar.cgColor.map(UIColor.init(cgColor:)))),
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
  /// exclusive: Calendar keeps all-day events floating, in the phone's own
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

  /// The date [date] falls on in the phone's calendar. With [after], the day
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

  private func hex(_ color: UIColor?) -> String? {
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    guard let color, color.getRed(&red, green: &green, blue: &blue, alpha: nil) else {
      return nil
    }
    func channel(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
    return String(format: "#%02X%02X%02X", channel(red), channel(green), channel(blue))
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

/// Closes Apple's event editor however the person leaves it: saved, deleted
/// or cancelled. Held by [AppleCalendar] while the editor is open, since the
/// editor's delegate is weak.
private final class EventEditor: NSObject, EKEventEditViewDelegate {
  private let done: () -> Void

  init(done: @escaping () -> Void) {
    self.done = done
  }

  func eventEditViewController(
    _ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction
  ) {
    controller.dismiss(animated: true)
    done()
  }
}
