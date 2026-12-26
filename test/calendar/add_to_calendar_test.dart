import 'dart:io';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/add_to_calendar.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/core/platform.dart';

String two(int n) => n.toString().padLeft(2, '0');

/// [moment] in UTC as Google and the .ics write it.
String stamp(DateTime moment) {
  final u = moment.toUtc();
  return '${u.year}${two(u.month)}${two(u.day)}T${two(u.hour)}'
      '${two(u.minute)}${two(u.second)}Z';
}

/// [moment] in UTC as Outlook reads it.
String iso(DateTime moment) {
  final u = moment.toUtc();
  return '${u.year}-${two(u.month)}-${two(u.day)}T${two(u.hour)}:'
      '${two(u.minute)}:${two(u.second)}Z';
}

CalendarDraft sendTheDeck({int? minute = 15 * 60 + 30}) => CalendarDraft(
  title: 'Send the deck',
  day: DateTime(2026, 12, 23),
  minute: minute,
  noteName: 'Call with Arjun',
  sourceId: 'call:Send the deck',
);

const google = CalendarAccount(
  kind: CalendarKind.google,
  id: 'g1',
  label: 'sanjay@example.com',
);
const work = CalendarAccount(
  kind: CalendarKind.outlook,
  id: 'o1',
  label: 'sanjay@kapybara.com',
);
const personal = CalendarAccount(
  kind: CalendarKind.outlook,
  id: 'o2',
  label: 'sanjay@hotmail.co.uk',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the event', () {
    test('a timed task: its words, its day and minute for half an hour, '
        'and a line naming its note', () {
      final draft = sendTheDeck();
      expect(draft.title, 'Send the deck');
      expect(draft.from, 'From “Call with Arjun” in Kapy Notes');
      expect(draft.allDay, isFalse);
      expect(draft.start, DateTime(2026, 12, 23, 15, 30));
      expect(draft.end, DateTime(2026, 12, 23, 16));
    });

    test('with no minute it takes the whole day, ending at the next '
        'midnight', () {
      final draft = sendTheDeck(minute: null);
      expect(draft.allDay, isTrue);
      expect(draft.start, DateTime(2026, 12, 23));
      expect(draft.end, DateTime(2026, 12, 24));
    });

    test('a time late in the evening ends the next day', () {
      final draft = sendTheDeck(minute: 23 * 60 + 45);
      expect(draft.end, DateTime(2026, 12, 24, 0, 15));
    });

    test('words are put on one line, picture marks and control characters '
        'go, and a long title is cut', () {
      final draft = CalendarDraft(
        title: '  Send\nthe\u0000 deck \uFFFC\tnow ',
        day: DateTime(2026, 12, 23, 18),
        minute: 0,
        noteName: 'Call\r\nwith Arjun',
        sourceId: 'x',
      );
      expect(draft.title, 'Send the deck now');
      expect(draft.from, 'From “Call with Arjun” in Kapy Notes');
      expect(draft.day, DateTime(2026, 12, 23));

      final long = CalendarDraft(
        title: 'a' * 500,
        day: DateTime(2026, 12, 23),
        minute: 0,
        noteName: 'n',
        sourceId: 'x',
      );
      expect(long.title.runes.length, CalendarDraft.maxWords);
      expect(long.title, endsWith('…'));
    });

    test('a task with no words takes its note\'s name, and a note with no '
        'name still says where it came from', () {
      final draft = CalendarDraft(
        title: ' \n ',
        day: DateTime(2026, 12, 23),
        minute: 0,
        noteName: '',
        sourceId: 'x',
      );
      expect(draft.title, 'Kapy Notes');
      expect(draft.from, 'From Kapy Notes');
      final named = CalendarDraft(
        title: '',
        day: DateTime(2026, 12, 23),
        minute: 0,
        noteName: 'Standup',
        sourceId: 'x',
      );
      expect(named.title, 'Standup');
    });
  });

  group('the links', () {
    test('Google Calendar\'s new-event page, in UTC, filled in', () {
      final draft = sendTheDeck();
      final link = googleCalendarLink(draft);
      expect(link.scheme, 'https');
      expect(link.host, 'calendar.google.com');
      expect(link.path, '/calendar/render');
      expect(link.queryParameters, {
        'action': 'TEMPLATE',
        'text': 'Send the deck',
        'dates': '${stamp(draft.start)}/${stamp(draft.end)}',
        'details': 'From “Call with Arjun” in Kapy Notes',
      });
      expect(link.query, isNot(contains('+')));
    });

    test('Google opens in the connected account, and all day sends dates', () {
      final link = googleCalendarLink(
        sendTheDeck(minute: null),
        account: 'sanjay@example.com',
      );
      expect(link.queryParameters['dates'], '20261223/20261224');
      expect(link.queryParameters['authuser'], 'sanjay@example.com');
    });

    test('Outlook\'s compose page: outlook.live.com for a personal account, '
        'outlook.office.com for work', () {
      final draft = sendTheDeck();
      final personal = outlookLink(draft, work: false);
      final work = outlookLink(draft, work: true);
      expect(personal.host, 'outlook.live.com');
      expect(work.host, 'outlook.office.com');
      for (final link in [personal, work]) {
        expect(link.path, '/calendar/0/deeplink/compose');
        expect(link.queryParameters, {
          'path': '/calendar/action/compose',
          'rru': 'addevent',
          'subject': 'Send the deck',
          'startdt': iso(draft.start),
          'enddt': iso(draft.end),
          'body': 'From “Call with Arjun” in Kapy Notes',
        });
        expect(link.query, contains('subject=Send%20the%20deck'));
      }
    });

    test('Outlook all day sends dates and allday', () {
      final link = outlookLink(sendTheDeck(minute: null), work: false);
      expect(link.queryParameters['startdt'], '2026-12-23');
      expect(link.queryParameters['enddt'], '2026-12-24');
      expect(link.queryParameters['allday'], 'true');
    });

    test('a title can\'t add to or break the query', () {
      final draft = CalendarDraft(
        title: 'Pay & file?#x=1&action=DELETE / 50% off',
        day: DateTime(2026, 12, 23),
        minute: 600,
        noteName: 'Q&A',
        sourceId: 'x',
      );
      final link = googleCalendarLink(draft);
      expect(
        link.queryParameters['text'],
        'Pay & file?#x=1&action=DELETE / 50% off',
      );
      expect(link.queryParameters['action'], 'TEMPLATE');
      expect(link.fragment, isEmpty);
      expect(
        outlookLink(draft, work: true).queryParameters['subject'],
        draft.title,
      );
    });
  });

  group('the .ics file', () {
    final made = DateTime.utc(2026, 12, 23, 9, 0, 5);

    test('one event in UTC, lines ending CRLF', () {
      final draft = sendTheDeck();
      final text = icsText(draft, stamp: made);
      expect(text, endsWith('END:VCALENDAR\r\n'));
      final lines = text.split('\r\n');
      expect(lines.first, 'BEGIN:VCALENDAR');
      expect(lines, contains('VERSION:2.0'));
      expect(lines, contains('METHOD:PUBLISH'));
      expect(lines, contains('DTSTAMP:20261223T090005Z'));
      expect(lines, contains('DTSTART:${stamp(draft.start)}'));
      expect(lines, contains('DTEND:${stamp(draft.end)}'));
      expect(lines, contains('SUMMARY:Send the deck'));
      expect(
        lines,
        contains('DESCRIPTION:From “Call with Arjun” in Kapy Notes'),
      );
      expect(
        lines.where((l) => l.startsWith('UID:')).single,
        endsWith('@kapynotes.app'),
      );
      expect(text.replaceAll('\r\n', ''), isNot(contains('\n')));
    });

    test('the same time of the same task is the same event; another time '
        'is another', () {
      String uid(CalendarDraft draft) => icsText(
        draft,
        stamp: made,
      ).split('\r\n').firstWhere((l) => l.startsWith('UID:'));
      expect(uid(sendTheDeck()), uid(sendTheDeck()));
      expect(uid(sendTheDeck()), isNot(uid(sendTheDeck(minute: 600))));
      expect(uid(sendTheDeck()), isNot(contains('Send the deck')));
    });

    test('all day uses dates', () {
      final lines = icsText(
        sendTheDeck(minute: null),
        stamp: made,
      ).split('\r\n');
      expect(lines, contains('DTSTART;VALUE=DATE:20261223'));
      expect(lines, contains('DTEND;VALUE=DATE:20261224'));
    });

    test('commas, semicolons and backslashes are escaped, so a title can\'t '
        'add a line of its own', () {
      final draft = CalendarDraft(
        title: r'Lunch; Ana, Ben \ co',
        day: DateTime(2026, 12, 23),
        minute: 720,
        noteName: 'Team',
        sourceId: 'x',
      );
      final lines = icsText(draft, stamp: made).split('\r\n');
      expect(lines, contains(r'SUMMARY:Lunch\; Ana\, Ben \\ co'));
      expect(lines.where((l) => l.startsWith('END:VEVENT')), hasLength(1));
    });

    test('long lines fold at 75 octets without splitting a character', () {
      final draft = CalendarDraft(
        title: '会議' * 60,
        day: DateTime(2026, 12, 23),
        minute: 720,
        noteName: 'Team',
        sourceId: 'x',
      );
      final text = icsText(draft, stamp: made);
      for (final line in text.split('\r\n')) {
        expect(
          line.codeUnits.isEmpty || utf8Length(line) <= 75,
          isTrue,
          reason: line,
        );
      }
      final unfolded = text.replaceAll('\r\n ', '');
      expect(
        unfolded.split('\r\n').firstWhere((l) => l.startsWith('SUMMARY:')),
        'SUMMARY:${draft.title}',
      );
    });
  });

  group('which calendars are offered', () {
    test('with nothing connected: the device\'s own first, then Google and '
        'both Outlooks', () {
      expect(
        calendarChoices(deviceOn: false, deviceCanAdd: true, accounts: []),
        const [
          CalendarChoice(CalendarApp.device),
          CalendarChoice(CalendarApp.google),
          CalendarChoice(CalendarApp.outlook),
          CalendarChoice(CalendarApp.outlookWork),
        ],
      );
    });

    test('on Windows, Linux or an older iPhone without access, the device\'s '
        'own isn\'t offered', () {
      expect(
        calendarChoices(deviceOn: true, deviceCanAdd: false, accounts: []),
        const [
          CalendarChoice(CalendarApp.google),
          CalendarChoice(CalendarApp.outlook),
          CalendarChoice(CalendarApp.outlookWork),
        ],
      );
    });

    test('one connected calendar is the only one, so it opens straight '
        'away', () {
      expect(
        calendarChoices(
          deviceOn: false,
          deviceCanAdd: true,
          accounts: [google],
        ),
        const [
          CalendarChoice(CalendarApp.google, account: 'sanjay@example.com'),
        ],
      );
      expect(
        calendarChoices(deviceOn: true, deviceCanAdd: true, accounts: []),
        const [CalendarChoice(CalendarApp.device)],
      );
    });

    test('several connected: the device\'s own first, then the accounts; '
        'an Outlook at a Microsoft address is personal, and one at any '
        'other offers work first and personal too', () {
      expect(
        calendarChoices(
          deviceOn: true,
          deviceCanAdd: true,
          accounts: [google, work, personal],
        ),
        const [
          CalendarChoice(CalendarApp.device),
          CalendarChoice(CalendarApp.google, account: 'sanjay@example.com'),
          CalendarChoice(
            CalendarApp.outlookWork,
            account: 'sanjay@kapybara.com',
          ),
          CalendarChoice(CalendarApp.outlook, account: 'sanjay@kapybara.com'),
          CalendarChoice(CalendarApp.outlook, account: 'sanjay@hotmail.co.uk'),
        ],
      );
    });

    test('a lone Outlook at a Microsoft address opens straight away; at any '
        'other address the person picks which Outlook', () {
      expect(
        calendarChoices(
          deviceOn: false,
          deviceCanAdd: true,
          accounts: [personal],
        ),
        const [
          CalendarChoice(CalendarApp.outlook, account: 'sanjay@hotmail.co.uk'),
        ],
      );
      expect(
        calendarChoices(deviceOn: false, deviceCanAdd: true, accounts: [work]),
        const [
          CalendarChoice(
            CalendarApp.outlookWork,
            account: 'sanjay@kapybara.com',
          ),
          CalendarChoice(CalendarApp.outlook, account: 'sanjay@kapybara.com'),
        ],
      );
    });

    test('Outlook addresses at Microsoft\'s own domains are personal; any '
        'other may be either', () {
      for (final address in [
        'a@outlook.com',
        'a@Hotmail.com',
        'a@live.co.uk',
        'a@msn.com',
        'a@outlook.fr',
      ]) {
        expect(outlookAppsFor(address), [CalendarApp.outlook], reason: address);
      }
      for (final address in [
        'a@kapybara.com',
        'a@gmail.com',
        'a@uni.ac.in',
        'no-address',
      ]) {
        expect(outlookAppsFor(address), [
          CalendarApp.outlookWork,
          CalendarApp.outlook,
        ], reason: address);
      }
    });

    test('names', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      expect(
        const CalendarChoice(CalendarApp.device).label,
        "This phone's calendar",
      );
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      expect(const CalendarChoice(CalendarApp.device).label, 'Apple Calendar');
      expect(
        const CalendarChoice(CalendarApp.outlookWork).label,
        'Outlook for work',
      );
    });
  });

  group('the handoff', () {
    const channel = MethodChannel('kapynotes/calendar');
    late List<MethodCall> calls;
    late Object? Function(MethodCall call) answer;
    late List<Uri> opened;
    late bool linksOpen;
    late Directory folder;

    setUp(() {
      calls = [];
      answer = (_) => true;
      opened = [];
      linksOpen = true;
      folder = Directory.systemTemp.createTempSync('add-to-calendar-test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            final value = answer(call);
            if (value is PlatformException) throw value;
            return value;
          });
    });

    tearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      if (folder.existsSync()) folder.deleteSync(recursive: true);
    });

    CalendarHandoff handoff() => CalendarHandoff(
      openLink: (link) async {
        opened.add(link);
        return linksOpen;
      },
      folder: () async => folder,
      now: () => DateTime.utc(2026, 12, 23, 9),
    );

    test('on an iPhone, Apple\'s editor gets the event as it stands', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      final draft = sendTheDeck();
      expect(
        await handoff().open(const CalendarChoice(CalendarApp.device), draft),
        isTrue,
      );
      expect(calls.single.method, 'add');
      expect(calls.single.arguments, {
        'title': 'Send the deck',
        'notes': 'From “Call with Arjun” in Kapy Notes',
        'startMillis': draft.start.millisecondsSinceEpoch,
        'endMillis': draft.end.millisecondsSinceEpoch,
        'allDay': false,
      });
      expect(opened, isEmpty);
    });

    test('on an iPhone the device\'s own is offered as the phone '
        'answers', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      answer = (_) => false;
      expect(await handoff().deviceCanAdd(), isFalse);
      answer = (_) => true;
      expect(await handoff().deviceCanAdd(), isTrue);
      expect(calls.map((c) => c.method), ['canAdd', 'canAdd']);
    });

    test('Android\'s insert screen gets the same, and a phone with no '
        'calendar app says so', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      expect(await handoff().deviceCanAdd(), isTrue);
      expect(
        await handoff().open(
          const CalendarChoice(CalendarApp.device),
          sendTheDeck(),
        ),
        isTrue,
      );
      expect(calls.single.method, 'add');
      answer = (_) => false;
      expect(
        await handoff().open(
          const CalendarChoice(CalendarApp.device),
          sendTheDeck(),
        ),
        isFalse,
      );
    });

    test('on a Mac, Calendar opens an .ics file of its own in the app\'s '
        'temporary folder; files Calendar has had ten minutes to read '
        'go', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final made = DateTime.utc(2026, 12, 23, 9);
      expect(
        await handoff().open(
          const CalendarChoice(CalendarApp.device),
          sendTheDeck(),
        ),
        isTrue,
      );
      final path = (calls.single.arguments as Map)['path'] as String;
      expect(
        path,
        '${folder.path}/add-to-calendar/event-${made.microsecondsSinceEpoch}.ics',
      );
      expect(
        File(path).readAsStringSync(),
        icsText(sendTheDeck(), stamp: made),
      );
      final stale = File('${folder.path}/add-to-calendar/old.ics')
        ..writeAsStringSync('x')
        ..setLastModifiedSync(made.subtract(const Duration(minutes: 11)));
      final fresh = File('${folder.path}/add-to-calendar/fresh.ics')
        ..writeAsStringSync('x')
        ..setLastModifiedSync(made.subtract(const Duration(minutes: 1)));
      final later = CalendarHandoff(
        folder: () async => folder,
        now: () => made.add(const Duration(seconds: 1)),
      );
      await later.open(
        const CalendarChoice(CalendarApp.device),
        sendTheDeck(minute: 600),
      );
      final second = (calls.last.arguments as Map)['path'] as String;
      expect(second, isNot(path));
      expect(stale.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
      expect(File(path).existsSync(), isTrue);
      expect(File(second).existsSync(), isTrue);
    });

    test('Windows and Linux have no device calendar to open', () async {
      for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        expect(await handoff().deviceCanAdd(), isFalse);
        expect(
          await handoff().open(
            const CalendarChoice(CalendarApp.device),
            sendTheDeck(),
          ),
          isFalse,
        );
      }
      expect(calls, isEmpty);
    });

    test(
      'Google and Outlook open in the browser, Google in its account',
      () async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
        final draft = sendTheDeck();
        final h = handoff();
        await h.open(
          const CalendarChoice(CalendarApp.google, account: 'a@b.com'),
          draft,
        );
        await h.open(const CalendarChoice(CalendarApp.outlook), draft);
        await h.open(const CalendarChoice(CalendarApp.outlookWork), draft);
        expect(opened, [
          googleCalendarLink(draft, account: 'a@b.com'),
          outlookLink(draft, work: false),
          outlookLink(draft, work: true),
        ]);
        linksOpen = false;
        expect(
          await h.open(const CalendarChoice(CalendarApp.google), draft),
          isFalse,
        );
        expect(calls, isEmpty);
      },
    );

    test('a channel error or a build without the channel is a calendar '
        'that didn\'t open', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      answer = (_) => PlatformException(code: 'failed');
      expect(
        await handoff().open(
          const CalendarChoice(CalendarApp.device),
          sendTheDeck(),
        ),
        isFalse,
      );
      expect(await handoff().deviceCanAdd(), isFalse);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      expect(
        await handoff().open(
          const CalendarChoice(CalendarApp.device),
          sendTheDeck(),
        ),
        isFalse,
      );
    });

    test('a Mac that can\'t write the file says it didn\'t open', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final h = CalendarHandoff(
        folder: () async => Directory('/proc/no-such-place-for-kapy'),
      );
      expect(
        await h.open(const CalendarChoice(CalendarApp.device), sendTheDeck()),
        isFalse,
      );
      expect(calls, isEmpty);
    });
  });
}

int utf8Length(String text) => const Utf8Codec().encode(text).length;
