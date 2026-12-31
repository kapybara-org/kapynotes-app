import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_copies.dart';
import '../../calendar/calendar_model.dart';
import '../../calendar/calendar_region.dart';
import '../../calendar/calendar_source.dart';
import '../../calendar/calendar_writer.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../core/platform.dart';
import '../context_menu.dart';
import '../tasks/task_place.dart';
import 'calendar_parts.dart';
import 'change_events_sheet.dart';
import 'event_editor.dart' show calendarChanging;

/// How long a change can be taken back, and how long a delete waits before
/// it goes to the calendar.
const calendarUndoTime = Duration(seconds: 10);

/// Addresses the person signed in with on accounts connected here. A
/// meeting that only lists those has no guest to ask about, and no count.
Iterable<String> ownAddresses(CalendarSource source) => [
  for (final account in source.accounts) account.label,
];

/// Changes the event [shown] to [to], wherever a person changed it: a drag,
/// a resize, or an edit in its details. The copy the person can change
/// takes it ([copyToChange]); an account's first change asks first; a
/// repeating event asks which; guests are asked about. Then it's written
/// over the version it was read at, and the toast says what happened, with
/// Undo for [calendarUndoTime]. Nothing is queued or tried again on its own.
/// From the start until its calendar answers, it waits at [to]
/// ([CalendarSource.startChanging]), and nothing else changes it; when it
/// isn't changed, it goes back to where its calendar has it before the line
/// says why.
Future<void> changeCalendarEvent(
  BuildContext context,
  CalendarSource source,
  CalendarEvent shown,
  CalendarChange to,
) async {
  if (!source.changesEvents || source.isChanging(shown)) return;
  final region = CalendarRegion.of(context);
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  final target = copyToChange(shown);
  if (target == null) {
    _say(overlay, cantChangeLine(source, shown));
    return;
  }
  source.startChanging(shown, to);
  final ({CalendarWriteResult result, CalendarSpan span, bool tell})? written;
  try {
    written = await _write(context, source, shown, target, to);
  } finally {
    source.stopChanging(shown);
  }
  if (written == null) return;
  final (:result, :span, :tell) = written;
  if (result.outcome != CalendarWriteOutcome.done) {
    _sayWhy(
      overlay,
      source,
      target,
      result,
      tryAgain: () {
        if (context.mounted) {
          changeCalendarEvent(context, source, result.event ?? shown, to);
        }
      },
    );
    return;
  }
  final what = changedLine(region, target, to);
  final told =
      tell && target.guests(ownAddresses(source)) > 0 && target.organizing;
  TaskUndo.offer(
    overlay,
    told ? '$what. Guests were told.' : what,
    () async {
      final now = source.latest(target) ?? target;
      final was = CalendarChange.of(target);
      if (!source.startChanging(now, was)) return;
      final CalendarWriteResult back;
      try {
        back = await source.change(now, was, span: span, tellGuests: tell);
      } finally {
        source.stopChanging(now);
      }
      if (back.outcome != CalendarWriteOutcome.done) {
        _sayWhy(overlay, source, now, back);
      }
    },
    lifetime: calendarUndoTime,
    note: told ? 'Guests get told again.' : null,
  );
}

/// Deletes the event [shown], after asking which of a series and whether
/// to cancel it for its guests, while nothing else changes it. It leaves
/// the page at once, and goes to its calendar only once its Undo is gone.
Future<void> deleteCalendarEvent(
  BuildContext context,
  CalendarSource source,
  CalendarEvent shown,
) async {
  if (!source.changesEvents || source.isChanging(shown)) return;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  final target = copyToChange(shown);
  if (target == null) {
    _say(overlay, cantChangeLine(source, shown));
    return;
  }
  source.startChanging(shown, null);
  final ({CalendarSpan span, bool tell})? asked;
  try {
    asked = await _deleteAsks(context, source, target);
  } finally {
    source.stopChanging(shown);
  }
  if (asked == null) return;
  final (:span, :tell) = asked;
  source.hold(shown);
  var undone = false;
  TaskUndo.offer(
    overlay,
    'Deleted',
    () {
      undone = true;
      source.release(shown);
    },
    lifetime: calendarUndoTime,
    onGone: () async {
      if (undone) return;
      final result = await source.delete(target, span: span, tellGuests: tell);
      source.release(shown);
      if (result.outcome != CalendarWriteOutcome.done &&
          result.outcome != CalendarWriteOutcome.gone) {
        _sayWhy(overlay, source, target, result);
      }
    },
  );
}

/// The questions a change to [shown] asks, with its old place showing
/// while each is open, then the write: null when the person doesn't go on.
Future<({CalendarWriteResult result, CalendarSpan span, bool tell})?> _write(
  BuildContext context,
  CalendarSource source,
  CalendarEvent shown,
  CalendarEvent target,
  CalendarChange to,
) async {
  Future<T> ask<T>(Future<T> Function() question) async {
    source.askingAbout(shown, true);
    try {
      return await question();
    } finally {
      source.askingAbout(shown, false);
    }
  }

  if (!context.mounted || !await _allowed(context, source, target, ask)) {
    return null;
  }
  if (!context.mounted) return null;
  final asked = await _spanOf(context, target, to, ask);
  if (asked == null || !context.mounted) return null;
  var span = asked;
  final timeMoved =
      to.start != target.start ||
      to.end != target.end ||
      to.allDay != target.allDay;
  final tell = await _tellGuests(
    context,
    source,
    target,
    timeMoved ? 'about the new time?' : 'about the change?',
    timeMoved ? 'about the new time.' : 'about the change.',
    ask,
  );
  if (tell == null) return null;
  var result = await source.change(target, to, span: span, tellGuests: tell);
  if (result.otherDay && span == CalendarSpan.all && context.mounted) {
    final one = await ask(
      () => Toast.ask(
        context,
        seriesDayLine(result.zone),
        icon: KapyIcons.calendarOutlined,
        no: 'Cancel',
        yes: 'Move this one',
      ),
    );
    if (one != true || !context.mounted) return null;
    span = CalendarSpan.one;
    result = await source.change(target, to, span: span, tellGuests: tell);
  }
  return (result: result, span: span, tell: tell);
}

/// Which of a series a delete is for, and whether its guests are told:
/// null when the person doesn't go on.
Future<({CalendarSpan span, bool tell})?> _deleteAsks(
  BuildContext context,
  CalendarSource source,
  CalendarEvent target,
) async {
  Future<T> ask<T>(Future<T> Function() question) => question();
  if (!context.mounted || !await _allowed(context, source, target, ask)) {
    return null;
  }
  if (!context.mounted) return null;
  var span = CalendarSpan.one;
  if (target.occurrence != null) {
    final one = await Toast.ask(
      context,
      'Delete this one, or all of them?',
      icon: KapyIcons.calendarOutlined,
      no: 'All of them',
      yes: 'This one',
    );
    if (one == null || !context.mounted) return null;
    span = one ? CalendarSpan.one : CalendarSpan.all;
  }
  final guests = target.guests(ownAddresses(source));
  if (guests == 0 || !target.organizing) return (span: span, tell: false);
  final cancel = await Toast.ask(
    context,
    'Cancel this meeting for ${_guestsWord(target, guests)}?',
    icon: KapyIcons.groupOutlined,
    no: 'Keep it',
    yes: 'Cancel meeting',
  );
  return cancel == true ? (span: span, tell: true) : null;
}

/// A question asked about a change, while its old place shows.
typedef _Ask = Future<T> Function<T>(Future<T> Function() question);

/// What the toast says a change did: where it moved, its new times, or
/// that it changed.
String changedLine(
  CalendarRegion region,
  CalendarEvent from,
  CalendarChange to,
) {
  final same =
      to.title == from.title &&
      to.location == from.location &&
      to.allDay == from.allDay;
  if (!same) return 'Changed';
  final start = to.allDay ? to.start : to.start.toLocal();
  final end = to.allDay ? to.end : to.end.toLocal();
  if (to.end.difference(to.start) == from.end.difference(from.start)) {
    return to.allDay
        ? 'Moved to ${shortDate(start)}'
        : 'Moved to ${shortWeekday(start)} ${region.time(start)}';
  }
  if (to.allDay) return 'Changed';
  return 'Now ${region.time(start)} to ${region.time(end)}';
}

/// The one calm line for an event that can't be changed from here.
String cantChangeLine(CalendarSource source, CalendarEvent event) {
  final lock = [event, ...event.copies].map((e) => e.lock).nonNulls.firstOrNull;
  return switch (lock) {
    CalendarLock.organizer =>
      'Only ${_nameOf(event.organizer) ?? 'its organizer'} can change this '
          'meeting.',
    CalendarLock.holidays =>
      "${source.calendarNameOf(event) ?? 'Holidays'} can't be changed.",
    CalendarLock.subscribed =>
      "You subscribed to this calendar, so it can't be changed here.",
    CalendarLock.readOnly ||
    null => 'This calendar is shared with you to read only.',
  };
}

/// How a calendar is named in a line about what it did: its maker's name,
/// or on Android's own calendars, the calendar's.
String calendarNamed(CalendarSource source, CalendarEvent event) =>
    switch (event.kind) {
      CalendarKind.android => source.calendarNameOf(event) ?? 'your calendar',
      _ => event.kind.label,
    };

/// What moving all of a series says when that's another day in the
/// series' own [zone]: its city where the zone names one.
String seriesDayLine(String? zone) {
  final city = zone != null && zone.contains('/')
      ? zone.split('/').last.replaceAll('_', ' ')
      : null;
  final where = city == null
      ? 'in this event’s own time zone'
      : 'in $city, where this event repeats';
  return 'For all of them, that’s another day $where. '
      'You can move only this one, or use your calendar.';
}

/// The line for a change or delete that didn't go through.
String whyNotLine(
  CalendarSource source,
  CalendarEvent event,
  CalendarWriteOutcome outcome,
) {
  final name = calendarNamed(source, event);
  return switch (outcome) {
    CalendarWriteOutcome.changedElsewhere =>
      "This changed in $name, so your change wasn't made.",
    CalendarWriteOutcome.noConnection =>
      "No connection. Your change wasn't made.",
    CalendarWriteOutcome.gone => 'This event is gone from $name.',
    CalendarWriteOutcome.needsPermission =>
      "Kapy Notes can't change this event any more.",
    CalendarWriteOutcome.notAllowed => cantChangeLine(source, event),
    CalendarWriteOutcome.refused ||
    CalendarWriteOutcome.done => "${_capital(name)} didn't take the change.",
  };
}

void _sayWhy(
  OverlayState? overlay,
  CalendarSource source,
  CalendarEvent event,
  CalendarWriteResult result, {
  VoidCallback? tryAgain,
}) {
  final line = whyNotLine(source, event, result.outcome);
  switch (result.outcome) {
    case CalendarWriteOutcome.changedElsewhere || CalendarWriteOutcome.refused
        when tryAgain != null:
      _say(overlay, line, action: 'Try again', onAction: tryAgain);
    case CalendarWriteOutcome.needsPermission:
      final account = source.accountOf(event);
      _say(
        overlay,
        line,
        action: account == null ? null : 'Allow again',
        onAction: account == null
            ? null
            : () async {
                final result = await source.allowChanges(account);
                final said = allowLine(result);
                if (said != null) _say(overlay, said);
              },
      );
    default:
      _say(overlay, line);
  }
}

/// What the first change says when the account wasn't allowed: null once
/// it was.
String? allowLine(CalendarAllowResult result) => switch (result) {
  CalendarAllowResult.allowed => null,
  CalendarAllowResult.needsAdmin =>
    'Your organization has to allow this first. Kapy Notes still shows your '
        'events.',
  CalendarAllowResult.offline => "No connection. Your change wasn't made.",
  CalendarAllowResult.stopped || CalendarAllowResult.denied =>
    'Nothing changed. Your events still show as before.',
};

/// Whether [event]'s account lets it be changed, asking the first time.
Future<bool> _allowed(
  BuildContext context,
  CalendarSource source,
  CalendarEvent event,
  _Ask ask,
) async {
  final account = source.accountOf(event);
  if (account == null) return false;
  if (source.canChange(account)) return true;
  if (!await ask(() => showChangeEventsSheet(context, account))) return false;
  final result = await source.allowChanges(account);
  final line = allowLine(result);
  if (line == null) return true;
  if (context.mounted) {
    _say(Overlay.maybeOf(context, rootOverlay: true), line);
  }
  return false;
}

/// Which of a repeating event [to] is for: this one alone where it moves to
/// another day, which only it can do here. Null when the person doesn't go on.
Future<CalendarSpan?> _spanOf(
  BuildContext context,
  CalendarEvent event,
  CalendarChange to,
  _Ask ask,
) async {
  if (event.occurrence == null) return CalendarSpan.one;
  final otherDay =
      to.allDay != event.allDay ||
      !sameDay(to.allDay ? to.start : to.start.toLocal(), eventStart(event));
  if (otherDay) {
    final one = await ask(
      () => Toast.ask(
        context,
        'Only this one can move to another day here. To move all of them, '
        'use your calendar.',
        icon: KapyIcons.calendarOutlined,
        no: 'Cancel',
        yes: 'Move this one',
      ),
    );
    return one == true ? CalendarSpan.one : null;
  }
  final one = await ask(
    () => Toast.ask(
      context,
      'Change this one, or all of them?',
      icon: KapyIcons.calendarOutlined,
      no: 'All of them',
      yes: 'This one',
    ),
  );
  return switch (one) {
    true => CalendarSpan.one,
    false => CalendarSpan.all,
    null => null,
  };
}

/// Whether to tell [event]'s guests about a change, asked where its
/// calendar leaves that to the app, and said where the calendar tells them
/// itself. True with no one to tell; null when the person cancels.
Future<bool?> _tellGuests(
  BuildContext context,
  CalendarSource source,
  CalendarEvent event,
  String about,
  String aboutSaid,
  _Ask ask,
) async {
  final guests = event.guests(ownAddresses(source));
  if (guests == 0 || !event.organizing) return true;
  final account = source.accountOf(event);
  final writer = account == null ? null : source.writerOf(account);
  final who = _guestsWord(event, guests);
  final question = writer?.guestNotice == CalendarGuestNotice.byCalendar
      ? 'Your calendar tells $who $aboutSaid'
      : 'Tell $who $about';
  final send = await ask(
    () => Toast.ask(
      context,
      question,
      icon: KapyIcons.groupOutlined,
      no: 'Cancel',
      yes: 'Send',
    ),
  );
  return send == true ? true : null;
}

/// "3 guests", or the one guest's first name.
String _guestsWord(CalendarEvent event, int guests) {
  if (guests == 1) {
    final one = [?event.organizer, ...event.attendees]
        .where((person) => !person.self && !person.room)
        .map(_nameOf)
        .nonNulls
        .firstOrNull;
    if (one != null) return one;
  }
  return guests == 1 ? '1 guest' : '$guests guests';
}

String? _nameOf(CalendarPerson? person) {
  final name = person?.name?.trim();
  if (name != null && name.isNotEmpty) return name.split(RegExp(r'\s+')).first;
  final email = person?.email?.trim();
  return email == null || email.isEmpty ? null : email;
}

String _capital(String words) =>
    words.isEmpty ? words : words[0].toUpperCase() + words.substring(1);

void _say(
  OverlayState? overlay,
  String line, {
  String? action,
  VoidCallback? onAction,
}) {
  if (overlay == null || !overlay.mounted) return;
  Toast.showOn(
    overlay,
    line,
    action: action,
    onAction: onAction,
    long: action == null,
    whole: true,
  );
}

/// The meeting [event] carried by [by], from where it was picked up to
/// [to], on this device's clock: it keeps its length, and its start snaps
/// to a quarter hour, or for an all-day event, to a whole day. Nothing happens where it was let go where it was
/// picked up.
Future<void> moveCalendarEvent(
  BuildContext context,
  CalendarSource source,
  CalendarEvent event,
  Duration by,
) {
  if (by == Duration.zero) return Future.value();
  if (event.allDay) {
    final days = Duration(
      days: (by.inMinutes / Duration.minutesPerDay).round(),
    );
    if (days == Duration.zero) return Future.value();
    return changeCalendarEvent(
      context,
      source,
      event,
      CalendarChange(
        title: event.title,
        start: event.start.add(days),
        end: event.end.add(days),
        allDay: true,
        location: event.location,
      ),
    );
  }
  final moved = eventStart(event).add(by);
  final quarter = ((moved.hour * 60 + moved.minute) / 15).round() * 15;
  final start = DateTime(moved.year, moved.month, moved.day, 0, quarter);
  final length = event.end.difference(event.start);
  return changeCalendarEvent(
    context,
    source,
    event,
    CalendarChange(
      title: event.title,
      start: start.toUtc(),
      end: start.toUtc().add(length),
      location: event.location,
    ),
  );
}

/// The meeting [event] made to end at [end], on this device's clock,
/// snapped to a quarter hour and at least a quarter hour after its start.
Future<void> resizeCalendarEvent(
  BuildContext context,
  CalendarSource source,
  CalendarEvent event,
  DateTime end,
) {
  final start = eventStart(event);
  final quarter = ((end.hour * 60 + end.minute) / 15).round() * 15;
  var to = DateTime(end.year, end.month, end.day, 0, quarter);
  if (to.difference(start) < const Duration(minutes: 15)) {
    to = start.add(const Duration(minutes: 15));
  }
  if (to.isAtSameMomentAs(eventEnd(event))) return Future.value();
  return changeCalendarEvent(
    context,
    source,
    event,
    CalendarChange(
      title: event.title,
      start: event.start,
      end: to.toUtc(),
      location: event.location,
    ),
  );
}

/// A meeting's menu at [at], from a right-click, the menu key or a long
/// press, a sheet on a touch screen: Change…, which [change] opens, and
/// Delete. None while a change to it is under way.
Future<void> showCalendarEventMenu(
  BuildContext context,
  CalendarSource source,
  CalendarEvent event,
  Offset at, {
  required VoidCallback change,
}) async {
  if (source.isChanging(event)) return;
  const KapyMenu menu = (
    heading: null,
    groups: [
      [
        KapyMenuAction(
          value: 'change',
          label: 'Change…',
          icon: KapyIcons.editOutlined,
        ),
        KapyMenuAction(
          value: 'delete',
          label: 'Delete',
          icon: KapyIcons.deleteOutlined,
          destructive: true,
        ),
      ],
    ],
  );
  String key(String value) => 'calendar-event-menu-$value';
  final picked = AppPlatform.hasPointer
      ? await showKapyContextMenu<String>(
          context: context,
          globalPosition: at,
          useRootNavigator: true,
          items: kapyMenuItems(menu, key: key),
        )
      : await showKapyMenuSheet(
          context,
          menu,
          title: event.title,
          key: key,
          useRootNavigator: true,
        );
  if (!context.mounted) return;
  switch (picked) {
    case 'change':
      calendarChanging.value = event.key;
      change();
    case 'delete':
      await deleteCalendarEvent(context, source, event);
  }
}
