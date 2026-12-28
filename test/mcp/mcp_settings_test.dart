import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/voice_prefs.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/mcp/mcp_settings.dart';
import 'package:kapy_notes/mcp/mcp_tools.dart';

import 'mcp_test_helpers.dart';

void main() {
  late McpTestStore store;
  late LayoutPrefs prefs;
  late VoicePrefs voice;
  late ShortcutPrefs shortcuts;
  late McpSettings settings;

  setUp(() {
    store = McpTestStore();
    prefs = LayoutPrefs(store);
    voice = VoicePrefs(store)..load();
    shortcuts = ShortcutPrefs(store)..load();
    settings = McpSettings(
      prefs: prefs,
      voice: () => voice,
      shortcuts: shortcuts,
    );
  });

  test('a setting changes by its id or its name, and Undo puts it back', () {
    expect(prefs.appearance, isNot(AppearanceMode.dark));
    final was = settings.find('light_or_dark')!.read();
    final changed = settings.change('Light or dark', 'dark');
    expect(prefs.appearance, AppearanceMode.dark);
    expect(changed.now, 'Dark');
    expect(changed.was, was);
    changed.undo!.run();
    expect(settings.find('light_or_dark')!.read(), was);

    final off = settings.change('format_as_you_type', 'Off');
    expect(prefs.markdownEnabled, isFalse);
    expect(settings.change('format_as_you_type', 'off').undo, isNull);
    off.undo!.run();
    expect(prefs.markdownEnabled, isTrue);

    settings.change('make_summary', 'Off');
    expect(voice.summarize, isFalse);
  });

  test('Undo waits while something else has changed the setting since', () {
    final changed = settings.change('theme', 'Dusk');
    prefs.theme = AppTheme.fjord;
    expect(changed.undo!.possible(), isFalse);
  });

  test('a value it can’t take, an unknown setting, and one that changes only '
      'in Settings are refused in plain words', () {
    expect(
      () => settings.change('theme', 'Neon'),
      throwsA(
        isA<McpRefusal>().having(
          (refusal) => refusal.message,
          'message',
          'Theme can be Riverbank, Graphite, Midnight, Dusk, Lamplight or '
              'Fjord.',
        ),
      ),
    );
    expect(
      () => settings.change('rocket_mode', 'On'),
      throwsA(isA<McpRefusal>()),
    );
    expect(
      () => settings.change('remove_noise', 'On'),
      throwsA(
        isA<McpRefusal>().having(
          (refusal) => refusal.message,
          'message',
          'Remove background noise changes only in Settings, Voice notes.',
        ),
      ),
    );
    expect(voice.removeNoise, isFalse);
  });

  test('Ask before deleting changes only in Settings', () {
    for (final (chosen, asked) in [(true, 'Off'), (false, 'On')]) {
      prefs.askBeforeDeleting = chosen;
      expect(
        () => settings.change('ask_before_deleting', asked),
        throwsA(isA<McpRefusal>()),
      );
      expect(prefs.askBeforeDeleting, chosen);
    }
    expect(settings.find('ask_before_deleting')!.toJson()['can_change'], false);
  });

  test('nothing secret is listed', () {
    final words = [
      for (final setting in settings.all) ...[
        setting.id,
        setting.title,
        setting.read(),
      ],
    ].join(' ').toLowerCase();
    for (final secret in [
      'password',
      'pin',
      'passphrase',
      'recovery',
      'key ',
    ]) {
      expect(words, isNot(contains(secret)), reason: secret);
    }
  });

  test('a shortcut takes keys, refuses one another shortcut holds, and Undo '
      'puts the old keys back', () {
    if (!AppPlatform.hasPointer) return;
    final before = shortcuts.bindingFor(ShortcutAction.newNote);
    final changed = settings.change('New note shortcut', 'Ctrl+Alt+J');
    final now = shortcuts.bindingFor(ShortcutAction.newNote)!;
    expect(now.logicalKey, LogicalKeyboardKey.keyJ);
    expect(now.physicalKey, PhysicalKeyboardKey.keyJ);
    expect(now.control && now.alt && !now.meta && !now.shift, isTrue);
    expect(
      () => settings.change('Search shortcut', 'Ctrl+Alt+J'),
      throwsA(isA<McpRefusal>()),
    );
    final archive = shortcuts.bindingFor(ShortcutAction.deleteNote);
    for (final keys in ['Ctrl+C', 'Ctrl+V', 'Ctrl+Z', 'Cmd+A']) {
      expect(
        () => settings.change('Archive current note shortcut', keys),
        throwsA(
          isA<McpRefusal>().having(
            (refusal) => refusal.message,
            'message',
            endsWith('is kept for editing text, like copying and pasting.'),
          ),
        ),
        reason: keys,
      );
    }
    expect(shortcuts.bindingFor(ShortcutAction.deleteNote), archive);
    changed.undo!.run();
    expect(shortcuts.bindingFor(ShortcutAction.newNote), before);

    settings.change('New note shortcut', 'None');
    expect(shortcuts.bindingFor(ShortcutAction.newNote), isNull);
  });

  test('keys are read as people write them', () {
    final glyphs = parseShortcut('⌘⇧K')!;
    expect(glyphs.meta && glyphs.shift, isTrue);
    expect(glyphs.logicalKey, LogicalKeyboardKey.keyK);
    expect(
      parseShortcut('cmd shift 7')!.physicalKey,
      PhysicalKeyboardKey.digit7,
    );
    expect(parseShortcut('Ctrl 0')!.physicalKey, PhysicalKeyboardKey.digit0);
    expect(parseShortcut('K'), isNull, reason: 'typing would set it off');
    expect(parseShortcut('Shift+K'), isNull);
    expect(parseShortcut('Ctrl+F5'), isNull);
    expect(parseShortcut('Ctrl+K+J'), isNull);
  });

  group('connected apps', () {
    late McpFixture f;
    late McpTools tools;

    setUp(() {
      f = McpFixture();
      tools = McpTools(f.library);
    });

    test('read settings at any level, and change them only at Read and '
        'change, with Undo', () async {
      final read = await tools.call('read_settings', {}, level: McpLevel.read);
      final listed = read.output!['settings']! as List;
      expect(
        listed,
        contains(
          allOf(
            containsPair('id', 'theme'),
            containsPair('title', 'Theme'),
            containsPair('can_change', true),
          ),
        ),
      );
      final refused = await tools.call('set_setting', {
        'setting': 'theme',
        'value': 'Dusk',
      }, level: McpLevel.read);
      expect(refused.error, contains('can only read'));
      expect(f.prefs.theme, isNot(AppTheme.dusk));

      final set = await tools.call('set_setting', {
        'setting': 'theme',
        'value': 'Dusk',
      }, level: McpLevel.change);
      expect(set.activity, 'Set “Theme” to Dusk');
      expect(f.prefs.theme, AppTheme.dusk);
      set.undo!.run();
      expect(f.prefs.theme, isNot(AppTheme.dusk));
    });

    test('a library without settings says so', () async {
      final bare = McpTools(McpLibrary(notes: f.notes, engine: () => f.engine));
      final read = await bare.call('read_settings', {}, level: McpLevel.read);
      expect(read.error, 'Settings can’t be changed from here.');
    });
  });
}
