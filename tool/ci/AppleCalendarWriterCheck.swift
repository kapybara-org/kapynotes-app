import EventKit
import Foundation

// Checks AppleCalendarWriter (ios/Runner/AppleCalendarWriter.swift, the same
// file as the Mac's) against a scratch calendar it makes and removes, on an
// iPhone simulator: tool/ci/apple_calendar_writer.sh builds
// and runs it. Each check prints `ok` or `FAIL`, and the last line says
// whether all passed. It touches no calendar but its own.

@main
struct AppleCalendarWriterCheck {
  static func main() {
    var check = Check()
    check.run()
    print("calendar writer: \(check.failures == 0 ? "passed" : "\(check.failures) failed")")
    exit(check.failures == 0 ? 0 : 1)
  }
}

struct Check {
  static let prefix = "Kapy Notes writer check"
  let store = EKEventStore()
  var failures = 0
  var calendar: EKCalendar!
  var writer: AppleCalendarWriter!

  mutating func run() {
    let status = EKEventStore.authorizationStatus(for: .event)
    guard status == .fullAccess else {
      fail("access", "calendar access is \(status.rawValue), not full")
      return
    }
    for old in store.calendars(for: .event) where old.title.hasPrefix(Self.prefix) {
      try? store.removeCalendar(old, commit: true)
    }
    guard
      let source = store.sources.first(where: { $0.sourceType == .local })
        ?? store.defaultCalendarForNewEvents?.source
    else {
      fail("scratch calendar", "no source to make it in")
      return
    }
    calendar = EKCalendar(for: .event, eventStore: store)
    calendar.title = "\(Self.prefix) \(UUID().uuidString.prefix(8))"
    calendar.source = source
    do {
      try store.saveCalendar(calendar, commit: true)
    } catch {
      fail("scratch calendar", "\(error)")
      return
    }
    defer { try? store.removeCalendar(calendar, commit: true) }
    writer = AppleCalendarWriter(store: store) { event in
      ["id": event.eventIdentifier ?? "", "title": event.title ?? ""]
    }
    let checks: [(String, (inout Check) throws -> Void)] = [
      ("locks", { try $0.locks() }),
      ("changes one event", { try $0.changesOne() }),
      ("changes an all-day event", { try $0.changesAllDay() }),
      ("never overwrites a change made elsewhere", { try $0.changedElsewhere() }),
      ("never deletes over a change made elsewhere", { try $0.deleteChangedElsewhere() }),
      ("says when the event is gone", { try $0.gone() }),
      ("deletes one event", { try $0.deletesOne() }),
      ("changes one of a series", { try $0.changesOneOfSeries() }),
      ("changes all of a series", { try $0.changesAllOfSeries() }),
      ("deletes one of a series", { try $0.deletesOneOfSeries() }),
      ("deletes all of a series", { try $0.deletesAllOfSeries() }),
      ("keeps all of a series on its day in its own zone", { try $0.keepsSeriesDay() }),
    ]
    for (index, (name, body)) in checks.enumerated() {
      day = index * 40
      let before = failures
      do {
        try body(&self)
      } catch {
        fail(name, "threw \(error)")
      }
      if failures == before { print("ok \(name)") }
    }
  }

  /// Each check's own stretch of days, so none reads another's events.
  var day = 0

  var base: Date {
    let tomorrow = Calendar.current.date(byAdding: .day, value: 1 + day, to: Date())!
    return Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: tomorrow)!
  }

  mutating func fail(_ name: String, _ why: String) {
    failures += 1
    print("FAIL \(name): \(why)")
  }

  mutating func expect(_ ok: Bool, _ name: String, _ why: @autoclosure () -> String) {
    if !ok { fail(name, why()) }
  }

  func event(
    _ title: String, at start: Date, weekly count: Int? = nil, in zone: TimeZone? = nil
  ) throws -> EKEvent {
    let event = EKEvent(eventStore: store)
    event.calendar = calendar
    event.title = title
    if let zone { event.timeZone = zone }
    event.startDate = start
    event.endDate = start.addingTimeInterval(3600)
    if let count {
      event.addRecurrenceRule(
        EKRecurrenceRule(
          recurrenceWith: .weekly, interval: 1, end: EKRecurrenceEnd(occurrenceCount: count)))
    }
    try store.save(event, span: .futureEvents, commit: true)
    return event
  }

  /// The events of this check's stretch, by start.
  func events() -> [EKEvent] {
    let predicate = store.predicateForEvents(
      withStart: base.addingTimeInterval(-86_400), end: base.addingTimeInterval(36 * 86_400),
      calendars: [calendar])
    return store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
  }

  func titles(_ events: [EKEvent]) -> [String] { events.map { $0.title ?? "" } }

  func starts(_ events: [EKEvent]) -> [Date] { events.map { $0.startDate! } }

  static func millis(_ date: Date) -> NSNumber {
    NSNumber(value: Int64((date.timeIntervalSince1970 * 1000).rounded()))
  }

  func target(_ event: EKEvent, span: String = "one") -> [String: Any] {
    var arguments: [String: Any] = [
      "calendar": calendar.calendarIdentifier,
      "id": event.eventIdentifier ?? "",
      "atMillis": Self.millis(event.startDate),
      "version": appleEventVersion(event),
      "span": span,
    ]
    if event.hasRecurrenceRules || event.isDetached {
      arguments["occurrenceMillis"] = Self.millis(event.occurrenceDate)
    }
    return arguments
  }

  func change(
    _ event: EKEvent, title: String, by shift: TimeInterval, span: String = "one"
  ) -> [String: Any] {
    target(event, span: span).merging([
      "title": title,
      "location": "Room 4",
      "allDay": false,
      "startMillis": Self.millis(event.startDate.addingTimeInterval(shift)),
      "endMillis": Self.millis(event.endDate.addingTimeInterval(shift)),
      "shiftMillis": NSNumber(value: Int64(shift * 1000)),
      "lengthMillis": NSNumber(value: Int64(event.endDate.timeIntervalSince(event.startDate) * 1000)),
    ]) { _, new in new }
  }

  mutating func locks() throws {
    let name = "locks"
    expect(appleCalendarLock(calendar) == nil, name, "the scratch calendar is locked")
    let own = try event("Lunch", at: base)
    expect(appleEventLock(own) == nil, name, "an event of one's own is locked")
    for birthdays in store.calendars(for: .event) where birthdays.type == .birthday {
      expect(appleCalendarLock(birthdays) == "holidays", name, "birthdays aren't holidays")
    }
    for subscribed in store.calendars(for: .event) where subscribed.type == .subscription {
      expect(appleCalendarLock(subscribed) == "subscribed", name, "a subscription isn't subscribed")
    }
  }

  mutating func changesOne() throws {
    let name = "changes one event"
    let original = try event("Standup", at: base)
    let version = appleEventVersion(original)
    let answer = writer.change(change(original, title: "Standup moved", by: 3600))
    expect(answer["outcome"] as? String == "done", name, "answered \(answer)")
    let read = store.event(withIdentifier: original.eventIdentifier)
    expect(read?.title == "Standup moved", name, "title is \(read?.title ?? "nil")")
    expect(read?.location == "Room 4", name, "location is \(read?.location ?? "nil")")
    expect(read?.startDate == base.addingTimeInterval(3600), name, "start is \(String(describing: read?.startDate))")
    expect(answer["version"] as? String != version, name, "the version didn't move")
    expect(read.map(appleEventVersion) == answer["version"] as? String, name, "the version isn't the read one's")
  }

  mutating func changesAllDay() throws {
    let name = "changes an all-day event"
    let original = try event("Offsite", at: base)
    let start = Calendar.current.startOfDay(for: base.addingTimeInterval(2 * 86_400))
    let text: (Date) -> String = {
      let parts = Calendar.current.dateComponents([.year, .month, .day], from: $0)
      return String(format: "%04ld-%02ld-%02ld", parts.year!, parts.month!, parts.day!)
    }
    var arguments = change(original, title: "Offsite", by: 0)
    arguments["allDay"] = true
    arguments["startDay"] = text(start)
    arguments["endDay"] = text(Calendar.current.date(byAdding: .day, value: 2, to: start)!)
    let answer = writer.change(arguments)
    expect(answer["outcome"] as? String == "done", name, "answered \(answer)")
    let read = store.event(withIdentifier: original.eventIdentifier)
    expect(read?.isAllDay == true, name, "it isn't all day")
    expect(read?.startDate == start, name, "start is \(String(describing: read?.startDate))")
    let days = read.flatMap { Calendar.current.dateComponents([.day], from: start, to: $0.endDate).day }
    expect(days == 1, name, "it ends \(String(describing: read?.endDate)), not on its second day")
  }

  mutating func changedElsewhere() throws {
    let name = "never overwrites a change made elsewhere"
    let original = try event("Dentist", at: base)
    let arguments = change(original, title: "Dentist moved", by: 3600)
    original.title = "Dentist, changed elsewhere"
    try store.save(original, span: .thisEvent, commit: true)
    let answer = writer.change(arguments)
    expect(answer["outcome"] as? String == "changedElsewhere", name, "answered \(answer)")
    let event = answer["event"] as? [String: Any]
    expect(event?["title"] as? String == "Dentist, changed elsewhere", name, "sent \(String(describing: event))")
    let read = store.event(withIdentifier: original.eventIdentifier)
    expect(read?.title == "Dentist, changed elsewhere", name, "title is \(read?.title ?? "nil")")
    expect(read?.startDate == base, name, "it moved")
  }

  mutating func deleteChangedElsewhere() throws {
    let name = "never deletes over a change made elsewhere"
    let original = try event("Gym", at: base)
    let arguments = target(original)
    original.location = "Pool"
    try store.save(original, span: .thisEvent, commit: true)
    let answer = writer.delete(arguments)
    expect(answer["outcome"] as? String == "changedElsewhere", name, "answered \(answer)")
    expect(store.event(withIdentifier: original.eventIdentifier) != nil, name, "it was deleted")
  }

  mutating func gone() throws {
    let name = "says when the event is gone"
    let original = try event("Call", at: base)
    let arguments = change(original, title: "Call moved", by: 3600)
    try store.remove(original, span: .thisEvent, commit: true)
    let answer = writer.change(arguments)
    expect(answer["outcome"] as? String == "gone", name, "answered \(answer)")
    expect(events().isEmpty, name, "something came back")
  }

  mutating func deletesOne() throws {
    let name = "deletes one event"
    let original = try event("Haircut", at: base)
    let answer = writer.delete(target(original))
    expect(answer["outcome"] as? String == "done", name, "answered \(answer)")
    expect(events().isEmpty, name, "it's still there")
  }

  mutating func changesOneOfSeries() throws {
    let name = "changes one of a series"
    _ = try event("Review", at: base, weekly: 4)
    let before = events()
    guard before.count == 4 else { return fail(name, "the series has \(before.count)") }
    let answer = writer.change(change(before[1], title: "Review moved", by: 3600))
    expect(answer["outcome"] as? String == "done", name, "answered \(answer)")
    let after = events()
    let titled = titles(after)
    expect(titled == ["Review", "Review moved", "Review", "Review"], name, "titles are \(titled)")
    let moved = starts(before).enumerated().map { $0 == 1 ? $1.addingTimeInterval(3600) : $1 }
    let started = starts(after)
    expect(started == moved, name, "starts are \(started)")
  }

  mutating func changesAllOfSeries() throws {
    let name = "changes all of a series"
    _ = try event("Planning", at: base, weekly: 4)
    let before = events()
    guard before.count == 4 else { return fail(name, "the series has \(before.count)") }
    let answer = writer.change(change(before[2], title: "Planning moved", by: 1800, span: "all"))
    expect(answer["outcome"] as? String == "done", name, "answered \(answer)")
    let after = events()
    let titled = titles(after)
    expect(titled == Array(repeating: "Planning moved", count: 4), name, "titles are \(titled)")
    let moved = starts(before).map { $0.addingTimeInterval(1800) }
    let started = starts(after)
    expect(started == moved, name, "starts are \(started)")
  }

  mutating func deletesOneOfSeries() throws {
    let name = "deletes one of a series"
    _ = try event("Yoga", at: base, weekly: 4)
    let before = events()
    guard before.count == 4 else { return fail(name, "the series has \(before.count)") }
    let answer = writer.delete(target(before[1]))
    expect(answer["outcome"] as? String == "done", name, "answered \(answer)")
    let after = starts(events())
    expect(after == starts([before[0], before[2], before[3]]), name, "left \(after)")
  }

  mutating func deletesAllOfSeries() throws {
    let name = "deletes all of a series"
    _ = try event("Choir", at: base, weekly: 4)
    let before = events()
    guard before.count == 4 else { return fail(name, "the series has \(before.count)") }
    let answer = writer.delete(target(before[2], span: "all"))
    expect(answer["outcome"] as? String == "done", name, "answered \(answer)")
    let left = starts(events())
    expect(left.isEmpty, name, "left \(left)")
  }

  /// A weekly 22:30 in New York is the next day in much of the world: all of
  /// it moves within its own day there, never onto the next, whatever the
  /// phone's own zone.
  mutating func keepsSeriesDay() throws {
    let name = "keeps all of a series on its day in its own zone"
    let newYork = TimeZone(identifier: "America/New_York")!
    var there = Calendar(identifier: .gregorian)
    there.timeZone = newYork
    let late = there.date(bySettingHour: 22, minute: 30, second: 0, of: base)!
    _ = try event("Late call", at: late, weekly: 4, in: newYork)
    let before = events()
    guard before.count == 4 else { return fail(name, "the series has \(before.count)") }
    let midnight = writer.change(change(before[1], title: "Late call moved", by: 5400, span: "all"))
    expect(midnight["outcome"] as? String == "refused", name, "past midnight answered \(midnight)")
    let kept = events()
    let keptTitles = titles(kept)
    expect(keptTitles == Array(repeating: "Late call", count: 4), name, "titles are \(keptTitles)")
    let keptStarts = starts(kept)
    let started = starts(before)
    expect(keptStarts == started, name, "starts are \(keptStarts)")
    let answer = writer.change(change(before[1], title: "Late call earlier", by: -4 * 3600, span: "all"))
    expect(answer["outcome"] as? String == "done", name, "earlier answered \(answer)")
    let after = events()
    let titled = titles(after)
    expect(titled == Array(repeating: "Late call earlier", count: 4), name, "titles are \(titled)")
    let moved = started.map { $0.addingTimeInterval(-4 * 3600) }
    let afterStarts = starts(after)
    expect(afterStarts == moved, name, "starts are \(afterStarts)")
  }
}
