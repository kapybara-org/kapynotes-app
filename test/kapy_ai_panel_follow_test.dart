import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';

void main() {
  late KapyAiPanelController panel;
  setUp(() => panel = KapyAiPanelController());
  tearDown(() => panel.dispose());

  test('"This note" follows the note on screen', () {
    panel.open(noteId: 'todos');
    expect(panel.noteId, 'todos');
    var told = 0;
    panel.addListener(() => told++);
    panel.follow('requirements');
    expect(panel.noteId, 'requirements');
    expect(told, 1);
    panel.follow('requirements');
    expect(told, 1, reason: 'the same note changes nothing');
  });

  test('with no note on screen there is no chip', () {
    panel.open(noteId: 'todos');
    panel.follow(null);
    expect(panel.noteId, isNull);
    panel.follow('requirements');
    expect(panel.noteId, 'requirements');
  });

  test('✕ asks across all notes for the note on screen, and another note '
      'brings the chip back', () {
    panel.open(noteId: 'todos');
    panel.detachNote();
    expect(panel.noteId, isNull);
    panel.follow('todos');
    expect(panel.noteId, isNull, reason: 'still the same note on screen');
    panel.follow('requirements');
    expect(panel.noteId, 'requirements');
  });

  test('a chat opened from the chats, or a new one, brings the chip back', () {
    panel.open(noteId: 'todos');
    panel.detachNote();
    panel.restoreNote();
    expect(panel.noteId, 'todos');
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
    expect(panel.noteId, isNull);

    panel.detachPeriod();
    expect(panel.period, isNull);
    expect(panel.noteId, isNull, reason: 'the period ✕ asks across all notes');
    panel.follow('todos');
    expect(panel.noteId, 'todos');
  });

  test('a chat that is not about a period shows the note on screen again', () {
    final week = RecapPeriod.containing(
      DateTime(2026, 11, 17),
      RecapKind.week,
      firstWeekday: DateTime.monday,
    );
    panel.open(period: week);
    panel.follow('todos', quietly: true);
    panel.scopeTo(null);
    expect(panel.noteId, 'todos');
  });
}
