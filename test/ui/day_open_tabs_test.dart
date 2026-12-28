// While the day at the row's start is open, the tabs fold to the open
// note's chip past it, whole, or where even the chip has no room before the
// row's right end, fade; never squeezed so that its count and ⌄ are cut, at
// any width a window takes, on each computer.
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'day-open-tabs-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  setUpAll(loadTestFonts);

  final date = find.byKey(const ValueKey('day-strip-date'));
  final chip = find.byKey(const ValueKey('note-tabs-folded'));

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets('on ${platform.name}, with two tabs open and the list '
        'hidden, the day opened at every width from 400 to 1000 leaves the '
        'folded tabs whole or faded', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('kapynotes/window_material'),
            (call) async => false,
          );
      for (var width = 400.0; width <= 1000; width += 10) {
        tester.view.physicalSize = Size(width, 720);
        final store = _Store();
        store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
        store.data[Onboarding.setupKey] = true;
        final notes = NotesStore(store, now: () => DateTime(2026, 12, 28, 15));
        await tester.runAsync(() async {
          await notes.load();
          notes.create(body: 'Groceries\nEggs');
          notes.create(body: 'Plan\nWrite the report');
        });
        final prefs = LayoutPrefs(store)..load();
        if (prefs.sidebarVisible) prefs.toggleSidebar();
        await tester.pumpWidget(
          KapyNotesApp(
            key: ValueKey(width),
            store: store,
            notes: notes,
            rates: RatesRepository(store),
            prefs: prefs,
            shortcuts: ShortcutPrefs(store)..load(),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(date, kind: PointerDeviceKind.mouse);
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            tester.takeException(),
            isNull,
            reason: 'at $width in frame $i',
          );
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'at $width, open');
        final shown = chip.hitTestable();
        if (shown.evaluate().isNotEmpty) {
          final row = tester.getRect(find.byKey(const ValueKey('page-more')));
          expect(
            tester.getRect(shown).right,
            lessThan(row.left),
            reason: 'the chip runs under the right end at $width',
          );
        }
      }
    });
  }
}
