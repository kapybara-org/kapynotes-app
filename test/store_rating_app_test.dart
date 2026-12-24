import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/store_rating.dart';
import 'package:kapy_notes/data/writing_streak.dart';
import 'package:kapy_notes/ui/store_rating_scope.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'test_fonts.dart';

/// The app on [platform], opened before, with something written on
/// [daysWritten] earlier days, and [notes] to write in.
Future<NotesStore> _pumpApp(
  WidgetTester tester,
  TargetPlatform platform,
  MemoryStore store, {
  int daysWritten = 0,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = AppPlatform.isMobile
      ? const Size(393, 852)
      : const Size(1100, 760);
  addTearDown(tester.view.reset);
  store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  store.data[Onboarding.setupKey] = true;
  final today = WritingStreak.dayOf(clock.now());
  store.data['writingDays.v1'] = [
    for (var back = daysWritten; back > 0; back--) today - back * 3,
  ];
  final notes = NotesStore(store);
  await notes.load();
  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store),
      prefs: LayoutPrefs(store)..load(),
      shortcuts: ShortcutPrefs(store)..load(),
    ),
  );
  await tester.pumpAndSettle();
  return notes;
}

StoreRating? _rating(WidgetTester tester) =>
    StoreRatingScope.maybeOf(tester.element(find.byType(Overlay).first));

void main() {
  setUpAll(loadTestFonts);

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('on ${platform.name}, the app keeps a store rating and marks '
        'its first day', (tester) async {
      final store = MemoryStore();
      await _pumpApp(tester, platform, store);
      expect(_rating(tester), isNotNull);
      final kept = store.data[StoreRating.storeKey]! as Map;
      expect(kept.keys, ['firstDay']);
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(platform));

    testWidgets('on ${platform.name}, a fifth day with a note is a good '
        'moment', (tester) async {
      final store = MemoryStore();
      store.data[StoreRating.storeKey] = {
        'firstDay': clock
            .now()
            .subtract(const Duration(days: 30))
            .toIso8601String(),
      };
      final notes = await _pumpApp(tester, platform, store, daysWritten: 4);
      final rating = _rating(tester)!;
      expect(rating.waiting, isFalse);

      final note = notes.create();
      notes.updateBody(note.id, 'Groceries');
      await tester.pump();
      expect(notes.writingDays, 5);
      expect(rating.waiting, isTrue);
      // The app going away takes the moment with it.
      await tester.pumpWidget(const SizedBox());
      expect(rating.waiting, isFalse);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('on a computer, there is no store rating', (tester) async {
    final store = MemoryStore();
    await _pumpApp(tester, TargetPlatform.linux, store);
    expect(_rating(tester), isNull);
    expect(store.data[StoreRating.storeKey], isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
