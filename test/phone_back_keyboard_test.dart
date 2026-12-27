// KAP-613: on the Android emulator the keyboard sometimes came up as
// phone_back_test went back from a note, and stayed up. This replays that
// test's opens and backs and listens to the keyboard channel: no back asks
// for the keyboard, attaches a field to it or leaves anything under the list
// focused. An open asks for it only from a list, and only with the cursor put
// back on; a day picked never does (KAPY-192).
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'test_fonts.dart';

final _now = DateTime(2025, 11, 19, 9, 41);

Map<String, Object?> _note(String id, String body, DateTime edited) => {
  'id': id,
  'body': body,
  'createdAt': edited.millisecondsSinceEpoch,
  'updatedAt': edited.millisecondsSinceEpoch,
};

void main() {
  setUpAll(loadTestFonts);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  for (final putBack in [false, true]) {
    testWidgets(
      putBack
          ? 'with the cursor put back on, a note opened from a list asks for '
                'the keyboard, a day picked does not, and no back does'
          : 'by default no open asks for the keyboard, and no back does',
      (tester) => _opensAndBacks(tester, putBack: putBack),
    );
  }
}

Future<void> _opensAndBacks(
  WidgetTester tester, {
  required bool putBack,
}) async {
  AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  final store = MemoryStore();
  store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  if (putBack) store.data['readyToTypeOnOpen.v1'] = true;
  store.data['notes.v1'] = [
    _note('standup', 'Standup\nShip it', DateTime(2025, 11, 18, 9, 5)),
    _note('brief', 'Acme brief\nScope and dates', DateTime(2025, 11, 17, 8)),
    _note(
      'arjun',
      'Call with Arjun\nPricing page by Friday',
      DateTime(2025, 11, 19, 8, 55),
    ),
  ];
  final notes = NotesStore(store, now: () => _now);
  final folders = FolderStore(store, now: () => _now);
  final days = NoteDayStore(store, now: () => _now);
  await notes.load();
  await folders.load();
  await days.load();
  final work = folders.create('Work')!;
  folders.file(['brief'], work.id);
  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store),
      prefs: LayoutPrefs(store)..load(),
      shortcuts: ShortcutPrefs(store)..load(),
      folders: folders,
      days: days,
    ),
  );
  await tester.pumpAndSettle(const Duration(seconds: 1));

  final header = find.byKey(const ValueKey('phone-note-header'));
  final home = find.byKey(const ValueKey('home-title-notes'));
  final input = tester.testTextInput;
  Iterable<String> asked() => input.log.map((call) => call.method);
  Future<void> tap(Finder target) async {
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> open(Finder target, {bool day = false}) async {
    input.log.clear();
    await tap(target);
    expect(header, findsOneWidget);
    if (putBack && !day) {
      expect(asked(), contains('TextInput.show'), reason: '$target');
      expect(input.hasAnyClients, isTrue, reason: '$target');
    } else {
      expect(asked(), isNot(contains('TextInput.show')), reason: '$target');
      expect(input.isVisible, isFalse, reason: '$target');
    }
  }

  Future<void> leave(String how, {required bool byButton, Finder? to}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    input.log.clear();
    if (byButton) {
      await tap(find.byKey(const ValueKey('note-back')));
    } else {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    for (var frame = 0; frame < 200; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(header, findsNothing, reason: how);
    expect(to ?? home, findsOneWidget, reason: how);
    expect(
      FocusManager.instance.primaryFocus,
      isA<FocusScopeNode>(),
      reason: '$how: something under the list took focus',
    );
    expect(input.hasAnyClients, isFalse, reason: how);
    expect(asked(), isNot(contains('TextInput.show')), reason: how);
    expect(input.isVisible, isFalse, reason: how);
  }

  final arjun = find.widgetWithText(NoteRow, 'Call with Arjun');
  expect(header, findsOneWidget);
  await leave("the page's Back", byButton: true);
  await open(arjun);
  await leave("the phone's back", byButton: false);

  for (final byButton in [true, false]) {
    await open(arjun);
    await open(find.byKey(const ValueKey('day-strip-2025-11-18')), day: true);
    await leave(
      '${byButton ? "the page's Back" : "the phone's back"} from a day '
      'picked on a note',
      byButton: byButton,
    );
  }

  await tap(find.byKey(const ValueKey('sidebar-menu')));
  await tap(find.byKey(ValueKey('sidebar-notebook-${work.id}')));
  await open(find.widgetWithText(NoteRow, 'Acme brief'));
  await leave(
    "the phone's back from a note in a folder",
    byButton: false,
    to: find.byKey(ValueKey('phone-folder-${work.id}')),
  );
}
