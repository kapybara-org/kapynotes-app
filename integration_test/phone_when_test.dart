// When on a phone (P1, P2, P4): a reminder set from a note's ⋮, with its
// toast and its bell in the info line, then a time with Remind me off, and
// both in the notes list in place of the edit time. The whole app over notes
// kept in memory, dark, on the week the boards draw.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_when_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// The Phones workflow runs it through tool/ci/phone_screenshots.sh, and the
// device shots land as build/screenshots/when-<board>-device.png.
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/iconography.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/notes_list.dart' show NoteListRowFace;
import 'package:kapy_notes/ui/reminders/reminder_notices.dart'
    show ReminderIcons;
import 'package:kapy_notes/ui/reminders/reminder_time.dart'
    show minuteTime, reminderWhen;
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:material_ui/material_ui.dart';

import '../test/kapy_icon_finder.dart';
import '../test/support/store_updates.dart';
import 'keyboard_support.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-when-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// Wed 19 Nov 2025, 9:41: the week the boards draw.
final _now = DateTime(2025, 11, 19, 9, 41);

Map<String, Object?> _note(String id, String body, DateTime edited) => {
  'id': id,
  'body': body,
  'createdAt': edited.millisecondsSinceEpoch,
  'updatedAt': edited.millisecondsSinceEpoch,
};

void main() {
  offlineBinding();

  testWidgets('a time set with Remind me on and off shows in the info line '
      'and the list', (tester) async {
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data['notes.v1'] = [
      _note(
        'ideas',
        'Ideas\nA calmer week view',
        DateTime(2025, 11, 19, 8, 20),
      ),
      _note(
        'arjun',
        'Call with Arjun\nPricing page by Friday.',
        DateTime(2025, 11, 19, 8, 55),
      ),
    ];
    final prefs = LayoutPrefs(store)..load();
    prefs.appearance = AppearanceMode.dark;
    final notes = NotesStore(store, now: () => _now);
    final days = NoteDayStore(store, now: () => _now);
    await notes.load();
    await days.load();

    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        storeUpdates: quietStoreUpdates(store),
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        days: days,
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    FocusManager.instance.primaryFocus?.unfocus();
    await settleKeyboard(tester, up: false);

    Future<void> shot(String board) async {
      expect(tester.takeException(), isNull, reason: board);
      await screenshot('when-$board', device: true);
    }

    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    // Times read as the device writes them, as the app reads its region at
    // launch: 15:00, or 3:00 PM on a 12-hour phone.
    String three() => minuteTime(15 * 60);
    String six() => minuteTime(18 * 60);
    final mark = find.byKey(const ValueKey('note-time'));
    Finder bellIn(Finder of) =>
        find.descendant(of: of, matching: findKapyIcon(ReminderIcons.bell));
    String dateOf(String id) => tester
        .widgetList<NoteListRowFace>(find.byType(NoteListRowFace))
        .firstWhere((face) => face.note.id == id)
        .date;

    // P1: ⋮ › Remind me… opens When as a sheet, Remind me on.
    expect(mark, findsNothing);
    await tap(find.byKey(const ValueKey('page-more')));
    await tap(find.byKey(const ValueKey('page-more-when')));
    expect(find.byKey(const ValueKey('when-sheet')), findsOneWidget);
    await tap(find.byKey(const ValueKey('when-time-900')));
    await shot('p1-remind-me');
    await tester.tap(find.byKey(const ValueKey('when-save')));

    // P2: the toast, and the bell and time in the info line. On a device a
    // plain toast drains away in three seconds, and settling would wait for
    // that, so the toast is looked for as the sheet goes.
    final sheet = find.byKey(const ValueKey('when-sheet'));
    final toast = find.text(
      'Reminder set for '
      '${reminderWhen(_now, 15 * 60, today: _now, midSentence: true)}',
    );
    final clock = Stopwatch()..start();
    while ((sheet.evaluate().isNotEmpty || toast.evaluate().isEmpty) &&
        clock.elapsed < const Duration(seconds: 2)) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(sheet, findsNothing);
    expect(toast, findsOneWidget);
    expect(days.timeOf('arjun')?.alert, isTrue);
    expect(
      find.descendant(of: mark, matching: find.text(three())),
      findsOneWidget,
    );
    expect(bellIn(mark), findsOneWidget);
    await shot('p2-reminder-set');
    final close = find.byKey(const ValueKey('toast-close'));
    if (close.evaluate().isNotEmpty) await tester.tap(close);
    await tester.pumpAndSettle();

    // P4: home's row shows the time to come, with a grey bell.
    await tap(find.byKey(const ValueKey('note-back')));
    expect(dateOf('arjun'), three());
    final marked = find.byKey(const ValueKey('note-row-time'));
    expect(marked, findsOneWidget);
    expect(
      find.descendant(of: marked, matching: find.text(three())),
      findsOneWidget,
    );
    expect(bellIn(marked), findsOneWidget);

    // Remind me off: a time with no bell and no toast.
    await tap(find.widgetWithText(NoteRow, 'Ideas'));
    await tap(find.byKey(const ValueKey('page-more')));
    await tap(find.byKey(const ValueKey('page-more-when')));
    await tap(find.byKey(const ValueKey('when-time-1080')));
    await tap(find.byKey(const ValueKey('when-remind')));
    await shot('remind-me-off');
    await tap(find.byKey(const ValueKey('when-save')));
    expect(find.textContaining('Reminder set'), findsNothing);
    expect(days.timeOf('ideas')?.alert, isFalse);
    expect(
      find.descendant(of: mark, matching: find.text(six())),
      findsOneWidget,
    );
    expect(bellIn(mark), findsNothing);
    await shot('time-without-reminder');

    await tap(find.byKey(const ValueKey('note-back')));
    expect(dateOf('ideas'), six());
    expect(dateOf('arjun'), three());
    expect(marked, findsNWidgets(2));
    expect(bellIn(marked), findsOneWidget);
    expect(
      find.descendant(
        of: marked,
        matching: findKapyIcon(KapyIcons.scheduleRounded),
      ),
      findsOneWidget,
    );
    await shot('p4-list');
  });
}
