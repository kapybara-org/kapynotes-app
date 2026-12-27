// The ask bar (KAP-1000 B) end to end on a real phone or simulator, filmed
// for a person to watch as build/screenshots/ask-bar.mp4:
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_ask_bar_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// The bar over Notes, Tasks and Calendar; a search that finds a note, and
// Back to the box with what was typed; a question whose answer rises over
// the page and folds away; and a past chat opened from the bar.
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:material_ui/material_ui.dart';

import '../test/fake_kapy_ai.dart';
import '../test/support/store_updates.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';
import 'touches.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-ask-bar-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// Wed 19 Nov 2025, 9:41.
final _now = DateTime(2025, 11, 19, 9, 41);

const _bodies = [
  'Lisbon trip\nFour days in May\n☐ Book the Sintra train\n☐ Pack adapters',
  'Call with Arjun\nPricing page by Friday.\n☐ Send the deck',
  'Groceries\nOat milk, eggs, lemons, coffee beans',
  'Standup notes\nShip the export fix',
  'Offsite agenda\n☐ Book the room for Thursday',
  'Reading list\nThe Overstory, Piranesi',
];

Map<String, Object?> _note(int i) {
  final edited = _now.subtract(Duration(hours: 5 * i + 1));
  return {
    'id': 'note-$i',
    'body': _bodies[i],
    'createdAt': edited.millisecondsSinceEpoch,
    'updatedAt': edited.millisecondsSinceEpoch,
  };
}

const _answer =
    'Two things are left for the Lisbon trip: book the Sintra train and '
    'pack the adapters. The train is the one with a date on it.';

/// Kapy AI answering as it does, a few words at a time, from the notes.
class _FilmAi extends FakeKapyAi {
  _FilmAi() : super(pro: true, chatList: [_earlier]);

  static final _earlier = KapyChat(
    id: 'groceries',
    title: 'What do I still need to buy?',
    createdAt: _now.subtract(const Duration(days: 1)),
    updatedAt: _now.subtract(const Duration(days: 1)),
    model: KapyModel.cloud,
    messages: [
      KapyMessage(
        id: 'gq',
        role: KapyRole.user,
        text: 'What do I still need to buy?',
        at: _now.subtract(const Duration(days: 1)),
      ),
      KapyMessage(
        id: 'ga',
        role: KapyRole.assistant,
        text: 'Oat milk, eggs, lemons and coffee beans, from Groceries.',
        at: _now.subtract(const Duration(days: 1)),
      ),
    ],
  );

  @override
  Future<void> ask(
    String question, {
    String? noteId,
    String? onScreen,
    KapyRecordingRef? recording,
    RecapPeriod? period,
    List<KapyMention> mentions = const [],
    List<KapyAttachment> attached = const [],
  }) async {
    calls.add('ask:$question:${noteId ?? ''}');
    final asked = KapyMessage(
      id: 'q',
      role: KapyRole.user,
      text: question,
      at: _now,
    );
    KapyChat chat(String written) => KapyChat(
      id: 'lisbon',
      title: question,
      createdAt: _now,
      updatedAt: _now,
      model: KapyModel.cloud,
      messages: [
        asked,
        if (written.isNotEmpty)
          KapyMessage(
            id: 'a',
            role: KapyRole.assistant,
            text: written,
            at: _now,
          ),
      ],
    );
    set(current: chat(''), answering: true);
    final words = _answer.split(' ');
    for (var i = 1; i <= words.length; i += 3) {
      await Future<void>.delayed(const Duration(milliseconds: 90));
      set(current: chat(words.take(i).join(' ')));
    }
    set(
      current: chat(_answer),
      chats: [chat(_answer), _earlier],
      answering: false,
    );
  }
}

void main() {
  offlineBinding();

  testWidgets('the ask bar finds, asks and keeps its chats', (tester) async {
    kapyAiAvailable = true;
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data['notes.v1'] = [
      for (var i = 0; i < _bodies.length; i++) _note(i),
    ];
    final prefs = LayoutPrefs(store)..load();
    final notes = NotesStore(store, now: () => _now);
    final days = NoteDayStore(store, now: () => _now);
    await days.load();
    final library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: () => _now,
    );
    await notes.load();
    await library.reconcileNow();
    final ai = _FilmAi()..set(model: KapyModel.cloud);
    await tester.pumpWidget(
      Touches(
        child: KapyNotesApp(
          store: store,
          storeUpdates: quietStoreUpdates(store),
          notes: notes,
          rates: offlineRates(store),
          prefs: prefs,
          shortcuts: ShortcutPrefs(store)..load(),
          days: days,
          tasks: library,
          kapyAi: ai,
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    FocusManager.instance.primaryFocus?.unfocus();
    final back = find.byKey(const ValueKey('note-back'));
    if (back.evaluate().isNotEmpty) {
      await tester.tap(back);
      await tester.pumpAndSettle();
    }

    Finder key(String value) => find.byKey(ValueKey(value));
    PhoneTab tab() =>
        tester.widget<PhoneSpaces>(find.byType(PhoneSpaces).first).tab;
    final bar = key('kapy-ask-bar');
    final box = key('kapy-ask-box');
    final field = key('kapy-ask-field');
    final sheet = key('kapy-ai-sheet');

    /// A beat for a person watching to see what just happened.
    Future<void> beat([int ms = 1200]) async {
      await Future<void>.delayed(Duration(milliseconds: ms));
      await tester.pumpAndSettle();
    }

    /// A finger's press, held long enough for the film to show it.
    Future<void> press(Finder finder) async {
      final finger = await tester.startGesture(tester.getCenter(finder));
      await tester.pump(const Duration(milliseconds: 160));
      await finger.up();
      await tester.pumpAndSettle();
    }

    /// Typed a letter at a time, as a person types.
    Future<void> type(String words) async {
      for (var i = 1; i <= words.length; i++) {
        await tester.enterText(field, words.substring(0, i));
        await tester.pump(const Duration(milliseconds: 70));
      }
      await tester.pumpAndSettle();
    }

    /// Kapy AI's sheet pulled down, folding the answer into the bar.
    Future<void> foldSheet() async {
      await tester.fling(
        key('kapy-ai-sheet-handle').evaluate().isNotEmpty
            ? key('kapy-ai-sheet-handle')
            : sheet,
        const Offset(0, 500),
        1600,
      );
      await tester.pumpAndSettle();
      if (sheet.evaluate().isNotEmpty) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expect(sheet, findsNothing);
    }

    expect(
      await deviceAction('record:ask-bar'),
      anyOf(isNull, startsWith('no host')),
    );
    addTearDown(() => deviceAction('record-stop'));

    // The bar over each tab.
    expect(bar, findsOneWidget);
    await beat(1500);
    await press(key('bar-tasks'));
    expect(tab(), PhoneTab.tasks);
    expect(bar, findsOneWidget);
    await beat();
    await press(key('bar-calendar'));
    expect(tab(), PhoneTab.calendar);
    expect(bar, findsOneWidget);
    await beat();
    await press(key('bar-notes'));
    expect(tab(), PhoneTab.notes);
    await beat(800);

    // A search finds a note; Back comes back to the box with what was
    // typed.
    await press(bar);
    expect(box, findsOneWidget);
    await beat();
    await type('lisbon');
    final found = key('command-menu-row-Lisbon trip');
    expect(found, findsOneWidget);
    await beat();
    await press(found);
    expect(box, findsNothing);
    await beat(1500);
    await press(back);
    expect(box, findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, 'lisbon');
    await beat();

    // A question: its answer rises over the page, then folds away.
    await tester.enterText(field, '');
    await tester.pump();
    await type('What is left for the Lisbon trip?');
    await beat(600);
    await press(key('kapy-ask-send'));
    expect(sheet, findsOneWidget);
    for (var i = 0; i < 40 && ai.answering; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: sheet,
        matching: find.textContaining('book the Sintra train'),
      ),
      findsOneWidget,
    );
    await beat(2500);
    await foldSheet();
    expect(bar, findsOneWidget);
    await beat();

    // A past chat, from the bar.
    await press(bar);
    await beat(800);
    await press(key('kapy-ask-chats'));
    expect(sheet, findsOneWidget);
    await beat();
    await press(key('kapy-ai-chat-groceries'));
    expect(
      find.descendant(
        of: sheet,
        matching: find.textContaining('Oat milk, eggs, lemons and'),
      ),
      findsOneWidget,
    );
    await beat(2000);
    await foldSheet();
    await beat(800);

    expect(
      await deviceAction('record-stop'),
      anyOf(isNull, startsWith('no host')),
    );
    expect(tester.takeException(), isNull);
  });
}
