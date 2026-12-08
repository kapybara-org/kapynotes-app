// Android's keyboard suggests words in the note, as in other apps, which
// brings its strip of suggestions, glide typing and the swipe from delete
// that takes a word at a time. What it shows comes as a word being composed,
// underlined until it is committed; it never corrects anything. A hidden
// note's words teach the keyboard nothing.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/note_driver.dart';
import 'support/phone_keyboard.dart';
import 'test_fonts.dart';

/// What the field asked the platform's keyboard for when it connected.
Map<String, dynamic> _configuration(WidgetTester tester) =>
    ((tester.testTextInput.log
                    .lastWhere((call) => call.method == 'TextInput.setClient')
                    .arguments
                as List)[1]
            as Map)
        .cast<String, dynamic>();

/// Composes [steps] one after another, checking that the note holds each
/// with the caret after it, as a keyboard shows a word being typed.
Future<void> _composeSteps(
  NoteDriver driver,
  PhonePlatform platform,
  List<String> steps,
) async {
  final start = driver.value.selection.start;
  for (final step in steps) {
    await platform.compose(step);
    expect(driver.value.text.substring(start, start + step.length), step);
    expect(
      driver.value.selection,
      TextSelection.collapsed(offset: start + step.length),
    );
    expect(
      driver.value.composing,
      TextRange(start: start, end: start + step.length),
    );
  }
}

void main() {
  setUpAll(loadTestFonts);

  testWidgets('the note asks Android\'s keyboard for suggestions and never '
      'for corrections', (tester) async {
    await openOnPhone(tester, noteLines(3), 3);
    final asked = _configuration(tester);
    expect(asked['enableSuggestions'], isTrue);
    expect(asked['autocorrect'], isFalse);
    expect(asked['enableIMEPersonalizedLearning'], isTrue);
  }, variant: android);

  testWidgets('an iPhone\'s keyboard is asked for what it was before', (
    tester,
  ) async {
    await openOnPhone(tester, noteLines(3), 3);
    final asked = _configuration(tester);
    expect(asked['enableSuggestions'], isFalse);
    expect(asked['autocorrect'], isFalse);
  }, variant: iOS);

  testWidgets('a hidden note\'s words, and its table\'s, teach the keyboard '
      'nothing', (tester) async {
    const body =
        'Diary\nMy own words\n\n| Who | What |\n|---|---|\n| Me | Tea |';
    await openOnPhone(
      tester,
      body,
      body.indexOf(' own'),
      keyboardLearns: ValueNotifier(false),
    );
    expect(_configuration(tester)['enableIMEPersonalizedLearning'], isFalse);
    await tester.tapAt(
      NoteDriver(tester).toGlobal(
        NoteDriver(
          tester,
        ).caretRect(TextPosition(offset: body.indexOf('Tea') + 1)).center,
      ),
    );
    await tester.pumpAndSettle();
    final cell = find.byKey(const ValueKey('table-cell-editor'));
    expect(cell, findsOneWidget);
    expect(
      tester.widget<TextField>(cell).enableIMEPersonalizedLearning,
      isFalse,
    );
  }, variant: android);

  testWidgets('a note hidden while its keyboard is up stops teaching the '
      'keyboard at once, and teaches it again when shown', (tester) async {
    final learns = ValueNotifier(true);
    addTearDown(learns.dispose);
    await openOnPhone(tester, noteLines(3), 3, keyboardLearns: learns);
    Map<String, dynamic>? updated() {
      final calls = tester.testTextInput.log.where(
        (call) => call.method == 'TextInput.updateConfig',
      );
      return calls.isEmpty
          ? null
          : (calls.last.arguments as Map).cast<String, dynamic>();
    }

    expect(updated(), isNull);
    learns.value = false;
    await tester.pump();
    expect(updated()?['enableIMEPersonalizedLearning'], isFalse);
    expect(updated()?['enableSuggestions'], isTrue);
    learns.value = true;
    await tester.pump();
    expect(updated()?['enableIMEPersonalizedLearning'], isTrue);
  }, variant: android);

  testWidgets('a table\'s cell learns words in a note that isn\'t hidden', (
    tester,
  ) async {
    const body = 'Trip\n\n| Who | What |\n|---|---|\n| Me | Tea |';
    await openOnPhone(tester, body, 2);
    await tester.tapAt(
      NoteDriver(tester).toGlobal(
        NoteDriver(
          tester,
        ).caretRect(TextPosition(offset: body.indexOf('Tea') + 1)).center,
      ),
    );
    await tester.pumpAndSettle();
    final cell = find.byKey(const ValueKey('table-cell-editor'));
    expect(
      tester.widget<TextField>(cell).enableIMEPersonalizedLearning,
      isTrue,
    );
  }, variant: android);

  testWidgets('a glide-typed word commits whole, and the space after it', (
    tester,
  ) async {
    const body = 'Trip\nPack the ';
    final driver = await openOnPhone(tester, body, body.length);
    final platform = PhonePlatform(tester);
    await _composeSteps(driver, platform, ['sunscreen']);
    await platform.finish();
    await platform.commit(' ');
    expect(driver.value.text, 'Trip\nPack the sunscreen ');
    expect(driver.value.selection.baseOffset, driver.value.text.length);
    expect(driver.value.composing.isCollapsed, isTrue);
  }, variant: android);

  testWidgets('a suggestion picked replaces the word being typed, and an '
      'emoji does too', (tester) async {
    const body = 'Trip\nWe ';
    final driver = await openOnPhone(tester, body, body.length);
    final platform = PhonePlatform(tester);
    await _composeSteps(driver, platform, ['h', 'he', 'hel']);
    await platform.commit('help ');
    expect(driver.value.text, 'Trip\nWe help ');
    expect(driver.value.selection.baseOffset, driver.value.text.length);
    await _composeSteps(driver, platform, ['h', 'ha', 'happy']);
    await platform.commit('😀');
    expect(driver.value.text, 'Trip\nWe help 😀');
    expect(driver.value.selection.baseOffset, driver.value.text.length);
    expect(driver.value.composing.isCollapsed, isTrue);
  }, variant: android);

  testWidgets('the swipe from delete takes a word at a time, and only what '
      'it selected', (tester) async {
    const body = 'Trip\nPack the sunscreen and hats';
    final driver = await openOnPhone(tester, body, body.length);
    final platform = PhonePlatform(tester);
    await platform.select(-4, extend: true);
    await platform.select(-4, extend: true);
    expect(
      driver.value.selection,
      TextSelection(baseOffset: body.length, extentOffset: body.length - 8),
    );
    await platform.deleteSelection();
    expect(driver.value.text, 'Trip\nPack the sunscreen ');
    expect(driver.value.selection.baseOffset, driver.value.text.length);
  }, variant: android);

  // Each line kind the editor draws for itself, with a word composed on it
  // and committed: it keeps its look while the word is underlined, and
  // Return after it does what it does after a typed word.
  for (final (kind, body, word, then) in [
    (
      'a checklist row',
      'Groceries\n- [ ] Buy ',
      'milk',
      'Groceries\n- [ ] Buy milk\n- [ ] ',
    ),
    (
      'a task row',
      'Errands\n☐ Send the ',
      'deck',
      'Errands\n☐ Send the deck\n☐ ',
    ),
    (
      'a sum',
      'Budget\nTea 40 + cake ',
      'sixty',
      'Budget\nTea 40 + cake sixty\n',
    ),
    (
      'a heading',
      'Trip\n## Plans for ',
      'tomorrow',
      'Trip\n## Plans for tomorrow\n',
    ),
    ('a quote', 'Trip\n> Keep it ', 'simple', 'Trip\n> Keep it simple\n> '),
  ]) {
    testWidgets('a word composed on $kind commits into it, and Return after '
        'it goes on as usual', (tester) async {
      final driver = await openOnPhone(tester, body, body.length);
      final platform = PhonePlatform(tester);
      final row = driver.caretRect(driver.value.selection.extent);
      final steps = [
        for (var i = 1; i <= word.length; i++) word.substring(0, i),
      ];
      await _composeSteps(driver, platform, steps);
      final composing = driver.caretRect(driver.value.selection.extent);
      expect(composing.height, closeTo(row.height, 0.01));
      expect(composing.top, closeTo(row.top, 0.01));
      await platform.finish();
      expect(driver.value.text, body + word);
      expect(driver.value.selection.baseOffset, (body + word).length);
      await platform.commit('\n');
      expect(driver.value.text, then);
      expect(driver.value.selection.baseOffset, then.length);
    }, variant: android);
  }

  testWidgets('a word composed inside bold stays bold, between its marks', (
    tester,
  ) async {
    const body = 'Trip\nSay **bold** news';
    final caret = body.indexOf('** news');
    final driver = await openOnPhone(tester, body, caret);
    final platform = PhonePlatform(tester);
    await _composeSteps(driver, platform, ['e', 'er']);
    await platform.commit('er');
    expect(driver.value.text, 'Trip\nSay **bolder** news');
    expect(driver.value.selection.baseOffset, caret + 2);
  }, variant: android);

  testWidgets('a word composed in a table\'s cell commits into the cell', (
    tester,
  ) async {
    const body = 'Trip\n\n| Who | What |\n|---|---|\n| Me | Tea |\n\nafter';
    final driver = await openOnPhone(tester, body, 2);
    await tester.tapAt(
      driver.toGlobal(
        driver.caretRect(TextPosition(offset: body.indexOf('Tea') + 3)).center,
      ),
    );
    await tester.pumpAndSettle();
    final cell = find.byKey(const ValueKey('table-cell-editor'));
    final field = tester.widget<TextField>(cell).controller!;
    final word = field.text;
    final at = word.length;
    expect(word, isNotEmpty);
    for (final step in [' c', ' ca', ' cake']) {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: '$word$step',
          selection: TextSelection.collapsed(offset: at + step.length),
          composing: TextRange(start: at + 1, end: at + step.length),
        ),
      );
      await tester.pump();
      expect(field.text, '$word$step');
    }
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: '$word cake',
        selection: TextSelection.collapsed(offset: at + 5),
      ),
    );
    await tester.pumpAndSettle();
    expect(driver.value.text, contains('| $word cake |'));
    expect(field.selection.baseOffset, at + 5);
  }, variant: android);
}
