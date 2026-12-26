import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/folders_ui.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/reminders/when_picker.dart';
import 'package:kapy_notes/ui/reminders/when_route.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/sharing_sheet.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:kapy_notes/ui/voice_note_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'support/store_updates.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'sheet-over-keyboard-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

const _phone = Size(390, 844);
const _keyboard = 300.0;

/// Where an iPhone's keyboard shows what is behind it: its four round
/// corners, and a point in its middle for good measure.
const _underKeyboard = [
  Offset(1, 844 - _keyboard + 1),
  Offset(388, 844 - _keyboard + 1),
  Offset(1, 843),
  Offset(388, 843),
  Offset(195, 844 - _keyboard / 2),
];

/// The foot of the screen, where the sheet stands with the keyboard down.
const _foot = [Offset(1, 843), Offset(388, 843), Offset(195, 800)];

/// The colour of each pixel the screen shows at [points].
Future<List<int>> _pixels(WidgetTester tester, List<Offset> points) async {
  final (bytes, width) = (await tester.runAsync(() async {
    final image = await captureImage(
      find.byType(MaterialApp).evaluate().single,
    );
    final data = await image.toByteData();
    final width = image.width;
    image.dispose();
    return (data!, width);
  }))!;
  int at(Offset point) {
    final i = (point.dy.round() * width + point.dx.round()) * 4;
    return Color.fromARGB(
      bytes.getUint8(i + 3),
      bytes.getUint8(i),
      bytes.getUint8(i + 1),
      bytes.getUint8(i + 2),
    ).toARGB32();
  }

  return [for (final point in points) at(point)];
}

void _window(WidgetTester tester, Size size, FakeViewPadding padding) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size
    ..padding = padding
    ..viewPadding = padding;
  addTearDown(tester.view.reset);
}

/// The keyboard up or down, as an iPhone reports it: the home indicator's
/// room is taken by the keyboard while it is up.
Future<void> _keyboardTo(WidgetTester tester, double height) async {
  tester.view
    ..viewInsets = FakeViewPadding(bottom: height)
    ..padding = FakeViewPadding(bottom: height > 0 ? 0 : 34);
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester, {
  required ThemeData theme,
  required void Function(BuildContext context) open,
  Size size = _phone,
  FakeViewPadding padding = const FakeViewPadding(bottom: 34),
}) async {
  _window(tester, size, padding);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => open(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

late _MemoryStore _store;
late NotesStore _notes;

typedef _Sheet = ({
  String name,
  void Function(BuildContext context) open,
  Color Function(CalcPalette palette) color,
});

final _sheets = <_Sheet>[
  (
    name: 'Kapy AI',
    open: (context) => showKapyAiSheet(
      context,
      rest: true,
      panel: (_, _, _) => const SizedBox.expand(),
    ),
    color: (palette) => palette.sidebarBackground,
  ),
  (
    name: "a voice note's window",
    open: (context) => openVoiceNoteDialog(
      context,
      ref: NoteVoiceRef(
        offset: 0,
        hash: 'a',
        key: Uint8List(32),
        bytes: 2048,
        durationMs: 60000,
        peaks: Uint8List.fromList(List.filled(100, 128)),
      ),
      state: VoiceChipState.done,
    ),
    color: (palette) => palette.surfaceBackground,
  ),
  (
    name: 'a sharing sheet',
    open: (context) => askFirst(
      context,
      title: 'Stop sharing?',
      body: 'Nobody else will see it.',
      action: 'Stop sharing',
    ),
    color: (palette) => palette.cardBackground,
  ),
  (
    name: 'Add notes',
    open: (context) => showAddNotesSheet(
      context,
      folder: const Folder(
        id: 'f',
        name: 'Trips',
        parentId: null,
        depth: 1,
        createdAt: 0,
      ),
      changes: ChangeNotifier(),
      notes: () => const [],
      dateOf: (_) => '',
      onAdd: (_) {},
    ),
    color: (palette) => palette.cardBackground,
  ),
  (
    name: 'Settings',
    open: (context) => showSettings(
      context,
      layoutPrefs: LayoutPrefs(_store)..load(),
      shortcuts: ShortcutPrefs(_store)..load(),
      rates: RatesRepository(_store),
      notes: _notes,
      storeUpdates: fakeStoreUpdates(_store),
    ),
    color: (palette) => palette.sidebarBackground,
  ),
  (
    name: 'When',
    open: (context) => showWhen(
      context,
      kind: WhenFor.task,
      now: () => DateTime(2026, 12, 26, 9),
      onSave: (_) {},
    ),
    color: (palette) => palette.cardBackground,
  ),
];

void main() {
  setUp(() async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    _store = _MemoryStore();
    _notes = NotesStore(_store);
    await _notes.load();
  });

  for (final sheet in _sheets) {
    for (final (mode, theme) in [
      ('light', KapyTheme.light),
      ('dark', KapyTheme.dark),
    ]) {
      testWidgets('${sheet.name}, $mode: its colour carries on behind the '
          'keyboard to the bottom of the screen, and with the keyboard down '
          'nothing extra is drawn', (tester) async {
        await _open(tester, theme: theme(), open: sheet.open);
        final color = sheet.color(tester.element(find.text('open')).palette);
        final down = await _pixels(tester, _foot);

        await _keyboardTo(tester, _keyboard);
        expect(
          await _pixels(tester, _underKeyboard),
          everyElement(color.toARGB32()),
          reason: 'the dimmed page shows through the keyboard\'s corners',
        );

        await _keyboardTo(tester, 0);
        expect(await _pixels(tester, _foot), down);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('Kapy AI pulled down over the keyboard takes its colour with '
      'it, leaving none behind once it is down to nothing', (tester) async {
    await _open(tester, theme: KapyTheme.light(), open: _sheets.first.open);
    final color = tester
        .element(find.text('open'))
        .palette
        .sidebarBackground
        .toARGB32();
    await _keyboardTo(tester, _keyboard);
    final sheet = find.byKey(const ValueKey('kapy-ai-sheet'));
    final rest = tester.getRect(sheet);

    final drag = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('kapy-ai-grabber'))),
    );
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(0, 10));
      await tester.pump();
    }
    expect(tester.getRect(sheet).top, greaterThan(rest.top + 50));
    expect(tester.getRect(sheet).bottom, rest.bottom);
    expect(
      await _pixels(tester, _underKeyboard),
      everyElement(color),
      reason: 'still up, the sheet goes on behind the keyboard',
    );

    for (var i = 0; i < 40; i++) {
      await drag.moveBy(const Offset(0, 10));
      await tester.pump();
    }
    expect(
      await _pixels(tester, _underKeyboard),
      everyElement(isNot(color)),
      reason: 'a sheet that is gone leaves no colour under the keyboard',
    );
    await drag.up();
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
  });

  testWidgets('a card over the unfolded phone draws nothing under the '
      'keyboard', (tester) async {
    const size = Size(669, 951);
    await _open(
      tester,
      theme: KapyTheme.light(),
      open: _sheets[2].open,
      size: size,
      padding: const FakeViewPadding(top: 82, bottom: 34),
    );
    const foot = [Offset(1, 950), Offset(667, 950), Offset(334, 800)];
    final down = await _pixels(tester, foot);
    final card = tester
        .element(find.text('open'))
        .palette
        .cardBackground
        .toARGB32();
    expect(down, everyElement(isNot(card)));

    await _keyboardTo(tester, _keyboard);
    expect(await _pixels(tester, foot), down);
  });
}
