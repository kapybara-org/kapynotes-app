import 'dart:ui' show Locale, Offset, Rect, Size;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/format.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:material_ui/material_ui.dart' show TextScaler, ThemeMode;
import 'package:kapy_notes/data/engine_provider.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/time_zones.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'preferences-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// Persists only when flushed, the way the file on disk does. A write still
/// sitting in the coalescing window simply is not there.
class _FlushOnlyStore extends LocalStore {
  _FlushOnlyStore() : super(fileName: 'flush-only-test.json');

  final Map<String, Object?> persisted = {};

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async => persisted.addAll(data);
}

void main() {
  test('desktop window geometry defaults to the tall portrait layout', () {
    final prefs = LayoutPrefs(_MemoryStore())..load();

    expect(prefs.windowSize, const Size(600, 720));
    expect(prefs.windowPosition, isNull);
    expect(prefs.windowBounds, isNull);
    expect(prefs.resultsVisible, isTrue);
    expect(prefs.hiddenFolderVisible, isTrue);
    expect(prefs.readyToTypeOnOpen, isTrue);
    expect(prefs.dailySeparatorsEnabled, isFalse);
    expect(prefs.spellCheckEnabled, isTrue);
    expect(prefs.writingFont, WritingFont.clean);
    expect(prefs.editorTextScale, LayoutPrefs.defaultEditorTextScale);
    expect(prefs.appTextSize, AppTextSize.standard);
    expect(prefs.transparencyEnabled, isFalse);
    expect(prefs.timeZoneId, isNull);
  });

  test('a date line each day is off on a new install, and stays on where '
      'the app was used before and never turned it off (KAP-1049)', () {
    final fresh = _MemoryStore();
    expect((LayoutPrefs(fresh)..load()).dailySeparatorsEnabled, isFalse);
    // Kept, so the welcome note this install makes next changes nothing.
    fresh.data['onboarding.v1'] = 1;
    expect((LayoutPrefs(fresh)..load()).dailySeparatorsEnabled, isFalse);

    for (final key in ['onboarding.v1', 'notes.v2', 'notes.v1']) {
      final before = _MemoryStore()
        ..data[key] = key == 'onboarding.v1' ? 1 : [];
      expect(
        (LayoutPrefs(before)..load()).dailySeparatorsEnabled,
        isTrue,
        reason: key,
      );
      expect(before.data['dailySeparators.v1'], isTrue);
    }

    final turnedOff = _MemoryStore()
      ..data['notes.v2'] = []
      ..data['dailySeparators.v1'] = false;
    expect((LayoutPrefs(turnedOff)..load()).dailySeparatorsEnabled, isFalse);
  });

  test('window, divider, and daily-section preferences survive reload', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();

    prefs.rememberWindowBounds(const Rect.fromLTWH(-120, 84, 684, 712));
    prefs.sidebarWidth = 318;
    prefs.resultsVisible = false;
    prefs.readyToTypeOnOpen = false;
    prefs.dailySeparatorsEnabled = false;
    prefs.spellCheckEnabled = false;
    prefs.writingFont = WritingFont.handwritten;
    prefs.editorTextScale = 1.4;
    prefs.appTextSize = AppTextSize.large;
    prefs.transparencyEnabled = true;

    final restored = LayoutPrefs(store)..load();
    expect(restored.windowSize, const Size(684, 712));
    expect(restored.windowPosition, const Offset(-120, 84));
    expect(restored.windowBounds, const Rect.fromLTWH(-120, 84, 684, 712));
    expect(restored.sidebarWidth, 318);
    expect(restored.resultsVisible, isFalse);
    expect(restored.readyToTypeOnOpen, isFalse);
    expect(restored.dailySeparatorsEnabled, isFalse);
    expect(restored.spellCheckEnabled, isFalse);
    expect(restored.writingFont, WritingFont.handwritten);
    expect(restored.editorTextScale, 1.4);
    expect(restored.appTextSize, AppTextSize.large);
    expect(restored.transparencyEnabled, isTrue);
  });

  test(
    'the cursor is put back on open by default except on a touch screen, and '
    'a choice made either way holds on both (KAPY-192, KAP-1049)',
    () {
      final store = _MemoryStore();
      final prefs = LayoutPrefs(store)..load();
      expect(prefs.readyToTypeOnOpenFor(touch: false), isTrue);
      expect(prefs.readyToTypeOnOpenFor(touch: true), isFalse);

      prefs.readyToTypeOnOpen = true;
      final on = LayoutPrefs(store)..load();
      expect(on.readyToTypeOnOpenFor(touch: true), isTrue);
      expect(on.readyToTypeOnOpenFor(touch: false), isTrue);

      on.readyToTypeOnOpen = false;
      final off = LayoutPrefs(store)..load();
      expect(off.readyToTypeOnOpenFor(touch: true), isFalse);
      expect(off.readyToTypeOnOpenFor(touch: false), isFalse);
    },
  );

  test('the smallest window is 400 wide by 520, and a window saved smaller '
      'comes back to it', () {
    expect(LayoutPrefs.minimumWindowSize, const Size(400, 520));
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();

    prefs.rememberWindowBounds(const Rect.fromLTWH(10, 20, 320, 300));
    expect(prefs.windowSize, const Size(400, 520));
    prefs.rememberWindowBounds(const Rect.fromLTWH(10, 20, 401, 521));
    expect(prefs.windowSize, const Size(401, 521));
    expect((LayoutPrefs(store)..load()).windowSize, const Size(401, 521));
  });

  test('a partial or invalid saved position is treated as a first launch', () {
    final missingY = _MemoryStore()
      ..data['windowX.v1'] = 320.0
      ..data['windowWidth.v1'] = 700.0;
    expect((LayoutPrefs(missingY)..load()).windowPosition, isNull);

    final invalid = _MemoryStore()
      ..data['windowX.v1'] = double.nan
      ..data['windowY.v1'] = 80.0;
    expect((LayoutPrefs(invalid)..load()).windowPosition, isNull);
  });

  test('resetting panel widths resets the notes list and nothing else', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    prefs.sidebarWidth = 360;
    prefs.resultsVisible = false;

    prefs.resetPanelWidths();

    expect(prefs.sidebarWidth, LayoutPrefs.defaultSidebarWidth);
    expect(
      prefs.resultsVisible,
      isFalse,
      reason: 'results have no width to reset, and hiding them is a choice',
    );
    expect(
      (LayoutPrefs(store)..load()).sidebarWidth,
      LayoutPrefs.defaultSidebarWidth,
    );
  });

  test('panel widths stop at compact usable sizes without hiding', () {
    final prefs = LayoutPrefs(_MemoryStore())..load();

    prefs.sidebarWidth = 1;

    expect(prefs.sidebarWidth, LayoutPrefs.minSidebarWidth);
    expect(prefs.resultsVisible, isTrue);
    expect(prefs.sidebarVisible, isFalse, reason: 'closed until asked for');
  });

  test('a setting is on disk before the app can be quit', () {
    // The real store only persists on flush, so a value left waiting in the
    // coalescing window is a value a quit would have thrown away.
    final store = _FlushOnlyStore();
    final prefs = LayoutPrefs(store)..load();

    prefs.writingFont = WritingFont.handwritten;
    prefs.editorTextScale = 1.2;
    prefs.appTextSize = AppTextSize.large;

    expect(
      store.persisted['writingFont.v1'],
      'handwritten',
      reason: 'changing then quitting must not lose the choice',
    );
    expect(store.persisted['editorTextScale.v1'], 1.2);
    expect(store.persisted['appTextSize.v1'], 'large');
  });

  test('the notes list remembers whether it was shown, and ignores the '
      'value older builds left behind', () {
    final store = _MemoryStore();
    store.data['sidebarVisible.v1'] = true;
    final prefs = LayoutPrefs(store)..load();
    expect(prefs.sidebarVisible, isFalse);

    prefs.toggleSidebar();
    expect(prefs.sidebarVisible, isTrue);

    // A second instance over the same storage is the next launch.
    final restarted = LayoutPrefs(store)..load();
    expect(restarted.sidebarVisible, isTrue);
    restarted.toggleSidebar();
    expect((LayoutPrefs(store)..load()).sidebarVisible, isFalse);
  });

  test('when old tasks were last gone through survives a launch, and '
      'clears', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    expect(prefs.oldTasksAsked, isNull);

    final at = DateTime(2026, 11, 20, 9, 30);
    prefs.oldTasksAsked = at;
    expect((LayoutPrefs(store)..load()).oldTasksAsked, at);

    prefs.oldTasksAsked = null;
    expect((LayoutPrefs(store)..load()).oldTasksAsked, isNull);
  });

  test('the Hidden Notes folder visibility survives a launch', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    expect(prefs.hiddenFolderVisible, isTrue);

    prefs.hiddenFolderVisible = false;

    expect(prefs.hiddenFolderVisible, isFalse);
    expect((LayoutPrefs(store)..load()).hiddenFolderVisible, isFalse);
  });

  test('deleting a note asks on no device by default, and a choice made '
      'before, either way, survives a launch (KAP-1049)', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.android,
    ]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      expect(
        (LayoutPrefs(_MemoryStore())..load()).askBeforeDeleting,
        isFalse,
        reason: '$platform',
      );
      // Don't ask again, chosen on a phone before, stays a no; the question
      // turned on stays on.
      for (final chosen in [false, true]) {
        final before = _MemoryStore()..data['askBeforeDeleting.v1'] = chosen;
        expect(
          (LayoutPrefs(before)..load()).askBeforeDeleting,
          chosen,
          reason: '$platform, chosen $chosen',
        );
      }
    }

    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    var notified = 0;
    prefs.addListener(() => notified++);
    prefs.askBeforeDeleting = true;
    prefs.askBeforeDeleting = true;

    expect(notified, 1);
    expect(store.data['askBeforeDeleting.v1'], isTrue);
    expect((LayoutPrefs(store)..load()).askBeforeDeleting, isTrue);

    prefs.askBeforeDeleting = false;
    expect((LayoutPrefs(store)..load()).askBeforeDeleting, isFalse);
  });

  test('startup note follows the last opened note by default', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();

    expect(prefs.defaultNoteId, isNull);
    prefs.lastOpenedNoteId = 'note-2';

    final restored = LayoutPrefs(store)..load();
    expect(restored.resolveOpeningNoteId(['note-1', 'note-2']), 'note-2');
  });

  test('recently opened notes are promoted, persisted, and pruned', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();

    prefs.lastOpenedNoteId = 'alpha';
    prefs.lastOpenedNoteId = 'bravo';
    prefs.lastOpenedNoteId = 'alpha';
    expect(prefs.recentlyOpenedNoteIds, ['alpha', 'bravo']);

    final restored = LayoutPrefs(store)..load();
    expect(restored.recentlyOpenedNoteIds, ['alpha', 'bravo']);

    restored.retainRecentlyOpenedNoteIds(const ['bravo', 'charlie']);
    expect(restored.recentlyOpenedNoteIds, ['bravo']);
    expect((LayoutPrefs(store)..load()).recentlyOpenedNoteIds, ['bravo']);
  });

  test('a fixed startup note falls back when it is deleted', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    prefs.lastOpenedNoteId = 'note-2';
    prefs.defaultNoteId = 'note-1';

    expect(prefs.resolveOpeningNoteId(['note-1', 'note-2']), 'note-1');
    expect(prefs.resolveOpeningNoteId(['note-2']), 'note-2');
    expect(prefs.defaultNoteId, isNull);
    expect(store.data['defaultNote.v1'], '');
  });

  test('number system follows the region until the user overrides it', () {
    final store = _MemoryStore();
    LayoutPrefs prefsIn(Locale locale) =>
        LayoutPrefs(store, locale: () => locale)..load();

    final indian = prefsIn(const Locale('en', 'IN'));
    expect(indian.numberSystem, NumberSystem.auto);
    expect(indian.digitGrouping, DigitGrouping.indian);
    expect(indian.exampleFor(NumberSystem.auto), '12,34,567');

    // A South Asian language with no region attached still means lakh.
    expect(prefsIn(const Locale('hi')).digitGrouping, DigitGrouping.indian);
    expect(
      prefsIn(const Locale('en', 'US')).digitGrouping,
      DigitGrouping.international,
    );

    // An explicit choice wins over the region, and survives a reload.
    prefsIn(const Locale('en', 'IN')).numberSystem = NumberSystem.international;
    final restored = prefsIn(const Locale('en', 'IN'));
    expect(restored.numberSystem, NumberSystem.international);
    expect(restored.digitGrouping, DigitGrouping.international);
    expect(restored.exampleFor(NumberSystem.indian), '12,34,567');
  });

  test('the device region outranks the language it is read in', () async {
    final store = _MemoryStore();
    // The configuration this went wrong in, and the one this Mac is in: the
    // language is English (US), the Region is India. Flutter only ever reports
    // the first, so "Match my region" wrote millions to somebody who counts in
    // crore.
    final prefs = LayoutPrefs(
      store,
      locale: () => const Locale('en', 'US'),
      region: () async => 'IN',
    )..load();

    // Until the platform answers, the locale still stands in.
    expect(prefs.digitGrouping, DigitGrouping.international);
    await pumpEventQueue();
    expect(prefs.digitGrouping, DigitGrouping.indian);
    expect(prefs.exampleFor(NumberSystem.auto), '12,34,567');
  });

  test(
    'a region the platform will not name leaves the language in charge',
    () async {
      final store = _MemoryStore();
      final prefs = LayoutPrefs(
        store,
        locale: () => const Locale('hi'),
        region: () async => null,
      )..load();
      await pumpEventQueue();

      expect(prefs.digitGrouping, DigitGrouping.indian);
    },
  );

  test('the region is only consulted for the automatic choice', () async {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(
      store,
      locale: () => const Locale('en', 'US'),
      region: () async => 'IN',
    )..load();
    prefs.numberSystem = NumberSystem.international;
    await pumpEventQueue();

    expect(prefs.digitGrouping, DigitGrouping.international);
  });

  // KAP-828: a plain number is in the device region's currency, read the way
  // the number system reads the region, until Settings › Currency picks one.
  test('a plain number is in the device region\'s currency, which outranks '
      'the language', () async {
    final prefs = LayoutPrefs(
      _MemoryStore(),
      locale: () => const Locale('en', 'US'),
      region: () async => 'IN',
    )..load();
    var told = 0;
    prefs.addListener(() => told++);
    expect(prefs.defaultCurrency, 'USD');
    await pumpEventQueue();
    expect(prefs.defaultCurrency, 'INR');
    expect(told, 1);

    final rates = RatesRepository(_MemoryStore());
    final engines = EngineProvider(rates, prefs, DateTime.now);
    addTearDown(engines.dispose);
    expect(engines.engine.defaultCurrency, 'INR');

    for (final (locale, currency) in [
      (const Locale('en', 'GB'), 'GBP'),
      (const Locale('de', 'DE'), 'EUR'),
      (const Locale('hi'), 'USD'),
    ]) {
      final other = LayoutPrefs(
        _MemoryStore(),
        locale: () => locale,
        region: () async => null,
      )..load();
      await pumpEventQueue();
      expect(other.defaultCurrency, currency, reason: '$locale');
    }
  });

  test("the engine follows the region's clock, and nothing else the region "
      'says', () {
    addTearDown(() => RegionTime.current.value = const RegionTime());
    final prefs = LayoutPrefs(_MemoryStore())..load();
    final engines = EngineProvider(
      RatesRepository(_MemoryStore()),
      prefs,
      () => DateTime.utc(2026, 1, 6, 18, 40),
    );
    addTearDown(engines.dispose);
    var told = 0;
    engines.addListener(() => told++);
    final first = engines.engine;
    expect(first.clock24, isTrue);

    RegionTime.current.value = const RegionTime(use24Hour: false);
    expect(told, 1);
    expect(engines.engine, isNot(same(first)));
    expect(engines.engine.clock24, isFalse);

    final twelve = engines.engine;
    RegionTime.current.value = const RegionTime(
      use24Hour: false,
      firstWeekday: DateTime.sunday,
    );
    expect(told, 1);
    expect(engines.engine, same(twelve));

    RegionTime.current.value = const RegionTime();
    expect(told, 2);
    expect(engines.engine.clock24, isTrue);
  });

  // KAP-889: a computer set to English (US), as a new Linux profile is, says
  // US wherever it is, so India's time zone reads as rupees.
  test('a device that says US, or nothing, in India\'s time zone is in '
      'rupees', () async {
    const india = Duration(hours: 5, minutes: 30);
    Future<LayoutPrefs> at(
      Duration offset, {
      String? region,
      Locale locale = const Locale('en', 'US'),
      String? zone,
    }) async {
      final store = _MemoryStore();
      if (zone != null) store.put('timeZone.v1', zone);
      final prefs = LayoutPrefs(
        store,
        locale: () => locale,
        region: () async => region,
        utcOffset: () => offset,
      )..load();
      await pumpEventQueue();
      return prefs;
    }

    expect((await at(india, region: 'US')).defaultCurrency, 'INR');
    expect((await at(india)).defaultCurrency, 'INR');
    expect(
      (await at(india, locale: const Locale('hi'))).defaultCurrency,
      'INR',
      reason: 'no region at all',
    );
    expect((await at(india, region: 'GB')).defaultCurrency, 'GBP');
    expect((await at(india, region: 'LK')).defaultCurrency, 'LKR');
    expect(
      (await at(const Duration(hours: -5), region: 'US')).defaultCurrency,
      'USD',
    );
    expect(
      (await at(
        Duration.zero,
        region: 'US',
        zone: 'Asia/Kolkata',
      )).defaultCurrency,
      'INR',
      reason: 'the time zone picked in Settings',
    );
    expect(
      (await at(
        Duration.zero,
        region: 'US',
        zone: 'Asia/Calcutta',
      )).defaultCurrency,
      'INR',
      reason: 'its old name',
    );
    expect(
      (await at(india, region: 'US', zone: 'America/New_York')).defaultCurrency,
      'USD',
    );

    final prefs = await at(Duration.zero, region: 'US');
    var told = 0;
    prefs.addListener(() => told++);
    prefs.timeZoneId = 'Asia/Kolkata';
    expect(prefs.defaultCurrency, 'INR');
    expect(told, 1);
  });

  test('Currency picks the currency a plain number is in, and keeps it', () {
    final store = _MemoryStore();
    LayoutPrefs open() => LayoutPrefs(
      store,
      locale: () => const Locale('en', 'US'),
      region: () async => null,
    )..load();

    final prefs = open();
    expect(prefs.currency, isNull);
    expect(prefs.regionCurrency, 'USD');
    var told = 0;
    prefs.addListener(() => told++);
    prefs.currency = 'inr';
    expect(prefs.currency, 'INR');
    expect(prefs.defaultCurrency, 'INR');
    expect(prefs.regionCurrency, 'USD');
    expect(told, 1);
    prefs.currency = 'INR';
    expect(told, 1);

    expect(open().defaultCurrency, 'INR');

    prefs.currency = null;
    expect(store.data['currency.v1'], '');
    expect(open().currency, isNull);
    expect(open().defaultCurrency, 'USD');

    store.put('currency.v1', 'rupees');
    expect(open().currency, isNull, reason: 'not a currency code');
  });

  test('an unreadable stored number system falls back to the region', () {
    final store = _MemoryStore()..put('numberSystem.v1', 'martian');
    final prefs = LayoutPrefs(store, locale: () => const Locale('en', 'GB'))
      ..load();

    expect(prefs.numberSystem, NumberSystem.auto);
    expect(prefs.digitGrouping, DigitGrouping.international);
  });

  test('an unreadable writing font falls back to the clean face', () {
    final store = _MemoryStore()..put('writingFont.v1', 'papyrus');
    final prefs = LayoutPrefs(store)..load();

    expect(prefs.writingFont, WritingFont.clean);
  });

  test(
    'the zoom steps through its levels, stays within them, and persists',
    () {
      final store = _MemoryStore();
      final prefs = LayoutPrefs(store)..load();
      expect(prefs.zoom, 1);

      final seen = <double>[];
      for (var i = 0; i < 8; i++) {
        prefs.zoomIn();
        seen.add(prefs.zoom);
      }
      expect(seen, [1.1, 1.25, 1.5, 1.75, 2, 2, 2, 2]);
      expect(store.data['zoom.v1'], 2);

      prefs.zoomOut();
      expect((LayoutPrefs(store)..load()).zoom, 1.75);

      for (var i = 0; i < 10; i++) {
        prefs.zoomOut();
      }
      expect(prefs.zoom, 0.8);

      prefs.resetZoom();
      expect(prefs.zoom, 1);
      expect((LayoutPrefs(store)..load()).zoom, 1);
      expect(prefs.editorTextScale, LayoutPrefs.defaultEditorTextScale);
    },
  );

  test('a stored zoom off the steps lands on the nearest one', () {
    for (final (stored, zoom) in [
      (1.3, 1.25),
      (7.0, 2.0),
      (0.1, 0.8),
      (double.nan, 1.0),
      (double.infinity, 1.0),
      ('large', 1.0),
    ]) {
      final store = _MemoryStore()..put('zoom.v1', stored);
      expect((LayoutPrefs(store)..load()).zoom, zoom, reason: '$stored');
    }
  });

  test('text sizes fall back safely and editor steps stay bounded', () {
    final store = _MemoryStore()
      ..put('appTextSize.v1', 'enormous')
      ..put('editorTextScale.v1', double.nan);
    final prefs = LayoutPrefs(store)..load();

    expect(prefs.appTextSize, AppTextSize.standard);
    expect(prefs.editorTextScale, LayoutPrefs.defaultEditorTextScale);

    for (var i = 0; i < 20; i++) {
      prefs.increaseEditorTextSize();
    }
    expect(prefs.editorTextScale, LayoutPrefs.maxEditorTextScale);

    for (var i = 0; i < 30; i++) {
      prefs.decreaseEditorTextSize();
    }
    expect(prefs.editorTextScale, LayoutPrefs.minEditorTextScale);

    prefs.resetEditorTextSize();
    expect(prefs.editorTextScale, LayoutPrefs.defaultEditorTextScale);
  });

  test('a size a pinch left between two steps is kept, and the steps go on '
      'to the next whole one (KAP-1107)', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    prefs.editorTextScale = 1.1283;
    expect(prefs.editorTextScale, 1.13);
    expect((LayoutPrefs(store)..load()).editorTextScale, 1.13);

    prefs.increaseEditorTextSize();
    expect(prefs.editorTextScale, 1.2);
    prefs.editorTextScale = 1.13;
    prefs.decreaseEditorTextSize();
    expect(prefs.editorTextScale, 1.1);
    prefs.decreaseEditorTextSize();
    expect(prefs.editorTextScale, 1);

    prefs.editorTextScale = 1.79;
    prefs.increaseEditorTextSize();
    expect(prefs.editorTextScale, LayoutPrefs.maxEditorTextScale);
    prefs.editorTextScale = 0.81;
    prefs.decreaseEditorTextSize();
    expect(prefs.editorTextScale, LayoutPrefs.minEditorTextScale);
  });

  test('app text size keeps the device accessibility scale', () {
    final scaler = AppTextSize.large.applyTo(const TextScaler.linear(1.5));

    expect(scaler.scale(10), 18);
    expect(
      AppTextSize.standard.applyTo(const TextScaler.linear(1.5)).scale(10),
      15,
    );
  });

  test('the last command used survives reload', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    expect(prefs.lastSlashCommand, isNull);
    prefs.lastSlashCommand = 'heading2';

    final reloaded = LayoutPrefs(store)..load();
    expect(reloaded.lastSlashCommand, 'heading2');
  });

  test('the camera opens in Photo the first time, then in the mode used '
      'last', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    expect(prefs.cameraVideo, isFalse);
    prefs.cameraVideo = true;

    final reloaded = LayoutPrefs(store)..load();
    expect(reloaded.cameraVideo, isTrue);
  });

  test('markdown in notes starts on, and a no survives reload', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    expect(prefs.markdownEnabled, isTrue);

    var notified = 0;
    prefs.addListener(() => notified++);
    prefs.markdownEnabled = false;
    prefs.markdownEnabled = false;

    expect(notified, 1);
    expect((LayoutPrefs(store)..load()).markdownEnabled, isFalse);
  });

  test('markdown in notes follows what this device stored, if anything', () {
    final never = _MemoryStore();
    expect((LayoutPrefs(never)..load()).markdownEnabled, isTrue);

    final switchedOff = _MemoryStore()..put('markdownInNotes.v1', false);
    expect((LayoutPrefs(switchedOff)..load()).markdownEnabled, isFalse);

    final switchedOn = _MemoryStore()..put('markdownInNotes.v1', true);
    expect((LayoutPrefs(switchedOn)..load()).markdownEnabled, isTrue);
  });

  test('time zone selection converts timestamps and survives reload', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();

    prefs.timeZoneId = 'Asia/Kolkata';
    final displayed = prefs.displayTime(DateTime.utc(2026, 9, 1, 18, 12));
    expect(displayed.hour, 23);
    expect(displayed.minute, 42);
    expect(displayed.timeZoneOffset, const Duration(hours: 5, minutes: 30));

    final restored = LayoutPrefs(store)..load();
    expect(restored.timeZoneId, 'Asia/Kolkata');

    restored.timeZoneId = null;
    expect(store.data['timeZone.v1'], '');
    expect((LayoutPrefs(store)..load()).timeZoneId, isNull);
  });

  test('an unreadable stored time zone follows the system', () {
    final store = _MemoryStore()..put('timeZone.v1', 'Mars/Olympus_Mons');
    final prefs = LayoutPrefs(store)..load();

    // Loading keeps the id as stored rather than checking it against the zone
    // table, which would parse the whole database in front of the first
    // frame. Readers normalize, so the effect is the same as no zone at all.
    final instant = DateTime.utc(2026, 9, 1, 18, 12);
    expect(prefs.displayTime(instant), instant.toLocal());
    expect(AppTimeZones.displayName(prefs.timeZoneId), 'System time zone');
    expect(AppTimeZones.normalize(prefs.timeZoneId), isNull);
  });

  test('a desktop app stays in the tray, and a no is remembered', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;

    final store = _MemoryStore();
    // The summon shortcut, the new-note shortcut and the tray icon all
    // assume the app is already running.
    expect((LayoutPrefs(store)..load()).keepRunningInBackground, isTrue);

    (LayoutPrefs(store)..load()).keepRunningInBackground = false;

    // The default only ever reaches somebody who has not answered. Once they
    // have, it stops having an opinion.
    expect((LayoutPrefs(store)..load()).keepRunningInBackground, isFalse);
  });

  test('a phone has no window to close and no tray to close it into', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;

    expect(
      (LayoutPrefs(_MemoryStore())..load()).keepRunningInBackground,
      isFalse,
    );
  });

  test('a phone ignores a stored desktop transparency choice', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    final store = _MemoryStore()..data['transparencyEnabled.v1'] = true;
    final prefs = LayoutPrefs(store)..load();

    expect(prefs.transparencyEnabled, isFalse);
    prefs.transparencyEnabled = true;
    expect(prefs.transparencyEnabled, isFalse);
  });

  group('appearance and paper', () {
    test('the system decides until somebody says otherwise', () {
      final store = _MemoryStore();
      final prefs = LayoutPrefs(store)..load();

      expect(prefs.appearance, AppearanceMode.system);
      expect(prefs.appearance.themeMode, ThemeMode.system);
      expect(prefs.paperStyle, PaperStyle.plain);

      prefs.appearance = AppearanceMode.dark;
      prefs.paperStyle = PaperStyle.ruled;

      final reloaded = LayoutPrefs(store)..load();
      expect(reloaded.appearance, AppearanceMode.dark);
      expect(reloaded.appearance.themeMode, ThemeMode.dark);
      expect(reloaded.paperStyle, PaperStyle.ruled);
    });

    test(
      'a value written by a later version falls back rather than throws',
      () {
        final store = _MemoryStore()
          ..data['appearance.v1'] = 'sepia'
          ..data['paper.v1'] = 'graph';
        final prefs = LayoutPrefs(store)..load();

        expect(prefs.appearance, AppearanceMode.system);
        expect(prefs.paperStyle, PaperStyle.plain);
      },
    );

    test('the theme has a signal of its own, narrower than the object', () {
      // The app root rebuilds its theme from this, and LayoutPrefs notifies
      // for every dragged pixel of the sidebar.
      final prefs = LayoutPrefs(_MemoryStore())..load();
      var themeSignals = 0;
      prefs.appearanceListenable.addListener(() => themeSignals++);

      prefs.sidebarWidth = LayoutPrefs.defaultSidebarWidth + 40;
      expect(themeSignals, 0);

      prefs.appearance = AppearanceMode.light;
      expect(themeSignals, 1);
    });
  });

  group('where the caret was left', () {
    test('is offered back the same day, and outlives the launch', () {
      final store = _MemoryStore();
      final prefs = LayoutPrefs(store)..load();
      expect(prefs.caretIn('n1'), isNull);

      prefs.rememberCaret('n1', 42);
      expect(prefs.caretIn('n1'), 42);
      expect((LayoutPrefs(store)..load()).caretIn('n1'), 42);
      // Each note keeps its own place.
      expect(prefs.caretIn('n2'), isNull);
    });

    test("is not offered back as today's on another day, but is kept as "
        'where the note was last left (KAP-1049)', () {
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      final store = _MemoryStore()
        ..data['caret.v1'] = {
          'n1': [42, yesterday.millisecondsSinceEpoch],
        };
      final prefs = LayoutPrefs(store)..load();

      expect(prefs.caretIn('n1'), isNull);
      expect(prefs.lastCaretIn('n1'), 42);
      expect(prefs.lastCaretIn('n2'), isNull);

      // Put back at the same place, it is today's again.
      prefs.rememberCaret('n1', 42);
      expect(prefs.caretIn('n1'), 42);
    });

    test('only the most recently left are kept', () {
      final now = DateTime.now();
      final store = _MemoryStore()
        ..data['caret.v1'] = {
          for (var i = 0; i < LayoutPrefs.keptCarets + 5; i++)
            'n$i': [
              i,
              now.subtract(Duration(minutes: i)).millisecondsSinceEpoch,
            ],
        };
      final prefs = LayoutPrefs(store)..load();

      expect(prefs.lastCaretIn('n0'), 0);
      expect(
        prefs.lastCaretIn('n${LayoutPrefs.keptCarets - 1}'),
        LayoutPrefs.keptCarets - 1,
      );
      expect(prefs.lastCaretIn('n${LayoutPrefs.keptCarets}'), isNull);
      expect(store.data['caret.v1'], hasLength(LayoutPrefs.keptCarets));
    });

    test('a record this version cannot read is dropped, not thrown on', () {
      final store = _MemoryStore()
        ..data['caret.v1'] = {
          'good': [7, DateTime.now().millisecondsSinceEpoch],
          'nonsense': 'not a pair',
          'short': [7],
          'negative': [-1, DateTime.now().millisecondsSinceEpoch],
        };
      final prefs = LayoutPrefs(store)..load();

      expect(prefs.caretIn('good'), 7);
      expect(prefs.caretIn('nonsense'), isNull);
      expect(prefs.caretIn('short'), isNull);
      expect(prefs.caretIn('negative'), isNull);
    });

    test('does not notify: the cursor moving is not a rebuild', () {
      final prefs = LayoutPrefs(_MemoryStore())..load();
      var notified = 0;
      prefs.addListener(() => notified++);

      prefs.rememberCaret('n1', 1);
      prefs.rememberCaret('n1', 2);

      expect(
        notified,
        0,
        reason: 'this moves with every keystroke; the sidebar must not',
      );
    });
  });

  test('the transparency amount persists, clamps and outlives the mode', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    expect(prefs.transparencyAmount, LayoutPrefs.defaultTransparencyAmount);

    prefs.transparencyAmount = 0.8;
    expect((LayoutPrefs(store)..load()).transparencyAmount, 0.8);

    prefs.transparencyAmount = 3;
    expect(prefs.transparencyAmount, 1);
    prefs.transparencyAmount = -1;
    expect(prefs.transparencyAmount, 0);

    // Off and on again finds the amount where it was left.
    prefs.transparencyAmount = 0.3;
    prefs.transparencyEnabled = false;
    expect((LayoutPrefs(store)..load()).transparencyAmount, 0.3);

    store.data['transparencyAmount.v1'] = 9;
    expect((LayoutPrefs(store)..load()).transparencyAmount, 1);
  });

  test('Windows keeps a transparency choice, Linux does not', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final store = _MemoryStore()..data['transparencyEnabled.v1'] = true;

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    expect((LayoutPrefs(store)..load()).transparencyEnabled, isTrue);

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    final linux = LayoutPrefs(store)..load();
    expect(linux.transparencyEnabled, isFalse);
    linux.transparencyEnabled = true;
    expect(linux.transparencyEnabled, isFalse);
  });

  test('the login-item default is spent once, and stays spent', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    expect(prefs.loginItemDefaultApplied, isFalse);

    prefs.markLoginItemDefaultApplied();

    // Written straight through rather than left in the coalescing window: a
    // launch that ends before the flush would apply the default a second
    // time, against a user who may have just turned it off.
    expect((LayoutPrefs(store)..load()).loginItemDefaultApplied, isTrue);
  });

  // The summon shortcut is registered system-wide, so the exact chord matters:
  // while the app runs, every other app loses it. Cmd/Ctrl+Shift+Space was
  // 1Password's Quick Access; Ctrl+Shift+X was VS Code's Extensions.
  test('the summon shortcut avoids the combinations other apps claim', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    final mac = ShortcutPrefs.defaultFor(ShortcutAction.openApp)!;
    expect(mac.keycapLabel, '⌥⇧⌘L');
    expect(mac.control, isFalse, reason: 'Control+Option is VoiceOver');

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    final windows = ShortcutPrefs.defaultFor(ShortcutAction.openApp)!;
    expect(windows.keycapLabel, 'Alt+Shift+L');
    expect(
      windows.control,
      isFalse,
      reason:
          'Ctrl+Alt is AltGr on many layouts, and Ctrl+Shift is where other '
          'apps keep their own shortcuts',
    );
    expect(windows.meta, isFalse, reason: 'Win chords belong to Windows');
  });

  // The second and last shortcut the OS hears. It mirrors the summon chord so
  // that one teaches the other, and it must not sit on the in-app Cmd/Ctrl+N.
  test('the global new-note shortcut mirrors the summon chord', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    final mac = ShortcutPrefs.defaultFor(ShortcutAction.newNoteAnywhere)!;
    expect(mac.keycapLabel, '⌥⇧⌘N');

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    final windows = ShortcutPrefs.defaultFor(ShortcutAction.newNoteAnywhere)!;
    expect(
      windows.keycapLabel,
      'Alt+Shift+N',
      reason: "Ctrl+Shift+N is Explorer's New folder",
    );

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      final summon = ShortcutPrefs.defaultFor(ShortcutAction.openApp)!;
      final newNote = ShortcutPrefs.defaultFor(ShortcutAction.newNoteAnywhere)!;
      expect(
        [newNote.meta, newNote.control, newNote.alt, newNote.shift],
        [summon.meta, summon.control, summon.alt, summon.shift],
        reason: 'same modifiers as the summon chord on $platform',
      );
    }
  });

  // The key every machine already uses to take a row out of a list, which is
  // the whole point of changing it: Cmd+Delete is the Finder's and Apple
  // Notes', Shift+Delete is Explorer's.
  test('archiving a note answers the key the machine itself uses', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    final mac = ShortcutPrefs.defaultFor(ShortcutAction.deleteNote)!;
    expect(mac.logicalKey, LogicalKeyboardKey.backspace);
    expect(
      [mac.meta, mac.control, mac.alt, mac.shift],
      [true, false, false, false],
    );
    expect(mac.keycapLabel, '⌘⌫');
    expect(mac.keycapLabel, '⌘⌫');

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    final windows = ShortcutPrefs.defaultFor(ShortcutAction.deleteNote)!;
    expect(windows.logicalKey, LogicalKeyboardKey.delete);
    expect(
      [windows.meta, windows.control, windows.alt, windows.shift],
      [false, false, false, true],
    );
    expect(windows.keycapLabel, 'Shift+Delete');
    expect(windows.keycapLabel, 'Shift+Delete');
  });

  test("a Mac's keycap prints its delete keys as its menus do, and Settings "
      'keeps their names', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    const forward = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.delete,
      physicalKey: PhysicalKeyboardKey.delete,
      alt: true,
      meta: true,
    );
    const back = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.backspace,
      physicalKey: PhysicalKeyboardKey.backspace,
      control: true,
    );

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    expect(forward.keycapLabel, '⌥⌘⌦');
    expect(back.keycapLabel, '⌃⌫');
    expect(forward.keyLabel, 'Forward Delete');
    expect(back.keyLabel, 'Delete');

    for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      expect(back.keycapLabel, 'Ctrl+Backspace', reason: platform.name);
    }
  });

  test('a keycap prints a chord the way the keyboard does', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    const everything = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyK,
      physicalKey: PhysicalKeyboardKey.keyK,
      meta: true,
      control: true,
      alt: true,
      shift: true,
    );

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    expect(
      ShortcutPrefs.defaultFor(ShortcutAction.findNotes)!.keycapLabel,
      '⌘K',
    );
    // The order a Mac's own menus print modifiers in.
    expect(everything.keycapLabel, '⌃⌥⇧⌘K');

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    expect(
      ShortcutPrefs.defaultFor(ShortcutAction.findNotes)!.keycapLabel,
      'Ctrl+K',
    );
    expect(everything.keycapLabel, 'Ctrl+Alt+Shift+Win+K');

    // The same key is Super on a Linux desktop, which is what its own
    // keyboard settings, and this app's recorder, call it.
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    expect(everything.keycapLabel, 'Ctrl+Alt+Shift+Super+K');
  });

  // Search has K wherever the caret is, Link is Shift+K, and Shift+F is
  // Search's second key, on every platform, so the keycaps in Settings, the
  // sidebar and the menu bar read the same chord the site and the README name.
  test('Search is Cmd or Ctrl+K and Shift+F too, Link is Shift+K, and Find '
      'in note is F', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    const expected = {
      TargetPlatform.macOS: (
        search: '⌘K',
        alias: '⇧⌘F',
        link: '⇧⌘K',
        find: '⌘F',
      ),
      TargetPlatform.windows: (
        search: 'Ctrl+K',
        alias: 'Ctrl+Shift+F',
        link: 'Ctrl+Shift+K',
        find: 'Ctrl+F',
      ),
      TargetPlatform.linux: (
        search: 'Ctrl+K',
        alias: 'Ctrl+Shift+F',
        link: 'Ctrl+Shift+K',
        find: 'Ctrl+F',
      ),
    };
    for (final MapEntry(key: platform, value: keys) in expected.entries) {
      AppPlatform.debugTargetPlatformOverride = platform;
      final prefs = ShortcutPrefs(_MemoryStore())..load();
      expect(
        ShortcutPrefs.defaultFor(ShortcutAction.findNotes)!.keycapLabel,
        keys.search,
        reason: platform.name,
      );
      expect(
        prefs.findNotesAlias!.keycapLabel,
        keys.alias,
        reason: platform.name,
      );
      expect(
        ShortcutPrefs.defaultFor(ShortcutAction.formatLink)!.keycapLabel,
        keys.link,
        reason: platform.name,
      );
      expect(
        ShortcutPrefs.defaultFor(ShortcutAction.findInNote)!.keycapLabel,
        keys.find,
        reason: platform.name,
      );
      expect(
        prefs.conflictFor(
          ShortcutAction.findNotes,
          prefs.bindingFor(ShortcutAction.findNotes)!,
        ),
        isNull,
        reason: platform.name,
      );
    }
  });

  test('a chord can be found by the modifier words a person types', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final chord = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyL,
      physicalKey: PhysicalKeyboardKey.keyL,
      meta: true,
      alt: true,
      shift: true,
    );

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    expect(
      chord.modifierWords,
      containsAll(['Cmd', 'Command', 'Option', 'Shift']),
    );
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    expect(chord.modifierWords, containsAll(['Alt', 'Shift', 'Win']));
    expect(chord.modifierWords, isNot(contains('Cmd')));
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    expect(chord.modifierWords, contains('Super'));
    expect(
      ShortcutPrefs.defaultFor(ShortcutAction.findNotes)!.modifierWords,
      contains('Ctrl'),
    );
  });

  test('Hidden Notes uses Control Cmd H on a Mac, where Cmd H hides the app, '
      'and Ctrl H elsewhere', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    expect(
      ShortcutPrefs.defaultFor(ShortcutAction.toggleHiddenFolder)!.keycapLabel,
      '⌃⌘H',
    );

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    expect(
      ShortcutPrefs.defaultFor(ShortcutAction.toggleHiddenFolder)!.keycapLabel,
      'Ctrl+H',
    );
  });

  group('Hidden Notes on a Mac moves off Cmd H', () {
    const commandH = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyH,
      physicalKey: PhysicalKeyboardKey.keyH,
      meta: true,
    );
    const controlCommandH = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyH,
      physicalKey: PhysicalKeyboardKey.keyH,
      meta: true,
      control: true,
    );
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    test('an install still on Cmd H is moved to Control Cmd H, and it is '
        'written back', () {
      final store = _MemoryStore();
      store.data['shortcuts.v1'] = {'toggleHiddenFolder': commandH.toJson()};

      ShortcutPrefs(store).load();

      final reloaded = ShortcutPrefs(store)..load();
      expect(
        reloaded.bindingFor(ShortcutAction.toggleHiddenFolder),
        controlCommandH,
      );
      expect(
        reloaded.conflictFor(ShortcutAction.toggleHiddenFolder, commandH),
        isNull,
      );
    });

    test('a key the person chose for Hidden Notes stays theirs', () {
      const chosen = ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyH,
        physicalKey: PhysicalKeyboardKey.keyH,
        meta: true,
        alt: true,
        shift: true,
      );
      final store = _MemoryStore();
      store.data['shortcuts.v1'] = {'toggleHiddenFolder': chosen.toJson()};

      final prefs = ShortcutPrefs(store)..load();

      expect(prefs.bindingFor(ShortcutAction.toggleHiddenFolder), chosen);
    });

    test(
      'Cmd H stays while something else already answers to Control Cmd H',
      () {
        final store = _MemoryStore();
        store.data['shortcuts.v1'] = {
          'toggleHiddenFolder': commandH.toJson(),
          'printNote': controlCommandH.toJson(),
        };

        final prefs = ShortcutPrefs(store)..load();

        expect(prefs.bindingFor(ShortcutAction.toggleHiddenFolder), commandH);
        expect(prefs.bindingFor(ShortcutAction.printNote), controlCommandH);
      },
    );

    test('Windows keeps Ctrl H', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      const controlH = ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyH,
        physicalKey: PhysicalKeyboardKey.keyH,
        control: true,
      );
      final store = _MemoryStore();
      store.data['shortcuts.v1'] = {'toggleHiddenFolder': controlH.toJson()};

      final prefs = ShortcutPrefs(store)..load();

      expect(prefs.bindingFor(ShortcutAction.toggleHiddenFolder), controlH);
      expect(
        ShortcutPrefs.defaultFor(ShortcutAction.toggleHiddenFolder),
        controlH,
      );
    });
  });

  test('an install still on the old archive chord is moved across', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      final useMeta = platform == TargetPlatform.macOS;
      final store = _MemoryStore();
      // What it shipped as: Cmd+Shift+Delete and Ctrl+Shift+Delete.
      store.data['shortcuts.v1'] = {
        'deleteNote': ShortcutBinding(
          logicalKey: useMeta
              ? LogicalKeyboardKey.backspace
              : LogicalKeyboardKey.delete,
          physicalKey: useMeta
              ? PhysicalKeyboardKey.backspace
              : PhysicalKeyboardKey.delete,
          meta: useMeta,
          control: !useMeta,
          shift: true,
        ).toJson(),
      };

      ShortcutPrefs(store).load();

      // Read back from disk, so the move is known to have been written.
      final reloaded = ShortcutPrefs(store)..load();
      expect(
        reloaded.bindingFor(ShortcutAction.deleteNote),
        ShortcutPrefs.defaultFor(ShortcutAction.deleteNote)!,
        reason: 'deleteNote on $platform',
      );
    }
  });

  // Somebody who chose the old chord for themselves is not "still on the
  // default", and keeps it.
  test('a chord the reader picked for archiving is left alone', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;

    final chosen = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyK,
      physicalKey: PhysicalKeyboardKey.keyK,
      meta: true,
      shift: true,
    );
    final store = _MemoryStore();
    store.data['shortcuts.v1'] = {'deleteNote': chosen.toJson()};

    final prefs = ShortcutPrefs(store)..load();

    expect(prefs.bindingFor(ShortcutAction.deleteNote), chosen);
  });

  test('no two shortcuts ship on the same combination', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      final claimed = <ShortcutBinding, ShortcutAction>{};
      for (final action in ShortcutAction.values) {
        final binding = ShortcutPrefs.defaultFor(action);
        if (binding == null) continue;
        expect(
          claimed[binding],
          isNull,
          reason:
              '${action.name} ships on ${binding.keycapLabel}, which '
              '${claimed[binding]?.name} already has on $platform',
        );
        claimed[binding] = action;
      }
    }
  });

  test(
    'only the summon, new-note and menu bar panel shortcuts reach the OS',
    () {
      expect(ShortcutAction.values.where((action) => action.isGlobal), [
        ShortcutAction.openApp,
        ShortcutAction.newNoteAnywhere,
        ShortcutAction.openMenuBarPanel,
      ]);
    },
  );

  // The summon chord is heard system-wide, so one of the app's own chords a
  // single modifier away from it is a slip that hides the window: Alt+Shift+X
  // sat beside strikethrough's Ctrl+Shift+X, and ⇧⌥⌘X beside its ⇧⌘X.
  test('no default sits on or one modifier from the summon shortcut', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    Set<String> held(ShortcutBinding binding) => {
      if (binding.meta) 'meta',
      if (binding.control) 'control',
      if (binding.alt) 'alt',
      if (binding.shift) 'shift',
    };
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      final summon = ShortcutPrefs.defaultFor(ShortcutAction.openApp)!;
      for (final action in ShortcutAction.values) {
        if (action == ShortcutAction.openApp) continue;
        final binding = ShortcutPrefs.defaultFor(action);
        if (binding == null || binding.logicalKey != summon.logicalKey) {
          continue;
        }
        final a = held(summon);
        final b = held(binding);
        final apart = a.difference(b).union(b.difference(a)).length;
        final swapped = apart == 2 && a.length == b.length;
        expect(
          apart > 1 && !swapped,
          isTrue,
          reason:
              '${action.name} is ${binding.keycapLabel} beside summon\'s '
              '${summon.keycapLabel} on ${platform.name}',
        );
      }
    }
  });

  test('an install still on the X summon shortcut moves to L once', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      final useMeta = platform == TargetPlatform.macOS;
      final store = _MemoryStore();
      store.data['shortcuts.v1'] = {
        'openApp': ShortcutBinding(
          logicalKey: LogicalKeyboardKey.keyX,
          physicalKey: PhysicalKeyboardKey.keyX,
          meta: useMeta,
          alt: true,
          shift: true,
        ).toJson(),
      };

      ShortcutPrefs(store).load();
      expect(
        (store.data['shortcuts.v1']! as Map)['openApp'],
        ShortcutPrefs.defaultFor(ShortcutAction.openApp)!.toJson(),
        reason: platform.name,
      );

      final reloaded = ShortcutPrefs(store)..load();
      expect(
        reloaded.bindingFor(ShortcutAction.openApp)!.keycapLabel,
        useMeta ? '⌥⇧⌘L' : 'Alt+Shift+L',
        reason: platform.name,
      );
    }
  });

  test('a summon shortcut the person chose stays where they put it', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    const chosen = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyK,
      physicalKey: PhysicalKeyboardKey.keyK,
      alt: true,
      shift: true,
    );
    final store = _MemoryStore();
    store.data['shortcuts.v1'] = {'openApp': chosen.toJson()};

    expect(
      (ShortcutPrefs(store)..load()).bindingFor(ShortcutAction.openApp),
      chosen,
    );
  });

  test('the X summon shortcut stays where L is already taken', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    const oldSummon = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyX,
      physicalKey: PhysicalKeyboardKey.keyX,
      alt: true,
      shift: true,
    );
    final boldOnL = ShortcutPrefs.defaultFor(ShortcutAction.openApp)!;
    final store = _MemoryStore();
    store.data['shortcuts.v1'] = {
      'openApp': oldSummon.toJson(),
      'formatBold': boldOnL.toJson(),
    };

    final prefs = ShortcutPrefs(store)..load();

    expect(prefs.bindingFor(ShortcutAction.openApp), oldSummon);
    expect(prefs.bindingFor(ShortcutAction.formatBold), boldOnL);
  });

  test('the X summon shortcut picked again in Settings outlasts a restart', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    const oldSummon = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyX,
      physicalKey: PhysicalKeyboardKey.keyX,
      alt: true,
      shift: true,
    );
    final store = _MemoryStore();
    store.data['shortcuts.v1'] = {'openApp': oldSummon.toJson()};
    final moved = ShortcutPrefs(store)..load();
    expect(moved.bindingFor(ShortcutAction.openApp)!.keyLabel, 'L');

    moved.update(ShortcutAction.openApp, oldSummon);

    final reloaded = ShortcutPrefs(store)..load();
    expect(
      reloaded.bindingFor(ShortcutAction.openApp)!.keycapLabel,
      'Alt+Shift+X',
    );

    reloaded.update(
      ShortcutAction.openApp,
      ShortcutPrefs.defaultFor(ShortcutAction.openApp)!,
    );
    expect((store.data['shortcuts.v1']! as Map)['repicked'], isEmpty);
  });

  test(
    'an install still on the 1Password-shadowed shortcut is moved across',
    () {
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;

      // What 1.0.0 wrote to disk.
      final store = _MemoryStore();
      store.data['shortcuts.v1'] = {
        'openApp': ShortcutBinding(
          logicalKey: LogicalKeyboardKey.space,
          physicalKey: PhysicalKeyboardKey.space,
          meta: true,
          shift: true,
        ).toJson(),
      };

      final prefs = ShortcutPrefs(store)..load();
      expect(prefs.bindingFor(ShortcutAction.openApp)!.keycapLabel, '⌥⇧⌘L');

      // Written back, so the move survives a restart.
      final reloaded = ShortcutPrefs(store)..load();
      expect(reloaded.bindingFor(ShortcutAction.openApp)!.keycapLabel, '⌥⇧⌘L');
    },
  );

  test('an install still on the old system-wide pair is moved across', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      final useMeta = platform == TargetPlatform.macOS;

      // What the pair shipped as until now: Option+Cmd+X and +N on macOS,
      // Ctrl+Shift+X and +N on Windows.
      final store = _MemoryStore();
      store.data['shortcuts.v1'] = {
        'openApp': ShortcutBinding(
          logicalKey: LogicalKeyboardKey.keyX,
          physicalKey: PhysicalKeyboardKey.keyX,
          meta: useMeta,
          control: !useMeta,
          alt: useMeta,
          shift: !useMeta,
        ).toJson(),
        'newNoteAnywhere': ShortcutBinding(
          logicalKey: LogicalKeyboardKey.keyN,
          physicalKey: PhysicalKeyboardKey.keyN,
          meta: useMeta,
          control: !useMeta,
          alt: useMeta,
          shift: !useMeta,
        ).toJson(),
      };

      ShortcutPrefs(store).load();

      // Checked after a second load, so the move is known to be on disk.
      final reloaded = ShortcutPrefs(store)..load();
      for (final action in [
        ShortcutAction.openApp,
        ShortcutAction.newNoteAnywhere,
      ]) {
        expect(
          reloaded.bindingFor(action),
          ShortcutPrefs.defaultFor(action),
          reason: '${action.name} on $platform',
        );
      }
    }
  });

  // The user put something of their own on the chord the new default wants.
  // Moving across anyway would leave two actions on one key, and the
  // system-wide one would swallow the other.
  test('an old default is kept when its replacement is already taken', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;

    final oldNewNote = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyN,
      physicalKey: PhysicalKeyboardKey.keyN,
      control: true,
      shift: true,
    );
    final boldOnAltShiftN = ShortcutPrefs.defaultFor(
      ShortcutAction.newNoteAnywhere,
    )!;
    final store = _MemoryStore();
    store.data['shortcuts.v1'] = {
      'newNoteAnywhere': oldNewNote.toJson(),
      'formatBold': boldOnAltShiftN.toJson(),
    };

    final prefs = ShortcutPrefs(store)..load();

    expect(prefs.bindingFor(ShortcutAction.newNoteAnywhere), oldNewNote);
    expect(prefs.bindingFor(ShortcutAction.formatBold), boldOnAltShiftN);
  });

  test('a shortcut the user chose themselves is left alone', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;

    final chosen = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.f9,
      physicalKey: PhysicalKeyboardKey.f9,
      control: true,
    );
    final store = _MemoryStore();
    store.data['shortcuts.v1'] = {'openApp': chosen.toJson()};

    final prefs = ShortcutPrefs(store)..load();
    expect(prefs.bindingFor(ShortcutAction.openApp)!, chosen);
  });

  test('shortcuts are editable, persistent, and cannot collide', () {
    final store = _MemoryStore();
    final prefs = ShortcutPrefs(store)..load();
    final replacement = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyU,
      physicalKey: PhysicalKeyboardKey.keyU,
      control: true,
      shift: true,
    );

    expect(prefs.bindingFor(ShortcutAction.openApp)!.keyLabel, 'L');
    expect(prefs.conflictFor(ShortcutAction.findNotes, replacement), isNull);

    prefs.update(ShortcutAction.findNotes, replacement);
    expect(
      prefs.conflictFor(ShortcutAction.newNote, replacement),
      ShortcutAction.findNotes,
    );

    final restored = ShortcutPrefs(store)..load();
    expect(restored.bindingFor(ShortcutAction.findNotes)!, replacement);
  });

  test('the camera opens on Shift and P, and that chord is checked against '
      'every other key', () {
    for (final (platform, meta) in [
      (TargetPlatform.macOS, true),
      (TargetPlatform.windows, false),
    ]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final prefs = ShortcutPrefs(_MemoryStore())..load();
      final camera = prefs.bindingFor(ShortcutAction.openCamera)!;
      expect(camera.logicalKey, LogicalKeyboardKey.keyP, reason: platform.name);
      expect(camera.shift, isTrue);
      expect(camera.meta, meta);
      expect(camera.control, !meta);
      expect(camera.alt, isFalse);
      expect(ShortcutAction.openCamera.label, 'Open the camera');
      expect(
        ShortcutAction.openCamera.description,
        'Take a photo or record a video for the note',
      );
      for (final action in ShortcutAction.values) {
        if (action == ShortcutAction.openCamera) continue;
        expect(
          prefs.bindingFor(action),
          isNot(camera),
          reason: '${platform.name}: ${action.name}',
        );
      }
      expect(
        prefs.conflictFor(ShortcutAction.findNotes, camera),
        ShortcutAction.openCamera,
      );
    }
  });

  test('a key someone already set keeps the camera off it until they '
      'choose one', () {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final taken = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyP,
      physicalKey: PhysicalKeyboardKey.keyP,
      control: true,
      shift: true,
    );
    final store = _MemoryStore();
    store.data['shortcuts.v1'] = {'findNotes': taken.toJson()};
    final prefs = ShortcutPrefs(store)..load();
    expect(prefs.bindingFor(ShortcutAction.findNotes), taken);
    expect(prefs.bindingFor(ShortcutAction.openCamera), isNull);
  });

  test('formatting shortcuts have distinct OS-specific defaults', () {
    final prefs = ShortcutPrefs(_MemoryStore())..load();
    final defaults = [
      for (final action in ShortcutAction.values) ?prefs.bindingFor(action),
    ];

    expect(defaults.toSet(), hasLength(defaults.length));
    expect(
      prefs.bindingFor(ShortcutAction.cycleTextStyle)!.logicalKey,
      LogicalKeyboardKey.keyH,
    );
    expect(
      prefs.bindingFor(ShortcutAction.formatBold)!.logicalKey,
      LogicalKeyboardKey.keyB,
    );
    expect(
      prefs.bindingFor(ShortcutAction.formatItalic)!.logicalKey,
      LogicalKeyboardKey.keyI,
    );
    expect(prefs.bindingFor(ShortcutAction.formatBullets)!.shift, isTrue);
    expect(
      prefs.bindingFor(ShortcutAction.formatChecklist)!.logicalKey,
      LogicalKeyboardKey.keyC,
    );
    expect(prefs.bindingFor(ShortcutAction.formatChecklist)!.shift, isTrue);
    expect(
      prefs.bindingFor(ShortcutAction.zoomIn)!.logicalKey,
      LogicalKeyboardKey.equal,
    );
    expect(
      prefs.bindingFor(ShortcutAction.zoomOut)!.logicalKey,
      LogicalKeyboardKey.minus,
    );
    expect(
      prefs.bindingFor(ShortcutAction.resetZoom)!.logicalKey,
      LogicalKeyboardKey.digit0,
    );

    final bold = prefs.bindingFor(ShortcutAction.formatBold)!;
    expect(bold.meta, AppPlatform.isMacOS);
    expect(bold.control, !AppPlatform.isMacOS);
    expect(bold.keycapLabel, contains(AppPlatform.isMacOS ? '⌘' : 'Ctrl'));
  });

  // Cmd+Tab is the macOS application switcher and never reaches an app, so
  // stepping through the tabs is the one pair of defaults that stays on
  // Control wherever it runs.
  test('Next tab and Previous tab are Ctrl+Tab on every platform', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      final prefs = ShortcutPrefs(_MemoryStore())..load();

      final next = prefs.bindingFor(ShortcutAction.nextTab)!;
      expect(next.logicalKey, LogicalKeyboardKey.tab);
      expect(next.control, isTrue);
      expect(next.meta, isFalse);
      expect(next.shift, isFalse);
      expect(
        next.keycapLabel,
        platform == TargetPlatform.macOS ? '⌃Tab' : 'Ctrl+Tab',
      );

      final previous = prefs.bindingFor(ShortcutAction.previousTab)!;
      expect(previous.logicalKey, LogicalKeyboardKey.tab);
      expect(previous.control, isTrue);
      expect(previous.shift, isTrue);
      expect(
        previous.keycapLabel,
        platform == TargetPlatform.macOS ? '⌃⇧Tab' : 'Ctrl+Shift+Tab',
      );
    }
  });

  test(
    'both panels toggle from keyboard shortcuts that survive layout changes',
    () {
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

      for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        final useMeta = platform == TargetPlatform.macOS;
        final prefs = ShortcutPrefs(_MemoryStore())..load();

        final left = prefs.bindingFor(ShortcutAction.toggleSidebar)!;
        expect(left.logicalKey, LogicalKeyboardKey.keyS);
        expect(left.meta, useMeta);
        expect(left.control, !useMeta);
        expect(left.shift, isFalse);

        final right = prefs.bindingFor(ShortcutAction.toggleResults)!;
        expect(right.logicalKey, LogicalKeyboardKey.keyR);
        expect(right.meta, useMeta);
        expect(right.control, !useMeta);
        expect(right.shift, isFalse);
      }
    },
  );

  test('the old sidebar default moves to Cmd or Ctrl S', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      final useMeta = platform == TargetPlatform.macOS;
      final store = _MemoryStore();
      store.data['shortcuts.v1'] = {
        'toggleSidebar': ShortcutBinding(
          logicalKey: LogicalKeyboardKey.backslash,
          physicalKey: PhysicalKeyboardKey.backslash,
          meta: useMeta,
          control: !useMeta,
        ).toJson(),
      };

      final prefs = ShortcutPrefs(store)..load();
      final migrated = prefs.bindingFor(ShortcutAction.toggleSidebar)!;
      expect(migrated.logicalKey, LogicalKeyboardKey.keyS);
      expect(migrated.meta, useMeta);
      expect(migrated.control, !useMeta);
    }
  });

  test('Keep on top gives its old chord to Reopen closed tab', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      final useMeta = platform == TargetPlatform.macOS;
      final store = _MemoryStore();
      // What it shipped as: Cmd+Shift+T and Ctrl+Shift+T.
      final shipped = ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyT,
        physicalKey: PhysicalKeyboardKey.keyT,
        meta: useMeta,
        control: !useMeta,
        shift: true,
      );
      store.data['shortcuts.v1'] = {'toggleAlwaysOnTop': shipped.toJson()};

      final prefs = ShortcutPrefs(store)..load();
      expect(
        prefs.bindingFor(ShortcutAction.toggleAlwaysOnTop),
        ShortcutPrefs.defaultFor(ShortcutAction.toggleAlwaysOnTop)!,
        reason: 'Keep on top on $platform',
      );
      expect(
        prefs.bindingFor(ShortcutAction.reopenTab),
        shipped,
        reason: 'Reopen closed tab on $platform',
      );
    }
  });

  // Search was on K beside Link, then moved to F with Shift when K became
  // Link's alone. Anyone still on a default it has had is moved to K, and
  // Shift+F stays its second key.
  test('Search goes back to K for anyone still on an old default', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      final useMeta = platform == TargetPlatform.macOS;
      for (final (logical, physical, shift) in [
        (LogicalKeyboardKey.keyF, PhysicalKeyboardKey.keyF, true),
        (LogicalKeyboardKey.keyF, PhysicalKeyboardKey.keyF, false),
      ]) {
        final shipped = ShortcutBinding(
          logicalKey: logical,
          physicalKey: physical,
          meta: useMeta,
          control: !useMeta,
          shift: shift,
        );
        final store = _MemoryStore();
        store.data['shortcuts.v1'] = {
          'findNotes': shipped.toJson(),
          'formatLink': ShortcutPrefs.defaultFor(
            ShortcutAction.formatLink,
          )!.toJson(),
        };

        ShortcutPrefs(store).load();

        // Checked after a second load, so the move is known to be on disk.
        final reloaded = ShortcutPrefs(store)..load();
        final reason = '${shipped.keycapLabel} on $platform';
        expect(
          reloaded.bindingFor(ShortcutAction.findNotes)!.keycapLabel,
          useMeta ? '⌘K' : 'Ctrl+K',
          reason: reason,
        );
        expect(
          reloaded.bindingFor(ShortcutAction.formatLink)!.keycapLabel,
          useMeta ? '⇧⌘K' : 'Ctrl+Shift+K',
          reason: reason,
        );
        expect(
          reloaded.bindingFor(ShortcutAction.findInNote)!.keycapLabel,
          useMeta ? '⌘F' : 'Ctrl+F',
          reason: reason,
        );
        expect(
          reloaded.findNotesAlias!.keycapLabel,
          useMeta ? '⇧⌘F' : 'Ctrl+Shift+F',
          reason: reason,
        );
      }
    }
  });

  // Link shared K with Search while words were selected, and a new note's
  // title is selected as the caret lands in it, so K there made a link. Link
  // moves to Shift+K for anyone still on K, and K is Search's alone.
  group('Link moves to Shift+K', () {
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    ShortcutBinding k({bool shift = false}) => ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyK,
      physicalKey: PhysicalKeyboardKey.keyK,
      meta: AppPlatform.isMacOS,
      control: !AppPlatform.isMacOS,
      shift: shift,
    );

    test('from the old K, on every desktop, and K is left to Search', () {
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        final store = _MemoryStore();
        store.data['shortcuts.v1'] = {
          'findNotes': k().toJson(),
          'formatLink': k().toJson(),
        };
        ShortcutPrefs(store).load();

        final reloaded = ShortcutPrefs(store)..load();
        expect(
          reloaded.bindingFor(ShortcutAction.formatLink),
          k(shift: true),
          reason: platform.name,
        );
        expect(
          reloaded.bindingFor(ShortcutAction.findNotes),
          k(),
          reason: platform.name,
        );
        expect(
          reloaded.conflictFor(ShortcutAction.formatLink, k()),
          ShortcutAction.findNotes,
          reason: platform.name,
        );
      }
    });

    test('a Link key of their own stays theirs', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      final own = ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyL,
        physicalKey: PhysicalKeyboardKey.keyL,
        control: true,
        alt: true,
      );
      final store = _MemoryStore();
      store.data['shortcuts.v1'] = {'formatLink': own.toJson()};
      expect(
        (ShortcutPrefs(store)..load()).bindingFor(ShortcutAction.formatLink),
        own,
      );
    });

    test('with Shift+K given to something else, Link waits with no key and '
        'K stays Search\'s', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      final store = _MemoryStore();
      store.data['shortcuts.v1'] = {
        'findNotes': k().toJson(),
        'formatLink': k().toJson(),
        'newDrawing': k(shift: true).toJson(),
      };
      ShortcutPrefs(store).load();

      final reloaded = ShortcutPrefs(store)..load();
      expect(reloaded.bindingFor(ShortcutAction.formatLink), isNull);
      expect(reloaded.bindingFor(ShortcutAction.newDrawing), k(shift: true));
      expect(reloaded.bindingFor(ShortcutAction.findNotes), k());
    });

    test('K can no longer be given to Link while Search has it', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final prefs = ShortcutPrefs(_MemoryStore())..load();
      expect(
        prefs.conflictFor(ShortcutAction.formatLink, k()),
        ShortcutAction.findNotes,
      );
    });
  });

  group('Search on K keeps what people chose', () {
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    ShortcutBinding chord(
      LogicalKeyboardKey key,
      PhysicalKeyboardKey physical, {
      bool shift = false,
    }) => ShortcutBinding(
      logicalKey: key,
      physicalKey: physical,
      meta: true,
      shift: shift,
    );

    test('a Search of their own stays, and has no second key', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final own = chord(LogicalKeyboardKey.keyP, PhysicalKeyboardKey.keyP);
      final store = _MemoryStore();
      store.data['shortcuts.v1'] = {'findNotes': own.toJson()};

      final prefs = ShortcutPrefs(store)..load();
      expect(prefs.bindingFor(ShortcutAction.findNotes), own);
      expect(prefs.findNotesAlias, isNull);
      expect(
        (ShortcutPrefs(store)..load()).bindingFor(ShortcutAction.findNotes),
        own,
      );
    });

    test('a Search cleared in Settings stays cleared', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final prefs = ShortcutPrefs(_MemoryStore())
        ..load()
        ..clear(ShortcutAction.findNotes);
      expect(prefs.findNotesAlias, isNull);
      expect(prefs.bindingFor(ShortcutAction.findNotes), isNull);
    });

    test('Search picked again on Shift+F stays there, as a choice', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final store = _MemoryStore();
      final prefs = ShortcutPrefs(store)..load();
      final shiftF = ShortcutPrefs.searchAlias;
      prefs.update(ShortcutAction.findNotes, shiftF);

      final reloaded = ShortcutPrefs(store)..load();
      expect(reloaded.bindingFor(ShortcutAction.findNotes), shiftF);
      expect(reloaded.findNotesAlias, isNull);
    });

    test('Link moved elsewhere leaves K to Search alone', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final own = chord(LogicalKeyboardKey.keyL, PhysicalKeyboardKey.keyL);
      final store = _MemoryStore();
      store.data['shortcuts.v1'] = {'formatLink': own.toJson()};

      final prefs = ShortcutPrefs(store)..load();
      expect(prefs.bindingFor(ShortcutAction.formatLink), own);
      expect(
        prefs.bindingFor(ShortcutAction.findNotes),
        ShortcutPrefs.defaultFor(ShortcutAction.findNotes),
      );
    });

    test(
      'another action already on K keeps it, and Search stays on Shift+F',
      () {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
        final k = ShortcutPrefs.defaultFor(ShortcutAction.findNotes)!;
        final store = _MemoryStore();
        store.data['shortcuts.v1'] = {
          'newDrawing': k.toJson(),
          'findNotes': ShortcutPrefs.searchAlias.toJson(),
        };

        final prefs = ShortcutPrefs(store)..load();
        expect(prefs.bindingFor(ShortcutAction.newDrawing), k);
        expect(
          prefs.bindingFor(ShortcutAction.findNotes),
          ShortcutPrefs.searchAlias,
        );
      },
    );

    test(
      'Shift+F given to another action is that action\'s, not Search\'s',
      () {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
        final store = _MemoryStore();
        final prefs = ShortcutPrefs(store)..load();
        expect(prefs.findNotesAlias, ShortcutPrefs.searchAlias);

        prefs.update(ShortcutAction.newDrawing, ShortcutPrefs.searchAlias);
        expect(prefs.findNotesAlias, isNull);
        expect(
          prefs.bindingFor(ShortcutAction.findNotes),
          ShortcutPrefs.defaultFor(ShortcutAction.findNotes),
        );
      },
    );
  });

  // An action added since the shortcuts were saved would otherwise take a
  // chord the person already gave to something of their own.
  test('a new action leaves a chord the person chose to them', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;

    final chosen = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyF,
      physicalKey: PhysicalKeyboardKey.keyF,
      meta: true,
    );
    final store = _MemoryStore();
    store.data['shortcuts.v1'] = {'newDrawing': chosen.toJson()};

    final prefs = ShortcutPrefs(store)..load();
    expect(prefs.bindingFor(ShortcutAction.newDrawing), chosen);
    expect(prefs.bindingFor(ShortcutAction.findInNote), isNull);
    expect(
      prefs.conflictFor(ShortcutAction.findInNote, chosen),
      ShortcutAction.newDrawing,
    );

    // Written down as cleared, so a restart keeps it that way, and a key
    // given to it later is kept.
    final reloaded = ShortcutPrefs(store)..load();
    expect(reloaded.bindingFor(ShortcutAction.findInNote), isNull);
    final other = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyF,
      physicalKey: PhysicalKeyboardKey.keyF,
      meta: true,
      alt: true,
    );
    reloaded.update(ShortcutAction.findInNote, other);
    expect(
      (ShortcutPrefs(store)..load()).bindingFor(ShortcutAction.findInNote),
      other,
    );
  });

  group('Cycle text style gives Cmd+T and Ctrl+T to New note in a new tab '
      '(KAP-433)', () {
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    const platforms = [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ];
    ShortcutBinding chord(
      LogicalKeyboardKey key,
      PhysicalKeyboardKey physical, {
      bool shift = false,
    }) {
      final useMeta = AppPlatform.isMacOS;
      return ShortcutBinding(
        logicalKey: key,
        physicalKey: physical,
        meta: useMeta,
        control: !useMeta,
        shift: shift,
      );
    }

    ShortcutBinding t() =>
        chord(LogicalKeyboardKey.keyT, PhysicalKeyboardKey.keyT);
    ShortcutBinding h() =>
        chord(LogicalKeyboardKey.keyH, PhysicalKeyboardKey.keyH, shift: true);

    test('a new install has T for the new tab and H with Shift for text '
        'style', () {
      for (final platform in platforms) {
        AppPlatform.debugTargetPlatformOverride = platform;
        final fresh = ShortcutPrefs(_MemoryStore())..load();
        expect(fresh.bindingFor(ShortcutAction.newNoteInNewTab), t());
        expect(fresh.bindingFor(ShortcutAction.cycleTextStyle), h());
        expect(fresh.conflictFor(ShortcutAction.newNoteInNewTab, t()), isNull);
        expect(ShortcutAction.newNoteInNewTab.label, 'New note in a new tab');
      }
    });

    test('text style still on the T it shipped with moves to H with Shift', () {
      for (final platform in platforms) {
        AppPlatform.debugTargetPlatformOverride = platform;
        final store = _MemoryStore();
        store.data['shortcuts.v1'] = {'cycleTextStyle': t().toJson()};
        final prefs = ShortcutPrefs(store)..load();
        expect(prefs.bindingFor(ShortcutAction.cycleTextStyle), h());
        expect(prefs.bindingFor(ShortcutAction.newNoteInNewTab), t());

        final reloaded = ShortcutPrefs(store)..load();
        expect(reloaded.bindingFor(ShortcutAction.cycleTextStyle), h());
        expect(reloaded.bindingFor(ShortcutAction.newNoteInNewTab), t());
      }
    });

    test('a key chosen for text style stays, and the new tab keeps T', () {
      for (final platform in platforms) {
        AppPlatform.debugTargetPlatformOverride = platform;
        final chosen = chord(LogicalKeyboardKey.keyY, PhysicalKeyboardKey.keyY);
        final store = _MemoryStore();
        store.data['shortcuts.v1'] = {'cycleTextStyle': chosen.toJson()};
        final prefs = ShortcutPrefs(store)..load();
        expect(prefs.bindingFor(ShortcutAction.cycleTextStyle), chosen);
        expect(prefs.bindingFor(ShortcutAction.newNoteInNewTab), t());
      }
    });

    test('T picked again for text style stays there, and the new tab waits '
        'with no key', () {
      for (final platform in platforms) {
        AppPlatform.debugTargetPlatformOverride = platform;
        final store = _MemoryStore();
        store.data['shortcuts.v1'] = {
          'cycleTextStyle': t().toJson(),
          'repicked': ['cycleTextStyle'],
        };
        final prefs = ShortcutPrefs(store)..load();
        expect(prefs.bindingFor(ShortcutAction.cycleTextStyle), t());
        expect(prefs.bindingFor(ShortcutAction.newNoteInNewTab), isNull);

        final reloaded = ShortcutPrefs(store)..load();
        expect(reloaded.bindingFor(ShortcutAction.cycleTextStyle), t());
        expect(reloaded.bindingFor(ShortcutAction.newNoteInNewTab), isNull);
      }
    });
  });

  test('a key chosen for Next note or Previous note carries over to Next tab '
      'or Previous tab, and one cleared stays cleared (KAP-433)', () {
    final store = _MemoryStore();
    const chosen = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyJ,
      physicalKey: PhysicalKeyboardKey.keyJ,
      control: true,
      alt: true,
    );
    store.data['shortcuts.v1'] = {
      'nextNote': chosen.toJson(),
      'previousNote': 'unbound',
    };

    final prefs = ShortcutPrefs(store)..load();
    expect(prefs.bindingFor(ShortcutAction.nextTab), chosen);
    expect(prefs.bindingFor(ShortcutAction.previousTab), isNull);
    expect(ShortcutAction.nextTab.label, 'Next tab');
    expect(ShortcutAction.previousTab.label, 'Previous tab');
  });

  test('a key chosen for Close pane carries over to Close tab', () {
    final store = _MemoryStore();
    const chosen = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyJ,
      physicalKey: PhysicalKeyboardKey.keyJ,
      meta: true,
      shift: true,
    );
    store.data['shortcuts.v1'] = {'closePane': chosen.toJson()};

    final prefs = ShortcutPrefs(store)..load();
    expect(prefs.bindingFor(ShortcutAction.closeTab), chosen);
  });

  test('a cleared shortcut does not come back at the next launch', () {
    final store = _MemoryStore();
    final prefs = ShortcutPrefs(store)..load();
    expect(prefs.bindingFor(ShortcutAction.toggleResults), isNotNull);

    prefs.clear(ShortcutAction.toggleResults);
    expect(prefs.bindingFor(ShortcutAction.toggleResults), isNull);
    // And it stops standing in the way of anything else claiming that chord.
    expect(
      prefs.conflictFor(
        ShortcutAction.formatBold,
        ShortcutPrefs.defaultFor(ShortcutAction.toggleResults)!,
      ),
      isNull,
    );

    // The whole reason "cleared" is written down rather than left as a gap:
    // a restart must not hand the default back.
    expect(
      (ShortcutPrefs(store)..load()).bindingFor(ShortcutAction.toggleResults),
      isNull,
    );
  });

  test('a shortcut the stored file predates still gets its default', () {
    // What an install written before a later version's shortcut existed looks
    // like: an entry for the actions of the day, and nothing for the rest.
    final store = _MemoryStore()
      ..put('shortcuts.v1', {
        ShortcutAction.newNote.name: ShortcutPrefs.defaultFor(
          ShortcutAction.newNote,
        )!.toJson(),
      });

    final prefs = ShortcutPrefs(store)..load();

    expect(
      prefs.bindingFor(ShortcutAction.toggleResults),
      ShortcutPrefs.defaultFor(ShortcutAction.toggleResults)!,
    );
  });

  test('restoring defaults hands a cleared shortcut back', () {
    final prefs = ShortcutPrefs(_MemoryStore())..load();
    prefs.clear(ShortcutAction.formatBold);
    expect(prefs.bindingFor(ShortcutAction.formatBold), isNull);

    prefs.resetAll();

    expect(
      prefs.bindingFor(ShortcutAction.formatBold),
      ShortcutPrefs.defaultFor(ShortcutAction.formatBold)!,
    );
  });

  test('Import notes ships with no key, and keeps one the person sets', () {
    final store = _MemoryStore();
    final prefs = ShortcutPrefs(store)..load();
    expect(ShortcutPrefs.defaultFor(ShortcutAction.importNotes), isNull);
    expect(prefs.bindingFor(ShortcutAction.importNotes), isNull);

    const chosen = ShortcutBinding(
      logicalKey: LogicalKeyboardKey.keyI,
      physicalKey: PhysicalKeyboardKey.keyI,
      control: true,
      alt: true,
    );
    prefs.update(ShortcutAction.importNotes, chosen);
    expect(
      (ShortcutPrefs(store)..load()).bindingFor(ShortcutAction.importNotes),
      chosen,
    );

    prefs.resetAll();
    expect(prefs.bindingFor(ShortcutAction.importNotes), isNull);
    expect(
      (ShortcutPrefs(store)..load()).bindingFor(ShortcutAction.importNotes),
      isNull,
    );
  });

  test('hidden results stay hidden after a restart', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    expect(prefs.resultsVisible, isTrue);

    prefs.toggleResults();
    expect(prefs.resultsVisible, isFalse);

    expect((LayoutPrefs(store)..load()).resultsVisible, isFalse);
  });

  test('results folded away as a column come back at the ends of lines', () {
    // The column is gone, and with it the handle that brought it back.
    final store = _MemoryStore()..data['resultsVisible.v1'] = false;

    expect((LayoutPrefs(store)..load()).resultsVisible, isTrue);
  });

  test('the pin is off for a new install and survives a restart', () {
    final store = _MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    expect(prefs.alwaysOnTop, isFalse);

    prefs.toggleAlwaysOnTop();
    expect(prefs.alwaysOnTop, isTrue);

    // A window pinned for a task is still pinned tomorrow; the toolbar
    // button and its shortcut are how it gets undone.
    expect((LayoutPrefs(store)..load()).alwaysOnTop, isTrue);

    prefs.toggleAlwaysOnTop();
    expect((LayoutPrefs(store)..load()).alwaysOnTop, isFalse);
  });

  test('no two default shortcuts claim the same chord', () {
    // conflictFor refuses a rebind onto a chord already in use, so a default
    // that collided would be unreachable from the settings pane and silently
    // shadowed at the keyboard.
    for (final useMeta in [true, false]) {
      AppPlatform.debugTargetPlatformOverride = useMeta
          ? TargetPlatform.macOS
          : TargetPlatform.windows;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

      final prefs = ShortcutPrefs(_MemoryStore())..load();
      final seen = <String, ShortcutAction>{};
      for (final action in ShortcutAction.values) {
        final label = prefs.bindingFor(action)?.keycapLabel;
        if (label == null) continue;
        expect(
          seen[label],
          isNull,
          reason: '$label is claimed by both ${seen[label]} and $action',
        );
        seen[label] = action;
      }
    }
  });

  test('a new install opens on a page, not on a list of nothing', () {
    final prefs = LayoutPrefs(_MemoryStore())..load();
    expect(prefs.sidebarVisible, isFalse);
    // And the clean face, not the expressive or fixed-width options.
    expect(prefs.writingFont, WritingFont.clean);
  });

  test('the theme, At night and Increase contrast reach the disk at once '
      'and come back on the next launch', () {
    final disk = _FlushOnlyStore();
    final prefs = LayoutPrefs(disk)..load();
    expect(prefs.theme, AppTheme.riverbank);
    expect(prefs.nightTheme, const NightTheme());
    expect(
      prefs.increaseContrast,
      isNull,
      reason: 'it follows the system until somebody sets it',
    );

    const night = NightTheme(
      enabled: true,
      theme: AppTheme.dusk,
      from: 21 * 60,
      to: 7 * 60,
    );
    prefs.theme = AppTheme.fjord;
    prefs.nightTheme = night;
    prefs.setIncreaseContrast(true, asks: false);

    final relaunched = _MemoryStore()..data.addAll(disk.persisted);
    final restored = LayoutPrefs(relaunched)..load();
    expect(restored.theme, AppTheme.fjord);
    expect(restored.nightTheme, night);
    expect(restored.increaseContrast, isTrue);

    // Set to what the system asks for, it goes back to following it.
    restored.setIncreaseContrast(true, asks: true);
    expect(restored.increaseContrast, isNull);
    expect((LayoutPrefs(relaunched)..load()).increaseContrast, isNull);
  });

  test('a theme this version does not know reads as Riverbank', () {
    final store = _MemoryStore()..data['theme.v1'] = 'contrast';
    expect((LayoutPrefs(store)..load()).theme, AppTheme.riverbank);
  });
}
