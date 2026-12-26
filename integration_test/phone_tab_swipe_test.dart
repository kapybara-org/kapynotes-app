import 'dart:math' as math;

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
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:material_ui/material_ui.dart';

import '../test/fake_kapy_ai.dart';
import '../test/support/store_updates.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-tab-swipe-integration.json');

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
  'Call with Arjun\nPricing page by Friday.\n☐ Send the deck',
  'Groceries\nOat milk, eggs, lemons, coffee beans',
  'Lisbon trip\nFour days in May\n☐ Book the train',
  'Standup notes\nShip the export fix',
  'Budget\nRent 1,850\nGroceries 420\nTotal 2,270',
  'Reading list\nThe Overstory, Piranesi',
  'Offsite agenda\n☐ Book the room for Thursday',
  'Gym plan\nLegs, then 20 minutes of rowing',
  'Recipe: dal\nRed lentils, cumin, garlic',
  'Ideas\nA calmer onboarding',
];

/// The finger, drawn over the app for the recording: a simulator's own
/// recording shows no touches, and the test's swipes don't come from it.
class _Touches extends StatefulWidget {
  const _Touches({required this.child});

  final Widget child;

  @override
  State<_Touches> createState() => _TouchesState();
}

class _TouchesState extends State<_Touches> {
  final _down = <int, Offset>{};

  void _put(PointerEvent event) =>
      setState(() => _down[event.pointer] = event.localPosition);

  void _lift(PointerEvent event) => setState(() => _down.remove(event.pointer));

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _put,
      onPointerMove: _put,
      onPointerUp: _lift,
      onPointerCancel: _lift,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          for (final at in _down.values)
            Positioned(
              left: at.dx - 22,
              top: at.dy - 22,
              child: const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0x55000000),
                    border: Border.fromBorderSide(
                      BorderSide(color: Color(0xCCFFFFFF), width: 2),
                    ),
                  ),
                  child: SizedBox.square(dimension: 44),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

Map<String, Object?> _note(int i) {
  final edited = _now.subtract(Duration(hours: 5 * i + 1));
  return {
    'id': 'note-$i',
    'body': _bodies[i % _bodies.length],
    'createdAt': edited.millisecondsSinceEpoch,
    'updatedAt': edited.millisecondsSinceEpoch,
  };
}

void main() {
  final binding = offlineBinding();

  testWidgets('a sideways swipe on a tab turns to the tab beside it, '
      'slanted as a thumb swipes, from anywhere a row keeps no drag of its '
      'own, or along the bar', (tester) async {
    kapyAiAvailable = true;
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data['notes.v1'] = [for (var i = 0; i < 40; i++) _note(i)];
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
    final ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
    await tester.pumpWidget(
      _Touches(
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
    await Future<void>.delayed(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    PhoneTab tab() =>
        tester.widget<PhoneSpaces>(find.byType(PhoneSpaces).first).tab;
    final size = tester.getSize(find.byType(MaterialApp));
    final ratio = tester.view.devicePixelRatio;

    // The emulator's own finger, through adb, where the host can; else the
    // test's, moved as a 60 Hz screen reports a finger, a step each 16 ms.
    binding.shouldPropagateDevicePointerEvents = true;
    Future<void> swipe(
      Offset from,
      double across,
      double degrees,
      int ms,
    ) async {
      final by = Offset(
        across,
        -across.abs() * math.tan(degrees * math.pi / 180),
      );
      final to = from + by;
      final failed = await deviceAction(
        'swipe:${(from.dx * ratio).round()},${(from.dy * ratio).round()},'
        '${(to.dx * ratio).round()},${(to.dy * ratio).round()},$ms',
      );
      if (failed != null) {
        final steps = math.max(1, ms ~/ 16);
        final finger = await tester.startGesture(from);
        for (var i = 0; i < steps; i++) {
          await finger.moveBy(by / steps.toDouble());
          await tester.pump(const Duration(milliseconds: 16));
        }
        await finger.up();
      }
      await tester.pumpAndSettle();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
    }

    Offset row(Finder rows) => tester.getCenter(rows.hitTestable().at(1));
    final title = tester.getRect(
      find.byKey(const ValueKey('home-title-notes')),
    );
    final pin = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('swipe-pin-'),
    );

    expect(
      await deviceAction('record:tab-swipe'),
      anyOf(isNull, startsWith('no host')),
    );
    addTearDown(() => deviceAction('record-stop'));
    // Slanted 20° from beside the title, a slow drag: on to Tasks.
    await swipe(
      Offset(size.width * 0.75, title.center.dy + 44),
      -size.width * 0.5,
      20,
      300,
    );
    expect(tab(), PhoneTab.tasks);
    // Slanted 25° from the middle of Tasks' list, a flick: on to Calendar.
    await swipe(Offset(size.width * 0.7, size.height * 0.6), -110, 25, 90);
    expect(tab(), PhoneTab.calendar);
    // Calendar's week strip keeps its swipe: the week after, on Calendar.
    // A fling, as the strip turns on the finger's speed.
    await tester.fling(
      find.byKey(const ValueKey('phone-calendar-week')),
      Offset(-size.width * 0.5, 0),
      1000,
    );
    await tester.pumpAndSettle();
    expect(tab(), PhoneTab.calendar);
    expect(
      find.byKey(const ValueKey('phone-calendar-day-2025-11-26')),
      findsOneWidget,
    );
    // A quick flick back, 15°: Tasks.
    await swipe(Offset(size.width * 0.3, size.height * 0.55), 120, 15, 80);
    expect(tab(), PhoneTab.tasks);
    // Right from the middle of the list: Notes.
    await swipe(
      Offset(size.width * 0.3, size.height * 0.6),
      size.width * 0.5,
      10,
      250,
    );
    expect(tab(), PhoneTab.notes);
    // A note's row slides left to its buttons, and the tab stays.
    final rows = find.byType(NoteRow);
    await swipe(Offset(size.width * 0.8, row(rows).dy), -120, 0, 250);
    expect(tab(), PhoneTab.notes);
    expect(pin.hitTestable(), findsOneWidget);
    await tester.tapAt(Offset(size.width / 2, title.bottom + 24));
    await tester.pumpAndSettle();
    expect(pin.hitTestable(), findsNothing);
    // Right along the bar, from Notes' tab, the selection under the finger:
    // on to Tasks.
    await swipe(
      tester.getCenter(find.byKey(const ValueKey('bar-notes'))),
      size.width * 0.2,
      0,
      250,
    );
    expect(tab(), PhoneTab.tasks);
    // From the top of Tasks' list: on to Calendar.
    await swipe(
      Offset(size.width * 0.7, size.height * 0.35),
      -size.width * 0.4,
      0,
      250,
    );
    expect(tab(), PhoneTab.calendar);
    // Calendar is the last tab: on from the middle of its day, it stays.
    await swipe(
      Offset(size.width * 0.7, size.height * 0.6),
      -size.width * 0.4,
      0,
      250,
    );
    expect(tab(), PhoneTab.calendar);
    // And back: Tasks.
    await swipe(
      Offset(size.width * 0.3, size.height * 0.6),
      size.width * 0.4,
      0,
      250,
    );
    expect(tab(), PhoneTab.tasks);
    await deviceAction('record-stop');
    binding.shouldPropagateDevicePointerEvents = false;
  });
}
