import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/escape_key.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/update_checker.dart';
import 'package:kapy_notes/data/voice_prefs.dart';
import 'package:kapy_notes/ui/back_forward.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/settings_search.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'fake_kapy_ai.dart';
import 'support/back_forward.dart';
import 'support/store_updates.dart';

/// Finding a setting by typing its name — or any of the other words people
/// use for it — and landing on its row.

class SearchTestStore extends LocalStore {
  SearchTestStore() : super(fileName: 'settings-search-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

late SearchTestStore store;
late NotesStore notes;
late LayoutPrefs prefs;
late ShortcutPrefs shortcuts;

/// Settings as a desktop or a phone opens it, from a button, with every
/// category this build can have: voice notes and updates included.
Future<void> _open(
  WidgetTester tester, {
  required TargetPlatform platform,
  Size size = const Size(1000, 800),
  SettingsSection? section,
  String? reveal,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  store.put('updates.v1', {
    'available': null,
    'checkedAt': DateTime.now().toIso8601String(),
  });
  final updates = UpdateChecker(
    store,
    client: MockClient((_) async => throw StateError('no network here')),
    packageInfo: PackageInfo(
      appName: 'Kapy Notes',
      packageName: 'com.kapybara.kapynotes',
      version: '1.0.0',
      buildNumber: '1',
    ),
  );

  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showSettings(
              context,
              layoutPrefs: prefs,
              shortcuts: shortcuts,
              rates: RatesRepository(store),
              notes: notes,
              voicePrefs: VoicePrefs(store)..load(),
              updates: platform == TargetPlatform.macOS ? updates : null,
              section: section,
              reveal: reveal,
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

Finder get _field => find.byKey(const ValueKey('settings-search'));

/// The index a phone's Search on Home borrows from settings.
Future<SettingsIndex> _phoneIndex(
  WidgetTester tester, {
  KapyAi? kapyAi,
  TargetPlatform platform = TargetPlatform.iOS,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  late SettingsIndex index;
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.dark(),
      home: SettingsDialog(
        layoutPrefs: prefs,
        shortcuts: shortcuts,
        rates: RatesRepository(store),
        notes: notes,
        storeUpdates: fakeStoreUpdates(store),
        voicePrefs: VoicePrefs(store)..load(),
        kapyAi: kapyAi,
        onIndex: (lent) => index = lent,
      ),
    ),
  );
  return index;
}

/// What [query] finds in [index], as the rows it leads to.
List<String?> _found(SettingsIndex index, String query) => [
  for (final entry in searchSettings(index(), query)) entry.target,
];

Future<void> _type(WidgetTester tester, String query) async {
  await tester.enterText(_field, query);
  await tester.pumpAndSettle();
}

Finder _result(String target) =>
    find.byKey(ValueKey('settings-search-result-$target'));

/// Every result row on screen, as the key of the setting it leads to.
List<String> _resultTargets(WidgetTester tester) => [
  for (final element
      in find
          .byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'settings-search-result-',
                ),
          )
          .evaluate())
    (element.widget.key! as ValueKey<String>).value.substring(
      'settings-search-result-'.length,
    ),
];

/// Whether [finder]'s widget sits inside the visible part of the pane — on
/// screen, not merely built somewhere below the fold.
bool _onScreen(WidgetTester tester, Finder finder) {
  final rect = tester.getRect(finder);
  final dialog = tester.getRect(
    find.byKey(const ValueKey('settings-dialog-content')),
  );
  return rect.top >= dialog.top && rect.bottom <= dialog.bottom;
}

SettingsSearchEntry<String> _entry(
  String title, {
  String section = 'General',
  String? group,
  List<String> keywords = const [],
  String? description,
}) => SettingsSearchEntry(
  section: section,
  sectionLabel: section,
  title: title,
  icon: KapyIcons.settingsOutlined,
  target: title.toLowerCase(),
  group: group,
  keywords: keywords,
  description: description,
);

void main() {
  setUp(() async {
    store = SearchTestStore();
    notes = NotesStore(store);
    await notes.load();
    prefs = LayoutPrefs(store)..load();
    shortcuts = ShortcutPrefs(store)..load();
  });

  testWidgets('beside a pointer the dialog floats at 12 on the one shadow '
      '(KAP-1008)', (tester) async {
    await _open(tester, platform: TargetPlatform.macOS);
    final content = tester.widget<Container>(
      find.byKey(const ValueKey('settings-dialog-content')),
    );
    final decoration = content.decoration! as BoxDecoration;
    final palette = tester
        .element(find.byKey(const ValueKey('settings-dialog-content')))
        .palette;
    expect(decoration.borderRadius, BorderRadius.circular(AppRadii.surface));
    expect(AppRadii.surface, 12);
    expect(decoration.boxShadow, palette.desk.floating);
  });

  for (final by in StepBy.values) {
    testWidgets('${by.name}: a swipe or the mouse buttons walk the pages '
        'seen, and Back leaves a search', (tester) async {
      await _open(tester, platform: defaultTargetPlatform);
      final content = find.byKey(const ValueKey('settings-dialog-content'));
      Finder shown(SettingsSection section) => find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.key == const ValueKey('settings-pane-title') &&
            widget.data == section.label,
      );
      expect(shown(SettingsSection.general), findsOneWidget);

      await stepOver(tester, content, BackForwardStep.back, by);
      expect(shown(SettingsSection.general), findsOneWidget);
      for (final section in [
        SettingsSection.appearance,
        SettingsSection.notes,
      ]) {
        await tester.tap(
          find.byKey(ValueKey('settings-section-${section.name}')),
        );
        await tester.pumpAndSettle();
      }
      await stepOver(tester, content, BackForwardStep.back, by);
      expect(shown(SettingsSection.appearance), findsOneWidget);
      await stepOver(tester, content, BackForwardStep.forward, by);
      expect(shown(SettingsSection.notes), findsOneWidget);
      await stepOver(tester, content, BackForwardStep.back, by);
      expect(shown(SettingsSection.appearance), findsOneWidget);

      await _type(tester, 'theme');
      expect(
        find.byKey(const ValueKey('settings-search-results')),
        findsOneWidget,
      );
      await stepOver(tester, content, BackForwardStep.back, by);
      expect(
        find.byKey(const ValueKey('settings-search-results')),
        findsNothing,
      );
      expect(shown(SettingsSection.appearance), findsOneWidget);
    }, variant: TargetPlatformVariant.desktop());
  }

  group('a window too narrow for the sidebar beside the pane', () {
    const narrow = Size(400, 560);
    Finder title(String text) => find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          widget.key == const ValueKey('settings-pane-title') &&
          widget.data == text,
    );
    Finder row(SettingsSection section) =>
        find.byKey(ValueKey('settings-section-${section.name}'));
    Future<void> back(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('settings-back')));
      await tester.pumpAndSettle();
    }

    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.linux,
      TargetPlatform.windows,
    ]) {
      testWidgets('on ${platform.name}, opens on the sections, and every one '
          'is a tap away and ‹ comes back from it', (tester) async {
        await _open(tester, platform: platform, size: narrow);
        expect(title('Settings'), findsOneWidget);
        expect(find.byKey(const ValueKey('settings-back')), findsNothing);
        expect(find.byKey(const ValueKey('settings-forward')), findsNothing);
        final sections = [
          for (final section in SettingsSection.values)
            if (row(section).evaluate().isNotEmpty) section,
        ];
        expect(
          sections,
          containsAll([
            SettingsSection.general,
            SettingsSection.appearance,
            SettingsSection.notes,
            SettingsSection.shortcuts,
            SettingsSection.privacy,
          ]),
        );

        for (final section in sections) {
          await tester.ensureVisible(row(section));
          await tester.pumpAndSettle();
          await tester.tap(row(section));
          await tester.pumpAndSettle();
          expect(title(section.label), findsOneWidget, reason: section.name);
          expect(row(section), findsNothing, reason: section.name);
          await back(tester);
          expect(title('Settings'), findsOneWidget, reason: section.name);
        }
      });
    }

    testWidgets('a page one level in steps back to its section, then to the '
        'sections', (tester) async {
      await _open(tester, platform: TargetPlatform.macOS, size: narrow);
      await tester.ensureVisible(row(SettingsSection.about));
      await tester.pumpAndSettle();
      await tester.tap(row(SettingsSection.about));
      await tester.pumpAndSettle();
      final earlier = find.byKey(const ValueKey('earlier-versions'));
      await tester.ensureVisible(earlier);
      await tester.pumpAndSettle();
      await tester.tap(earlier);
      await tester.pumpAndSettle();
      expect(title('Earlier versions'), findsOneWidget);

      await back(tester);
      expect(title(SettingsSection.about.label), findsOneWidget);
      await back(tester);
      expect(title('Settings'), findsOneWidget);
    });

    testWidgets('opened on a section, ‹ leads to the others', (tester) async {
      await _open(
        tester,
        platform: TargetPlatform.macOS,
        size: narrow,
        section: SettingsSection.privacy,
      );
      expect(title(SettingsSection.privacy.label), findsOneWidget);
      await back(tester);
      expect(title('Settings'), findsOneWidget);
      expect(row(SettingsSection.general), findsOneWidget);
    });

    testWidgets('a search shows its results, and Return goes to the match', (
      tester,
    ) async {
      await _open(tester, platform: TargetPlatform.macOS, size: narrow);
      await _type(tester, 'dark');
      expect(title('Search'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings-search-results')),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(_field).focusNode!.hasFocus, isTrue);

      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(title(SettingsSection.appearance.label), findsOneWidget);
      expect(
        _onScreen(tester, find.byKey(const ValueKey('mode-setting'))),
        isTrue,
      );

      await back(tester);
      expect(title('Settings'), findsOneWidget);
    });

    for (final by in StepBy.values) {
      testWidgets('${by.name}: Back leaves a search, then goes up to the '
          'sections', (tester) async {
        await _open(tester, platform: defaultTargetPlatform, size: narrow);
        final content = find.byKey(const ValueKey('settings-dialog-content'));
        await tester.tap(row(SettingsSection.appearance));
        await tester.pumpAndSettle();
        await stepOver(tester, content, BackForwardStep.forward, by);
        expect(title(SettingsSection.appearance.label), findsOneWidget);
        await stepOver(tester, content, BackForwardStep.back, by);
        expect(title('Settings'), findsOneWidget);

        await _type(tester, 'theme');
        await stepOver(tester, content, BackForwardStep.back, by);
        expect(
          find.byKey(const ValueKey('settings-search-results')),
          findsNothing,
        );
        expect(title('Settings'), findsOneWidget);
      }, variant: TargetPlatformVariant.desktop());
    }
  });

  group('the match', () {
    final entries = [
      _entry('Theme', section: 'Appearance', keywords: ['dark mode']),
      _entry(
        'Check spelling',
        group: 'Writing',
        description: 'Underline possible misspellings',
      ),
      _entry('Time zone', group: 'Writing', keywords: ['clock']),
      _entry('Panel widths', group: 'Window', keywords: ['reset', 'resize']),
      _entry('Paper', section: 'Appearance', keywords: ['ruled']),
    ];
    List<String> titles(String query) => [
      for (final entry in searchSettings(entries, query)) entry.title,
    ];

    test('finds a setting by the word people use for it', () {
      expect(titles('dark'), ['Theme']);
      expect(titles('Dark Mode'), ['Theme']);
      expect(titles('ruled'), ['Paper']);
    });

    test('ranks a title above a heading, and a heading above small print', () {
      expect(titles('writing').first, 'Check spelling');
      expect(titles('spel'), ['Check spelling']);
      expect(titles('time'), ['Time zone']);
    });

    test('needs every word typed, so a second word narrows', () {
      expect(titles('reset'), ['Panel widths']);
      expect(titles('reset spelling'), isEmpty);
      expect(titles('appearance'), ['Theme', 'Paper']);
      expect(titles('appearance ruled'), ['Paper']);
    });

    test('only trusts the middle of a word from three letters on', () {
      // "ark" is inside "dark"; "ar" is inside too much to mean anything.
      expect(titles('ark'), ['Theme']);
      expect(titles('ar'), isEmpty);
      expect(titles('misspell'), ['Check spelling']);
    });

    test('ignores case, punctuation and an empty query', () {
      expect(titles('  '), isEmpty);
      expect(titles('TIME-ZONE'), ['Time zone']);
    });

    test('"folder", the old word for a notebook, finds what says notebook', () {
      final named = [
        _entry('Show notebooks', group: 'Sidebar'),
        _entry('Read anytime', description: 'The notebooks it may read'),
        _entry('Show Hidden', keywords: ['folder']),
        _entry('Note width'),
      ];
      List<String> found(String query) => [
        for (final entry in searchSettings(named, query)) entry.title,
      ];
      for (final query in ['folder', 'Folder', 'fold']) {
        expect(
          found(query),
          unorderedEquals(['Show notebooks', 'Read anytime', 'Show Hidden']),
          reason: query,
        );
      }
      expect(
        found('folders'),
        unorderedEquals(['Show notebooks', 'Read anytime']),
      );
      expect(found('notebook'), ['Show notebooks', 'Read anytime']);
      expect(found('sidebar folder'), ['Show notebooks']);
      expect(found('fo'), ['Show Hidden']);
    });

    test('says where a result lives, and what a category holds', () {
      expect(
        entries[1].place,
        'General › Writing · underline possible misspellings',
      );
      expect(
        _entry('Theme', section: 'Appearance', group: 'Theme').place,
        'Appearance',
      );
      const category = SettingsSearchEntry(
        section: 'Appearance',
        sectionLabel: 'Appearance',
        title: 'Appearance',
        icon: KapyIcons.settingsOutlined,
        description: 'Theme, writing font, paper',
      );
      expect(category.place, 'Theme, writing font, paper');
    });
  });

  group('on a desktop', () {
    testWidgets('uses a compact search glyph', (tester) async {
      await _open(tester, platform: TargetPlatform.macOS);

      final icon = find.descendant(
        of: _field,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is KapyIcon && widget.icon == KapyIcons.searchRounded,
        ),
      );
      expect(tester.getSize(icon), const Size.square(13));
      expect(tester.getSize(_field).height, 28);
    });

    testWidgets('is waiting in the field when settings opens, and Return '
        'goes to the best match', (tester) async {
      await _open(tester, platform: TargetPlatform.macOS);
      final field = tester.widget<TextField>(_field);
      expect(field.focusNode!.hasFocus, isTrue);

      await _type(tester, 'dark');
      expect(_resultTargets(tester).first, 'mode-setting');
      // Under the section it lives in.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('settings-search-results')),
          matching: find.text('Appearance'),
        ),
        findsWidgets,
      );

      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      // The pane it belongs to, scrolled to it, and the search let go.
      expect(find.byKey(const ValueKey('mode-setting')), findsOneWidget);
      expect(
        _onScreen(tester, find.byKey(const ValueKey('mode-setting'))),
        isTrue,
      );
      expect(find.text('Increase contrast'), findsOneWidget);
      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
    });

    testWidgets('a shortcut with no keys says Not set in the results', (
      tester,
    ) async {
      await _open(tester, platform: TargetPlatform.macOS);
      await _type(tester, 'import notes');
      expect(
        find.descendant(
          of: _result('shortcut-row-importNotes'),
          matching: find.text('Not set'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('lights the row it lands on for a moment', (tester) async {
      await _open(tester, platform: TargetPlatform.macOS);
      await _type(tester, 'release notes');
      await tester.tap(_result('changelog'));
      await tester.pump();

      // The scroll to it first, then the light.
      final light = tester.renderObject(find.byType(SettingsFlashLayer));
      var lit = false;
      for (var frame = 0; frame < 20 && !lit; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
        lit = ((paints..rrect()) as Matcher).matches(light, {});
      }
      expect(lit, isTrue, reason: 'the row it led to was never lit');
      await tester.pumpAndSettle();
      expect(light, isNot(paints..rrect()));
      expect(
        _onScreen(tester, find.byKey(const ValueKey('changelog'))),
        isTrue,
        reason: 'the last row of a long pane, scrolled into view',
      );
    });

    testWidgets('Escape empties the field before it closes anything', (
      tester,
    ) async {
      await _open(tester, platform: TargetPlatform.macOS);
      await _type(tester, 'font');
      expect(
        find.byKey(const ValueKey('settings-search-results')),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
      expect(
        find.byKey(const ValueKey('settings-dialog-content')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings-search-results')),
        findsNothing,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-dialog-content')),
        findsNothing,
      );
    });

    testWidgets('with a tooltip showing, one Escape closes Settings', (
      tester,
    ) async {
      EscapeKey.install();
      await _open(tester, platform: TargetPlatform.macOS);
      final tipped = find
          .descendant(
            of: find.byKey(const ValueKey('settings-dialog-content')),
            matching: find.byType(Tooltip),
          )
          .hitTestable()
          .first;
      final message = tester.widget<Tooltip>(tipped).message!;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(tipped));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(Overlay), matching: find.text(message)),
        findsWidgets,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-dialog-content')),
        findsNothing,
      );
    });

    testWidgets('says so when nothing matches', (tester) async {
      await _open(tester, platform: TargetPlatform.macOS);
      await _type(tester, 'xylophone');
      expect(
        find.byKey(const ValueKey('settings-search-empty')),
        findsOneWidget,
      );
      expect(find.textContaining('No results for'), findsOneWidget);
    });

    testWidgets('a category from the rail takes over from the results', (
      tester,
    ) async {
      await _open(tester, platform: TargetPlatform.macOS);
      await _type(tester, 'export');
      await tester.tap(
        find.byKey(const ValueKey('settings-section-shortcuts')),
      );
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
      expect(find.text('From anywhere'), findsOneWidget);
    });

    testWidgets('⌘F goes back to the field from anywhere in settings', (
      tester,
    ) async {
      await _open(tester, platform: TargetPlatform.macOS);
      final focus = tester.widget<TextField>(_field).focusNode!;
      focus.unfocus();
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
    });

    testWidgets('leaves the keyboard alone when sent to one pane', (
      tester,
    ) async {
      await _open(
        tester,
        platform: TargetPlatform.macOS,
        section: SettingsSection.voice,
      );
      expect(tester.widget<TextField>(_field).focusNode!.hasFocus, isFalse);
    });

    testWidgets('every setting a search offers is really there', (
      tester,
    ) async {
      await _open(tester, platform: TargetPlatform.macOS);
      // Each category's name finds everything filed under it; each result
      // is then looked up again by the title it shows, the way a person
      // would, and followed.
      final titles = <String, String>{};
      for (final section in [
        'General',
        'Appearance',
        'Notes',
        'Voice',
        'Shortcuts',
        'Privacy',
        'About',
      ]) {
        await _type(tester, section);
        for (final target in _resultTargets(tester)) {
          if (target.startsWith('section-')) continue;
          titles[target] = tester
              .widget<Text>(
                find
                    .descendant(
                      of: _result(target),
                      matching: find.byType(Text),
                    )
                    .first,
              )
              .data!;
        }
      }
      expect(titles.length, greaterThan(40));

      for (final MapEntry(key: target, value: title) in titles.entries) {
        await _type(tester, title);
        expect(
          _result(target),
          findsOneWidget,
          reason: 'searching "$title" does not find it again',
        );
        await tester.tap(_result(target));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey(target)),
          findsOneWidget,
          reason: '"$target" is offered by search but not drawn',
        );
        expect(
          _onScreen(tester, find.byKey(ValueKey(target))),
          isTrue,
          reason: '"$target" was not scrolled into view',
        );
        // General's rarely changed settings open over Settings, in a sheet
        // that is closed before the next search.
        final done = find.byKey(const ValueKey('settings-advanced-done'));
        if (done.evaluate().isNotEmpty) {
          await tester.tap(done);
          await tester.pumpAndSettle();
        }
      }
    });
  });

  group('on a phone', () {
    testWidgets('has a touch-sized field on the list, and a setting found on '
        'Home opens the sheet on its row', (tester) async {
      await _open(
        tester,
        platform: TargetPlatform.iOS,
        size: const Size(390, 844),
      );
      expect(tester.getSize(_field).height, 38);
      expect(tester.widget<TextField>(_field).focusNode!.hasFocus, isFalse);
      await _type(tester, 'spelling');
      expect(_result('spell-check-toggle'), findsOneWidget);
      await _type(tester, '');
      await tester.tap(find.byKey(const ValueKey('settings-sheet-done')));
      await tester.pumpAndSettle();

      await _open(
        tester,
        platform: TargetPlatform.iOS,
        size: const Size(390, 844),
        section: SettingsSection.notes,
        reveal: 'spell-check-toggle',
      );
      expect(find.byKey(const ValueKey('spell-check-toggle')), findsOneWidget);
      expect(find.text('Notes'), findsOneWidget);
    });

    // The path voice messages send people to: Settings › Voice notes, at
    // Summaries made.
    testWidgets('Summaries made is a setting in Voice notes', (tester) async {
      final index = await _phoneIndex(tester);
      expect(_found(index, 'Summaries made'), contains('summarise-with'));
      expect(SettingsSection.voice.label, 'Voice notes');
    });

    // KAP-889: currency finds the Currency row, not Number format.
    testWidgets('currency lands on Currency in General', (tester) async {
      final index = await _phoneIndex(tester);
      for (final query in ['currency', 'Currency', 'rupees']) {
        expect(_found(index, query).first, 'currency-setting', reason: query);
      }
      expect(
        _found(index, 'currency'),
        isNot(contains('number-format-setting')),
      );
    });

    testWidgets('Search on Home finds the release notes', (tester) async {
      final index = await _phoneIndex(tester);
      expect(_found(index, "what's new"), contains('changelog'));
    });

    testWidgets('Search on Home finds connected apps on the Kapy AI row, as '
        'a phone has no page for them', (tester) async {
      final available = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = available);
      final index = await _phoneIndex(tester, kapyAi: FakeKapyAi());
      expect(
        _found(index, 'connected apps'),
        contains('kapy-ai-connected-apps'),
      );
    });

    testWidgets('on Windows, calling off hides the voice picker', (
      tester,
    ) async {
      final available = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = available);
      final index = await _phoneIndex(
        tester,
        kapyAi: FakeKapyAi(),
        platform: TargetPlatform.windows,
      );
      final offered = index().map((entry) => entry.target);
      expect(offered, isNot(contains('kapy-ai-voice')));
      expect(offered, isNot(contains('kapy-ai-sensitivity')));
      expect(_found(index, 'Zoe'), isEmpty);
      expect(_found(index, 'Mic sensitivity'), isEmpty);
    });

    testWidgets('on a Mac, the voice picker is there once calling is offered', (
      tester,
    ) async {
      final available = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = available);
      final index = await _phoneIndex(
        tester,
        kapyAi: FakeKapyAi(),
        platform: TargetPlatform.macOS,
      );
      expect(_found(index, 'Zoe'), contains('kapy-ai-voice'));
      expect(_found(index, 'Mic sensitivity'), contains('kapy-ai-sensitivity'));
    });

    testWidgets('offers nothing a phone does not have', (tester) async {
      final index = await _phoneIndex(tester);
      expect(
        _found(
          index,
          'shortcut',
        ).where((target) => target?.startsWith('shortcut-row-') ?? false),
        isEmpty,
      );
      expect(_found(index, 'menu bar'), isNot(contains('keep-running-toggle')));
    });
  });
}
