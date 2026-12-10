import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/touch_sheet.dart';
import 'package:material_ui/material_ui.dart';

import 'support/store_updates.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'touch-sheet-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

/// The windows the iPhone Duo gives: the folded outer display, and the inner
/// one held either way up. Padding is the status column or band and the home
/// indicator.
const _folded = Size(466, 678);
const _foldedPadding = FakeViewPadding(right: 84, bottom: 34);
const _sideways = Size(951, 669);
const _sidewaysPadding = FakeViewPadding(right: 84, bottom: 34);
const _upright = Size(669, 951);
const _uprightPadding = FakeViewPadding(top: 82, bottom: 34);

void _window(WidgetTester tester, Size size, FakeViewPadding padding) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size
    ..padding = padding
    ..viewPadding = padding;
}

Future<void> _resize(
  WidgetTester tester,
  Size size,
  FakeViewPadding padding,
) async {
  _window(tester, size, padding);
  await tester.pumpAndSettle();
}

late _MemoryStore _store;
late NotesStore _notes;
late LayoutPrefs _prefs;
late ShortcutPrefs _shortcuts;

Future<void> _pump(
  WidgetTester tester, {
  required Size size,
  FakeViewPadding padding = FakeViewPadding.zero,
  required Widget Function(BuildContext context) opener,
}) async {
  _window(tester, size, padding);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(body: Builder(builder: opener)),
    ),
  );
  await tester.pumpAndSettle();
}

Widget _settingsOpener(BuildContext context) => TextButton(
  onPressed: () => showSettings(
    context,
    layoutPrefs: _prefs,
    shortcuts: _shortcuts,
    rates: RatesRepository(_store),
    notes: _notes,
    storeUpdates: AppPlatform.isMobile ? fakeStoreUpdates(_store) : null,
  ),
  child: const Text('open'),
);

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Rect _rectOf(WidgetTester tester, Finder finder) {
  final box = tester.renderObject<RenderBox>(finder);
  return box.localToGlobal(Offset.zero) & box.size;
}

final _settingsSheet = find.byKey(const ValueKey('settings-sheet'));

void main() {
  setUp(() async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    _store = _MemoryStore();
    _notes = NotesStore(_store);
    await _notes.load();
    _prefs = LayoutPrefs(_store)..load();
    _shortcuts = ShortcutPrefs(_store)..load();
  });

  group('Settings', () {
    testWidgets('is a 540 card centred in the safe area on the unfolded '
        'phone, sideways', (tester) async {
      await _pump(
        tester,
        size: _sideways,
        padding: _sidewaysPadding,
        opener: _settingsOpener,
      );
      await _open(tester);

      final rect = _rectOf(tester, _settingsSheet);
      expect(rect.width, kTouchCardWidth);
      expect(rect.center.dx, closeTo((0 + 867) / 2, 0.5));
      expect(rect.center.dy, closeTo((0 + 635) / 2, 0.5));
      expect(rect.top, greaterThan(0));
      expect(rect.bottom, lessThan(635));
    });

    testWidgets('is a 540 card centred in the safe area on the unfolded '
        'phone, upright', (tester) async {
      await _pump(
        tester,
        size: _upright,
        padding: _uprightPadding,
        opener: _settingsOpener,
      );
      await _open(tester);

      final rect = _rectOf(tester, _settingsSheet);
      expect(rect.width, kTouchCardWidth);
      expect(rect.center.dx, closeTo(669 / 2, 0.5));
      expect(rect.center.dy, closeTo((82 + 917) / 2, 0.5));
    });

    testWidgets('is today\'s bottom sheet on the folded phone', (tester) async {
      await _pump(
        tester,
        size: _folded,
        padding: _foldedPadding,
        opener: _settingsOpener,
      );
      await _open(tester);

      final rect = _rectOf(tester, _settingsSheet);
      expect(rect.width, 466);
      expect(rect.bottom, 678);
    });

    testWidgets('is today\'s bottom sheet, at Material\'s width, on a tablet', (
      tester,
    ) async {
      await _pump(
        tester,
        size: const Size(1024, 1366),
        opener: _settingsOpener,
      );
      await _open(tester);

      final rect = _rectOf(tester, _settingsSheet);
      expect(rect.width, 640);
      expect(rect.bottom, 1366);
    });

    testWidgets('stays one open route, on the same page, across the fold', (
      tester,
    ) async {
      await _pump(
        tester,
        size: _folded,
        padding: _foldedPadding,
        opener: _settingsOpener,
      );
      await _open(tester);
      await tester.tap(
        find.byKey(const ValueKey('settings-section-appearance')),
      );
      await tester.pumpAndSettle();

      final state = tester.state(find.byType(SettingsDialog));
      final route = ModalRoute.of(tester.element(find.byType(SettingsDialog)));
      expect(find.text('Appearance'), findsWidgets);
      expect(_rectOf(tester, _settingsSheet).bottom, 678);

      await _resize(tester, _sideways, _sidewaysPadding);
      expect(tester.state(find.byType(SettingsDialog)), same(state));
      expect(
        ModalRoute.of(tester.element(find.byType(SettingsDialog))),
        same(route),
      );
      expect(find.text('Appearance'), findsWidgets);
      expect(_rectOf(tester, _settingsSheet).width, kTouchCardWidth);

      await _resize(tester, _folded, _foldedPadding);
      expect(tester.state(find.byType(SettingsDialog)), same(state));
      expect(
        ModalRoute.of(tester.element(find.byType(SettingsDialog))),
        same(route),
      );
      expect(find.text('Appearance'), findsWidgets);
      final rect = _rectOf(tester, _settingsSheet);
      expect(rect.width, 466);
      expect(rect.bottom, 678);
    });

    testWidgets('goes back from the card as it did from the sheet', (
      tester,
    ) async {
      await _pump(
        tester,
        size: _sideways,
        padding: _sidewaysPadding,
        opener: _settingsOpener,
      );
      await _open(tester);
      await tester.tap(
        find.byKey(const ValueKey('settings-section-appearance')),
      );
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-section-appearance')),
        findsOneWidget,
      );

      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(_settingsSheet, findsNothing);
    });

    testWidgets('keeps its dialog on a computer', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      await _pump(tester, size: const Size(1280, 800), opener: _settingsOpener);
      await _open(tester);

      expect(find.byKey(const ValueKey('settings-dialog-content')), findsOne);
      expect(_settingsSheet, findsNothing);
      expect(find.byType(Dialog), findsOneWidget);
    });
  });

  group('showTouchSheet', () {
    Widget typing(BuildContext context) => TextButton(
      onPressed: () => showTouchSheet<void>(
        context,
        builder: (context) => Material(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(inTouchCard(context) ? 'card' : 'sheet'),
              const TextField(key: ValueKey('typed')),
            ],
          ),
        ),
      ),
      child: const Text('open'),
    );

    testWidgets('keeps what was typed when the window changes form', (
      tester,
    ) async {
      await _pump(
        tester,
        size: _folded,
        padding: _foldedPadding,
        opener: typing,
      );
      await _open(tester);
      expect(find.text('sheet'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('typed')), 'hello');

      await _resize(tester, _sideways, _sidewaysPadding);
      expect(find.text('card'), findsOneWidget);
      expect(find.text('hello'), findsOneWidget);

      await _resize(tester, _folded, _foldedPadding);
      expect(find.text('sheet'), findsOneWidget);
      expect(find.text('hello'), findsOneWidget);
    });

    testWidgets('is no wider than the safe area when that is narrower', (
      tester,
    ) async {
      await _pump(
        tester,
        size: const Size(600, 700),
        padding: const FakeViewPadding(right: 84),
        opener: typing,
      );
      await _open(tester);

      expect(find.text('card'), findsOneWidget);
      expect(
        _rectOf(tester, find.byType(TextField)).width,
        lessThanOrEqualTo(600 - 84),
      );
    });

    testWidgets('closes on a tap on the scrim, as a sheet does', (
      tester,
    ) async {
      await _pump(
        tester,
        size: _sideways,
        padding: _sidewaysPadding,
        opener: typing,
      );
      await _open(tester);
      expect(find.text('card'), findsOneWidget);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('card'), findsNothing);
    });
  });
}
