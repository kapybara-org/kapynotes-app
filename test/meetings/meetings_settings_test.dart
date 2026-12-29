import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/voice_prefs.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/speech/transcriber.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/calendar_fakes.dart';

/// A one-pixel PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

void main() {
  late MemoryLocalStore store;
  late MeetingPrefs prefs;
  late VoicePrefs voice;
  late List<String> iconsAsked;

  setUp(() {
    store = MemoryLocalStore()
      ..data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    prefs = MeetingPrefs(store);
    voice = VoicePrefs(store);
    iconsAsked = [];
  });

  Future<void> open(
    WidgetTester tester, {
    bool meetings = true,
    SettingsSection? section = SettingsSection.meetings,
    Size size = const Size(1280, 1000),
    ThemeData? theme,
  }) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final notes = NotesStore(store);
    await notes.load();
    voice.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? KapyTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSettings(
                context,
                layoutPrefs: LayoutPrefs(store),
                shortcuts: ShortcutPrefs(store)..load(),
                rates: RatesRepository(store),
                notes: notes,
                voicePrefs: voice,
                meetingPrefs: meetings ? prefs : null,
                meetingAppIcon: (id) async {
                  iconsAsked.add(id);
                  return id == 'us.zoom.xos' ? Uint8List.fromList(_png) : null;
                },
                section: section,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// Taps [finder] once it's scrolled into view.
  Future<void> tapShown(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  void expectChecked(WidgetTester tester, String label, bool on) => expect(
    tester.getSemantics(find.bySemanticsLabel(label).first),
    isSemantics(isChecked: on),
    reason: label,
  );

  testWidgets('Meetings is listed under Voice and Kapy AI only on a computer '
      'that records meetings', (tester) async {
    await open(tester, meetings: false, section: SettingsSection.general);
    expect(find.text('Meetings'), findsNothing);
    await tester.pumpWidget(const SizedBox());

    await open(tester, section: SettingsSection.general);
    final voiceY = tester.getCenter(find.text('Voice notes').first).dy;
    final meetingsY = tester.getCenter(find.text('Meetings').first).dy;
    final appsY = tester.getCenter(find.text('Connected apps').first).dy;
    expect(meetingsY, greaterThan(voiceY));
    expect(meetingsY, lessThan(appsY));
  });

  testWidgets('the page as drawn: its groups and its defaults', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    for (final heading in [
      'When a call starts',
      'During a call',
      'Which calls',
      'While recording',
      'Afterwards',
    ]) {
      expect(find.text(heading), findsOneWidget, reason: heading);
    }
    expect(
      find.text('A short question, before anything records'),
      findsOneWidget,
    );
    expect(find.text('Default'), findsNWidgets(2));
    expectChecked(tester, 'Ask me', true);
    expectChecked(tester, 'Record by itself', false);
    expectChecked(tester, 'Top of the screen', true);
    expectChecked(tester, 'Top right corner', false);
    expect(find.text('“$meetingChatLineByDefault”'), findsOneWidget);
    expect(find.text('30 days'), findsOneWidget);
    // Meetings are written down on this Mac whatever voice notes are set
    // to: the row says where, and opens Voice notes for the language.
    expect(find.text('On this Mac'), findsOneWidget);
    expect(
      find.text('In the language you speak, set in Voice notes'),
      findsOneWidget,
    );
    expect(find.text('Same as voice notes'), findsNothing);
    semantics.dispose();
  });

  testWidgets('without pactl the page says calls won\'t be noticed and how '
      'to fix it, and says it no more once they are', (tester) async {
    prefs.noticesCalls = false;
    await open(tester);
    expect(find.text(meetingsNeedPactl), findsOneWidget);
    expect(
      find.textContaining('choose differently for a single meeting'),
      findsNothing,
    );
    prefs.noticesCalls = true;
    await tester.pumpAndSettle();
    expect(find.text(meetingsNeedPactl), findsNothing);
    expect(
      find.textContaining('choose differently for a single meeting'),
      findsOneWidget,
    );
  });

  testWidgets('choosing when a call starts and where Kapy shows', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    await tapShown(tester, find.text('Record by itself'));
    await tapShown(tester, find.text('Record every call'));
    expect(prefs.start, MeetingStart.record);
    expectChecked(tester, 'Record by itself', true);
    expectChecked(tester, 'Ask me', false);

    await tapShown(tester, find.byKey(const ValueKey('meeting-place-corner')));
    expect(prefs.place, MeetingPlace.corner);
    expectChecked(tester, 'Top right corner', true);
    // Default stays under the top edge whichever is chosen.
    expect(find.text('Default'), findsNWidgets(2));
    semantics.dispose();
  });

  testWidgets('apps that used the microphone, with their own icons, when '
      'they last did, and a switch each', (tester) async {
    final now = DateTime.now();
    prefs
      ..sawApp('us.zoom.xos', 'zoom.us', now)
      ..sawApp(
        'com.tinyspeck.slackmacgap',
        'Slack',
        now.subtract(const Duration(days: 15)),
      );
    await open(tester);
    expect(find.text('zoom.us'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Slack'), findsOneWidget);
    expect(find.text('2 weeks ago'), findsOneWidget);
    expect(iconsAsked.toSet(), {'us.zoom.xos', 'com.tinyspeck.slackmacgap'});
    expect(find.byType(Image), findsOneWidget);

    await tapShown(tester, find.text('Slack'));
    expect(prefs.app('com.tinyspeck.slackmacgap')!.on, isFalse);
  });

  testWidgets('a new app shows up while the page is open', (tester) async {
    await open(tester);
    expect(find.text('Microsoft Teams'), findsNothing);
    prefs.sawApp('com.microsoft.teams2', 'Microsoft Teams', DateTime.now());
    await tester.pumpAndSettle();
    expect(find.text('Microsoft Teams'), findsOneWidget);
  });

  testWidgets('the switches keep what they say', (tester) async {
    await open(tester);
    await tapShown(tester, find.text('Only meetings on my calendar'));
    await tapShown(tester, find.text('Stop when the call ends'));
    await tapShown(tester, find.text('Offer a line for the chat'));
    expect(prefs.calendarOnly, isTrue);
    expect(prefs.stopWhenCallEnds, isFalse);
    expect(prefs.offerChatLine, isTrue);
    expect(
      find.text('Tell voices apart'),
      findsNothing,
      reason: 'a switch that does nothing yet',
    );
  });

  group('recording every call without a question asks once', () {
    final sheet = find.byKey(const ValueKey('meeting-every-call-sheet'));

    testWidgets('Record by itself with any call: Cancel keeps Ask me', (
      tester,
    ) async {
      await open(tester);
      await tapShown(tester, find.text('Record by itself'));
      expect(sheet, findsOneWidget);
      expect(find.text('Record every call without asking?'), findsOneWidget);
      expect(
        find.text(
          'Telling the others is up to you. The red dot stays at the top of '
          'the screen while Kapy records, and if “Offer a line for the chat” '
          'is on, the line is still copied for you at every call.',
        ),
        findsOneWidget,
      );
      await tapShown(tester, find.text('Cancel'));
      expect(sheet, findsNothing);
      expect(prefs.start, MeetingStart.ask);
      expect(prefs.everyCallAsked, isFalse);
    });

    testWidgets('where a notification is the control, it promises the '
        'notification, not a red dot, and the page has no place to choose', (
      tester,
    ) async {
      prefs.controlIsNotification = true;
      await open(tester);
      expect(find.text('During a call'), findsNothing);
      expect(find.text('Where Kapy shows'), findsNothing);
      expect(find.text('Which calls'), findsOneWidget);
      await tapShown(tester, find.text('Record by itself'));
      expect(
        find.text(
          'Telling the others is up to you. A notification stays while Kapy '
          'records, with buttons to go off the record or stop, and if “Offer '
          'a line for the chat” is on, the line is still copied for you at '
          'every call.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('red dot'), findsNothing);
    });

    testWidgets('Record every call chooses it, and it never asks again', (
      tester,
    ) async {
      await open(tester);
      await tapShown(tester, find.text('Record by itself'));
      await tapShown(
        tester,
        find.byKey(const ValueKey('meeting-every-call-yes')),
      );
      expect(prefs.start, MeetingStart.record);
      expect(prefs.everyCallAsked, isTrue);
      await tapShown(tester, find.text('Ask me'));
      await tapShown(tester, find.text('Record by itself'));
      expect(sheet, findsNothing);
      expect(prefs.start, MeetingStart.record);
    });

    testWidgets('only calendar meetings: no question, until any call would '
        'count', (tester) async {
      prefs.calendarOnly = true;
      await open(tester);
      await tapShown(tester, find.text('Record by itself'));
      expect(sheet, findsNothing);
      expect(prefs.start, MeetingStart.record);
      await tapShown(tester, find.text('Only meetings on my calendar'));
      expect(sheet, findsOneWidget);
      await tapShown(tester, find.text('Cancel'));
      expect(prefs.calendarOnly, isTrue);
      await tapShown(tester, find.text('Only meetings on my calendar'));
      await tapShown(tester, find.text('Record every call'));
      expect(prefs.calendarOnly, isFalse);
      expect(prefs.everyCallAsked, isTrue);
    });

    testWidgets('Ask me or Never with any call asks nothing', (tester) async {
      await open(tester);
      await tapShown(tester, find.text('Never'));
      expect(sheet, findsNothing);
      expect(prefs.start, MeetingStart.never);
    });
  });

  testWidgets('the chat line in the person\'s own words', (tester) async {
    await open(tester);
    await tapShown(tester, find.text('Edit the line'));
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Recording for my notes, shout if not.',
    );
    await tapShown(tester, find.text('Save'));
    expect(prefs.chatLine, 'Recording for my notes, shout if not.');
    expect(
      find.text('“Recording for my notes, shout if not.”'),
      findsOneWidget,
    );
  });

  testWidgets('how long the sound is kept', (tester) async {
    await open(tester);
    await tapShown(
      tester,
      find.byKey(const ValueKey('meeting-keep-sound-button')),
    );
    expect(find.text('7 days'), findsOneWidget);
    expect(find.text('90 days'), findsOneWidget);
    await tapShown(tester, find.byKey(const ValueKey('meeting-keep-always')));
    expect(prefs.keepSound, isNull);
    expect(find.text('Until I delete it'), findsOneWidget);
  });

  testWidgets('Write it down follows voice notes, and opens them', (
    tester,
  ) async {
    voice.transcriptEngine = TranscriptEngine.device;
    await open(tester);
    expect(find.text('On this Mac'), findsOneWidget);
    await tapShown(tester, find.text('Write it down'));
    expect(find.text('Language you speak'), findsOneWidget);
  });

  for (final (name, size, theme) in [
    ('a small window', const Size(760, 620), KapyTheme.light()),
    ('a medium window', const Size(1000, 900), KapyTheme.light()),
    ('a narrow window', const Size(520, 700), KapyTheme.light()),
    ('dark', const Size(1280, 1000), KapyTheme.dark()),
  ]) {
    testWidgets('nothing overflows in $name', (tester) async {
      prefs.sawApp('com.microsoft.teams2', 'Microsoft Teams', DateTime.now());
      await open(tester, size: size, theme: theme);
      expect(tester.takeException(), isNull);
      await tester.drag(find.text('When a call starts'), const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  group('meetingAppUsed', () {
    final now = DateTime(2026, 12, 26, 15); // a Saturday

    test('says the day the way the board does', () {
      expect(meetingAppUsed(DateTime(2026, 12, 26, 9), now), 'Today');
      expect(meetingAppUsed(DateTime(2026, 12, 25, 23), now), 'Yesterday');
      expect(meetingAppUsed(DateTime(2026, 12, 21, 10), now), 'Mon');
      expect(meetingAppUsed(DateTime(2026, 12, 19, 10), now), 'Last week');
      expect(meetingAppUsed(DateTime(2026, 12, 11, 10), now), '2 weeks ago');
      expect(meetingAppUsed(DateTime(2026, 11, 2, 10), now), '2 Nov');
      expect(meetingAppUsed(DateTime(2025, 11, 2, 10), now), '2 Nov 2025');
    });

    test('a time ahead of the clock is today', () {
      expect(meetingAppUsed(DateTime(2026, 12, 27, 9), now), 'Today');
    });
  });
}
