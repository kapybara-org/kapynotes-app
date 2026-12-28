import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';

void main() {
  late KapyAiPanelController panel;
  setUp(() => panel = KapyAiPanelController());
  tearDown(() => panel.dispose());

  test('knows the note on screen as it changes', () {
    panel.open(noteId: 'todos');
    expect(panel.onScreen, 'todos');
    var told = 0;
    panel.addListener(() => told++);
    panel.follow('requirements');
    expect(panel.onScreen, 'requirements');
    expect(told, 1);
    panel.follow('requirements');
    expect(told, 1, reason: 'the same note changes nothing');
    panel.follow(null);
    expect(panel.onScreen, isNull);
  });

  test('nothing is tagged for the note on screen', () {
    panel.open(noteId: 'todos');
    expect(panel.mentions, isEmpty);
    panel.follow('requirements');
    expect(panel.mentions, isEmpty);
  });

  test('a note picked with @ is picked even while it is on screen', () {
    panel.open(noteId: 'todos');
    panel.mention(
      const KapyMention(
        kind: KapyMentionKind.note,
        id: 'todos',
        label: 'To do',
      ),
    );
    expect(panel.mentions.map((mention) => mention.id), ['todos']);
  });

  test('a note set aside for what was shared stays out until another is '
      'opened', () {
    panel.open(noteId: 'todos');
    panel.setAside();
    expect(panel.onScreen, isNull);
    panel.follow('todos');
    expect(panel.onScreen, isNull, reason: 'still the same note on screen');
    panel.follow('requirements');
    expect(panel.onScreen, 'requirements');
    panel.setAside();
    panel.open(noteId: 'requirements');
    expect(panel.onScreen, 'requirements', reason: 'opening again forgets it');
  });

  test('a chat about a period keeps its period chip as notes change', () {
    final week = RecapPeriod.containing(
      DateTime(2026, 11, 17),
      RecapKind.week,
      firstWeekday: DateTime.monday,
    );
    panel.open(noteId: 'todos');
    panel.scopeTo(week);
    panel.follow('requirements');
    expect(panel.period, week);

    panel.detachPeriod();
    expect(panel.period, isNull);
    expect(panel.onScreen, 'requirements');
  });
}
