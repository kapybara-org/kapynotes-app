import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/sync/link_settings.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'link-settings-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

const _shortcuts = {
  'newNote': {
    'logicalKey': 110,
    'physicalKey': 458769,
    'meta': true,
    'control': false,
    'alt': false,
    'shift': false,
  },
  'closeTab': 'unbound',
  'repicked': ['nextTab'],
};

void main() {
  test('the allow-list is Look, Writing, Numbers and Lists, plus Keyboard '
      'only between computers', () {
    const everywhere = {
      'theme.v1',
      'appearance.v1',
      'nightTheme.v1',
      'increaseContrast.v1',
      'paper.v1',
      'writingFont.v1',
      'editorTextScale.v1',
      'markdownInNotes.v1',
      'spellCheck.v1',
      'autoTitles.v1',
      'caret.v1',
      'numberSystem.v1',
      'resultsVisible.v2',
      'notesGrouping.v1',
      'dailySeparators.v1',
      'askBeforeDeleting.v1',
    };
    expect(linkSettingKeys(keyboard: false), everywhere);
    expect(linkSettingKeys(keyboard: true), {...everywhere, 'shortcuts.v1'});
    for (final (from, to, keyboard) in [
      ('macos', 'windows', true),
      ('linux', 'macos', true),
      ('macos', 'ios', false),
      ('android', 'windows', false),
      ('ios', 'android', false),
    ]) {
      expect(copiesKeyboard(from, to), keyboard, reason: '$from → $to');
    }
  });

  test('reads only allowed keys, never secrets or per-device ones', () {
    final store = _Store()
      ..put('theme.v1', 'dusk')
      ..put('spellCheck.v1', false)
      ..put('editorTextScale.v1', 1.2)
      ..put('shortcuts.v1', _shortcuts)
      ..put('sync.v1', {'token': 'secret'})
      ..put('billing.v1', {'plan': 'pro'})
      ..put('mcp.clients.v1', ['codex'])
      ..put('voice.language.v1', 'en')
      ..put('pageWidth.v1', 'full')
      ..put('cameraDevice.v1', 'cam');
    final phone = readLinkSettings(store, keyboard: false)!;
    expect(phone.keys.toSet(), {
      'theme.v1',
      'spellCheck.v1',
      'editorTextScale.v1',
    });
    final computer = readLinkSettings(store, keyboard: true)!;
    expect(computer['shortcuts.v1'], _shortcuts);
    expect(readLinkSettings(_Store(), keyboard: true), isNull);
  });

  test('applies each allowed key with a value of the right type', () {
    final store = _Store();
    final applied = applyLinkSettings(store, {
      'theme.v1': 'midnight',
      'appearance.v1': 'dark',
      'nightTheme.v1': {
        'enabled': true,
        'theme': 'lamplight',
        'from': 1320,
        'to': 360,
      },
      'increaseContrast.v1': true,
      'paper.v1': 'ruled',
      'writingFont.v1': 'monospace',
      'editorTextScale.v1': 1.4,
      'markdownInNotes.v1': false,
      'numberSystem.v1': 'indian',
      'resultsVisible.v2': false,
      'notesGrouping.v1': 'aToZ',
      'dailySeparators.v1': false,
      'askBeforeDeleting.v1': false,
      'caret.v1': {
        'n1': [3, 1700000000000],
      },
      'shortcuts.v1': _shortcuts,
    }, keyboard: true);
    expect(applied, hasLength(15));
    expect(store.data['theme.v1'], 'midnight');
    expect(store.data['editorTextScale.v1'], 1.4);
    expect(store.data['nightTheme.v1'], {
      'enabled': true,
      'theme': 'lamplight',
      'from': 1320,
      'to': 360,
    });
    expect(store.data['shortcuts.v1'], _shortcuts);
  });

  test('ignores junk: wrong types, unknown names, keys off the list', () {
    final store = _Store()..put('theme.v1', 'dusk');
    final applied = applyLinkSettings(store, {
      'theme.v1': 'neon',
      'appearance.v1': 3,
      'nightTheme.v1': {
        'enabled': 'yes',
        'theme': 'lamplight',
        'from': 1,
        'to': 2,
      },
      'increaseContrast.v1': 'true',
      'editorTextScale.v1': 40,
      'numberSystem.v1': null,
      'caret.v1': {
        'n1': 'here',
        2: [1, 2],
      },
      'shortcuts.v1': _shortcuts,
      'sync.v1': {'token': 'stolen'},
      'billing.v1': {'plan': 'pro'},
      'mcp.clients.v1': ['x'],
      'hiddenNotes.pin.v1': '1234',
      'pageWidth.v1': 'full',
      'voice.language.v1': 'fr',
    }, keyboard: false);
    expect(applied, isEmpty);
    expect(store.data, {'theme.v1': 'dusk'});
    expect(applyLinkSettings(store, 'not a map', keyboard: true), isEmpty);
    expect(applyLinkSettings(store, ['theme.v1'], keyboard: true), isEmpty);
  });

  test('shortcuts reach a computer only from a computer', () {
    final phone = _Store();
    applyLinkSettings(phone, {'shortcuts.v1': _shortcuts}, keyboard: false);
    expect(phone.data.containsKey('shortcuts.v1'), isFalse);
  });

  test('carets: only well-formed ones, the 40 most recent', () {
    final store = _Store()
      ..put('caret.v1', {
        for (var i = 0; i < 60; i++) 'note-$i': [i, i * 1000],
        'bad': [-1, 5],
      });
    final read = readLinkSettings(store, keyboard: false)!['caret.v1'] as Map;
    expect(read, hasLength(40));
    expect(read.containsKey('note-59'), isTrue);
    expect(read.containsKey('note-0'), isFalse);
    expect(read.containsKey('bad'), isFalse);
  });
}
