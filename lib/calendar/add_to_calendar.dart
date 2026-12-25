import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/platform.dart';
import '../sync/device_name.dart' show thisPhoneWord;
import 'calendar_model.dart';
import 'device_calendar.dart';

/// What Add to calendar hands a calendar for a task or a note with a time:
/// a title, the day and minute on this device's clock, and one line naming
/// the note it came from. The person's calendar shows it in its own
/// new-event screen and the person saves it there: Kapy Notes never writes
/// to a calendar.
///
/// Every time Kapy keeps has a minute. With none, [allDay] is true and the
/// event takes the whole day.
@immutable
class CalendarDraft {
  CalendarDraft({
    required String title,
    required DateTime day,
    this.minute,
    required String noteName,
    required this.sourceId,
  }) : assert(minute == null || (minute >= 0 && minute < 24 * 60)),
       day = DateTime(day.year, day.month, day.day),
       title = _line(title) ?? _line(noteName) ?? 'Kapy Notes',
       from = switch (_line(noteName)) {
         final name? => 'From “$name” in Kapy Notes',
         null => 'From Kapy Notes',
       };

  /// How long a timed event lasts: Kapy's times have no length, and half an
  /// hour is a task's slot.
  static const Duration length = Duration(minutes: 30);

  /// The most characters a title or a note's name keeps.
  static const int maxWords = 200;

  final String title;

  /// Midnight of the day, local.
  final DateTime day;

  /// Minutes after midnight, or null for all day.
  final int? minute;

  /// The event's description.
  final String from;

  /// The task's or the note's id. It only names the event in an .ics file,
  /// digested, so the same time added twice is one event there.
  final String sourceId;

  bool get allDay => minute == null;

  DateTime get start => switch (minute) {
    final minute? => DateTime(
      day.year,
      day.month,
      day.day,
      minute ~/ 60,
      minute % 60,
    ),
    null => day,
  };

  /// The end, exclusive: the next midnight for all day.
  DateTime get end =>
      allDay ? DateTime(day.year, day.month, day.day + 1) : start.add(length);

  static final _space = RegExp(r'[\s\u0000-\u001F\u007F\uFFFC]+');

  /// [text] on one line, its runs of space, control characters and picture
  /// marks made one space, cut to [maxWords]; null when nothing is left.
  static String? _line(String text) {
    final line = text.replaceAll(_space, ' ').trim();
    if (line.isEmpty) return null;
    final runes = line.runes.toList();
    if (runes.length <= maxWords) return line;
    return '${String.fromCharCodes(runes.take(maxWords - 1)).trimRight()}…';
  }

  @override
  bool operator ==(Object other) =>
      other is CalendarDraft &&
      other.title == title &&
      other.day == day &&
      other.minute == minute &&
      other.from == from &&
      other.sourceId == sourceId;

  @override
  int get hashCode => Object.hash(title, day, minute, from, sourceId);
}

/// Which calendar Add to calendar opens.
enum CalendarApp {
  /// The device's own: Apple's event editor on an iPhone or iPad, the
  /// calendar app's insert screen on Android, Apple Calendar through an .ics
  /// file on a Mac.
  device,

  /// Google Calendar's new-event page in the browser.
  google,

  /// Outlook's new-event page for a personal account, in the browser.
  outlook,

  /// Outlook's new-event page for a work or school account.
  outlookWork,
}

/// One calendar Add to calendar can open: an app, and for a connected
/// Google or Outlook account the address it was connected with.
@immutable
class CalendarChoice {
  const CalendarChoice(this.app, {this.account});

  final CalendarApp app;

  /// The connected account's address. Google opens in it, and the choice
  /// shows it when there's more than one of an app.
  final String? account;

  /// What the choice is called on this device.
  String get label => switch (app) {
    CalendarApp.device =>
      AppPlatform.isAndroid
          ? "This $thisPhoneWord's calendar"
          : 'Apple Calendar',
    CalendarApp.google => 'Google Calendar',
    CalendarApp.outlook => 'Outlook',
    CalendarApp.outlookWork => 'Outlook for work',
  };

  @override
  bool operator ==(Object other) =>
      other is CalendarChoice && other.app == app && other.account == account;

  @override
  int get hashCode => Object.hash(app, account);
}

/// What Add to calendar offers: the calendars connected in Settings, the
/// device's own first, when there are any; otherwise every calendar this
/// device can open. [deviceOn] is whether the device's own calendars are
/// shown, and [deviceCanAdd] whether its new-event screen opens here (never
/// on Windows or Linux, and not on an iPhone below iOS 17 without calendar
/// access).
List<CalendarChoice> calendarChoices({
  required bool deviceOn,
  required bool deviceCanAdd,
  required List<CalendarAccount> accounts,
}) {
  final connected = <CalendarChoice>{
    if (deviceOn && deviceCanAdd) const CalendarChoice(CalendarApp.device),
    for (final account in accounts)
      if (account.kind == CalendarKind.google)
        CalendarChoice(CalendarApp.google, account: account.label)
      else if (account.kind == CalendarKind.outlook)
        for (final app in outlookAppsFor(account.label))
          CalendarChoice(app, account: account.label),
  };
  if (connected.isNotEmpty) return connected.toList();
  return [
    if (deviceCanAdd) const CalendarChoice(CalendarApp.device),
    const CalendarChoice(CalendarApp.google),
    const CalendarChoice(CalendarApp.outlook),
    const CalendarChoice(CalendarApp.outlookWork),
  ];
}

const _personalOutlook = {
  'outlook',
  'hotmail',
  'live',
  'msn',
  'passport',
  'windowslive',
};

/// Which Outlook an account connected as [address] opens in: an address at
/// one of Microsoft's own domains is a personal account. Any other address
/// may be a work or school account or a personal one made with another
/// address, which only the person knows, so both are offered.
List<CalendarApp> outlookAppsFor(String address) {
  final at = address.lastIndexOf('@');
  final domain = at < 0 ? '' : address.substring(at + 1).trim().toLowerCase();
  if (_personalOutlook.contains(domain.split('.').first)) {
    return const [CalendarApp.outlook];
  }
  return const [CalendarApp.outlookWork, CalendarApp.outlook];
}

String _two(int n) => n.toString().padLeft(2, '0');

String _date(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}${_two(day.month)}${_two(day.day)}';

String _dashedDate(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${_two(day.month)}-'
    '${_two(day.day)}';

/// [moment] in UTC, as 20261223T093000Z.
String _utcStamp(DateTime moment) {
  final utc = moment.toUtc();
  return '${_date(utc)}T${_two(utc.hour)}${_two(utc.minute)}'
      '${_two(utc.second)}Z';
}

/// [moment] in UTC, as 2026-12-23T09:30:00Z.
String _utcIso(DateTime moment) {
  final utc = moment.toUtc();
  return '${_dashedDate(utc)}T${_two(utc.hour)}:${_two(utc.minute)}:'
      '${_two(utc.second)}Z';
}

/// A query of [parts], each value percent-encoded with %20 for a space:
/// Outlook shows a + as it is.
String _query(List<(String, String)> parts) => [
  for (final (key, value) in parts) '$key=${Uri.encodeComponent(value)}',
].join('&');

/// Google Calendar's new-event page with [draft] filled in, in [account]
/// when one is connected.
Uri googleCalendarLink(CalendarDraft draft, {String? account}) {
  final dates = draft.allDay
      ? '${_date(draft.start)}/${_date(draft.end)}'
      : '${_utcStamp(draft.start)}/${_utcStamp(draft.end)}';
  final query = _query([
    ('action', 'TEMPLATE'),
    ('text', draft.title),
    ('dates', dates),
    ('details', draft.from),
    if (account != null && account.isNotEmpty) ('authuser', account),
  ]);
  return Uri.parse('https://calendar.google.com/calendar/render?$query');
}

/// Outlook's new-event page with [draft] filled in: outlook.live.com for a
/// personal account, outlook.office.com for a [work] or school one.
Uri outlookLink(CalendarDraft draft, {required bool work}) {
  final host = work ? 'outlook.office.com' : 'outlook.live.com';
  final query = _query([
    ('path', '/calendar/action/compose'),
    ('rru', 'addevent'),
    ('subject', draft.title),
    if (draft.allDay) ...[
      ('startdt', _dashedDate(draft.start)),
      ('enddt', _dashedDate(draft.end)),
      ('allday', 'true'),
    ] else ...[
      ('startdt', _utcIso(draft.start)),
      ('enddt', _utcIso(draft.end)),
    ],
    ('body', draft.from),
  ]);
  return Uri.parse('https://$host/calendar/0/deeplink/compose?$query');
}

/// [text] as an iCalendar TEXT value.
String _icsText(String text) => text
    .replaceAll(r'\', r'\\')
    .replaceAll(';', r'\;')
    .replaceAll(',', r'\,')
    .replaceAll('\r\n', r'\n')
    .replaceAll('\n', r'\n')
    .replaceAll('\r', r'\n');

/// [line] folded at 75 octets, as iCalendar asks, never inside a character.
String _fold(String line) {
  final out = StringBuffer();
  var octets = 0;
  for (final rune in line.runes) {
    final char = String.fromCharCode(rune);
    final size = utf8.encode(char).length;
    if (octets + size > 75) {
      out.write('\r\n ');
      octets = 1;
    }
    out.write(char);
    octets += size;
  }
  return out.toString();
}

/// [draft] as an iCalendar file with one event, which Apple Calendar opens
/// in its own window to add. [stamp] is when it was made.
String icsText(CalendarDraft draft, {required DateTime stamp}) {
  final uid = sha256
      .convert(
        utf8.encode('${draft.sourceId}|${draft.start.toIso8601String()}'),
      )
      .toString()
      .substring(0, 32);
  final lines = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//Kapybara//Kapy Notes//EN',
    'CALSCALE:GREGORIAN',
    'METHOD:PUBLISH',
    'BEGIN:VEVENT',
    'UID:$uid@kapynotes.app',
    'DTSTAMP:${_utcStamp(stamp)}',
    if (draft.allDay) ...[
      'DTSTART;VALUE=DATE:${_date(draft.start)}',
      'DTEND;VALUE=DATE:${_date(draft.end)}',
    ] else ...[
      'DTSTART:${_utcStamp(draft.start)}',
      'DTEND:${_utcStamp(draft.end)}',
    ],
    'SUMMARY:${_icsText(draft.title)}',
    'DESCRIPTION:${_icsText(draft.from)}',
    'END:VEVENT',
    'END:VCALENDAR',
  ];
  return '${lines.map(_fold).join('\r\n')}\r\n';
}

/// Opens a calendar's new-event screen with a [CalendarDraft] in it: the
/// device's own through the `kapynotes/calendar` channel's `canAdd` and
/// `add` (ios/Runner/AppleCalendar.swift, macos/Runner/AppleCalendar.swift,
/// PhoneCalendar.kt), and Google Calendar and Outlook in the browser.
/// Nothing is asked for and nothing comes back.
class CalendarHandoff {
  CalendarHandoff({
    MethodChannel channel = const MethodChannel(
      DeviceCalendarChannel.channelName,
    ),
    Future<bool> Function(Uri link)? openLink,
    Future<Directory> Function()? folder,
    DateTime Function()? now,
  }) : _channel = channel,
       _openLink = openLink ?? _launch,
       _folder = folder ?? getTemporaryDirectory,
       _now = now ?? DateTime.now;

  /// The app's own, which a test may swap for one that records.
  static CalendarHandoff instance = CalendarHandoff();

  final MethodChannel _channel;
  final Future<bool> Function(Uri link) _openLink;
  final Future<Directory> Function() _folder;
  final DateTime Function() _now;

  static Future<bool> _launch(Uri link) async {
    try {
      return await launchUrl(link, mode: LaunchMode.externalApplication);
    } on PlatformException catch (error) {
      debugPrint('KapyNotes: calendar link not opened: ${error.code}');
      return false;
    }
  }

  /// Whether the device's own new-event screen can open: always on a Mac
  /// and on Android, never on Windows or Linux, and on an iPhone or iPad as
  /// it answers (iOS 17 and later, or calendar access already given).
  Future<bool> deviceCanAdd() async {
    if (AppPlatform.isMacOS || AppPlatform.isAndroid) return true;
    if (!AppPlatform.isIOS) return false;
    return await _call('canAdd') == true;
  }

  /// Opens [choice]'s new-event screen with [draft]; false when it couldn't.
  Future<bool> open(CalendarChoice choice, CalendarDraft draft) =>
      switch (choice.app) {
        CalendarApp.device => _device(draft),
        CalendarApp.google => _openLink(
          googleCalendarLink(draft, account: choice.account),
        ),
        CalendarApp.outlook => _openLink(outlookLink(draft, work: false)),
        CalendarApp.outlookWork => _openLink(outlookLink(draft, work: true)),
      };

  Future<bool> _device(CalendarDraft draft) async {
    if (AppPlatform.isMacOS) {
      final file = await _icsFile(draft);
      if (file == null) return false;
      return await _call('add', {'path': file.path}) == true;
    }
    if (!AppPlatform.isIOS && !AppPlatform.isAndroid) return false;
    return await _call('add', {
          'title': draft.title,
          'notes': draft.from,
          'startMillis': draft.start.millisecondsSinceEpoch,
          'endMillis': draft.end.millisecondsSinceEpoch,
          'allDay': draft.allDay,
        }) ==
        true;
  }

  /// How long an .ics file is kept for Calendar to read.
  static const Duration keepFiles = Duration(minutes: 10);

  /// [draft] written as an .ics file of its own in the app's temporary
  /// folder. Files older than [keepFiles] go first: Calendar has read them.
  Future<File?> _icsFile(CalendarDraft draft) async {
    try {
      final folder = Directory('${(await _folder()).path}/add-to-calendar');
      final now = _now();
      if (folder.existsSync()) {
        for (final old in folder.listSync().whereType<File>()) {
          if (now.difference(old.lastModifiedSync()) > keepFiles) {
            old.deleteSync();
          }
        }
      }
      folder.createSync(recursive: true);
      final file = File(
        '${folder.path}/event-${now.microsecondsSinceEpoch}.ics',
      );
      await file.writeAsString(icsText(draft, stamp: now), flush: true);
      return file;
    } on FileSystemException catch (error) {
      debugPrint(
        'KapyNotes: calendar file not written: ${error.osError?.errorCode}',
      );
      return null;
    }
  }

  Future<Object?> _call(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on PlatformException catch (error) {
      debugPrint('KapyNotes: calendar not opened: ${error.code}');
    } on MissingPluginException {
      // A build without the channel: there's nothing to open.
    }
    return null;
  }
}
