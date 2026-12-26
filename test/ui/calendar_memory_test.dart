import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';

void main() {
  final now = DateTime(2026, 12, 10, 10, 40);

  test('a new window opens with the panel closed, on today in Day, with the '
      'divider in the middle', () {
    final memory = CalendarMemory(now: () => now);
    expect(memory.panelOpen, isFalse);
    expect(memory.view, CalendarView.day);
    expect(memory.day, DateTime(2026, 12, 10));
    expect(memory.divider, CalendarMemory.defaultDivider);
  });

  test('each window keeps its own panel and divider', () {
    final first = CalendarMemory(now: () => now);
    final second = CalendarMemory(now: () => now);
    first.togglePanel();
    first.setDivider(0.62);
    expect(first.panelOpen, isTrue);
    expect(first.divider, 0.62);
    expect(second.panelOpen, isFalse);
    expect(second.divider, CalendarMemory.defaultDivider);
  });

  test('the divider stays between 30% and 70%', () {
    final memory = CalendarMemory(now: () => now)..setDivider(0.1);
    expect(memory.divider, CalendarMemory.minDivider);
    memory.setDivider(0.95);
    expect(memory.divider, CalendarMemory.maxDivider);
  });

  test('closing the panel forgets its Details', () {
    final memory = CalendarMemory(now: () => now)
      ..setPanelOpen(true)
      ..pickInPanel(const TaskPick('t'));
    memory.setPanelOpen(false);
    memory.setPanelOpen(true);
    expect(memory.panelPick, isNull);
  });

  test('stepping moves by the view, and Today comes back', () {
    final memory = CalendarMemory(now: () => now);
    memory.step(1);
    expect(memory.day, DateTime(2026, 12, 11));
    memory.setView(CalendarView.week);
    memory.step(-1);
    expect(memory.day, DateTime(2026, 12, 4));
    memory.setView(CalendarView.month);
    memory.step(1);
    expect(memory.day, DateTime(2027, 1, 1));
    memory.showToday();
    expect(memory.day, DateTime(2026, 12, 10));
  });

  test('showing a day in Day with a pick opens its Details there', () {
    final memory = CalendarMemory(now: () => now)..setView(CalendarView.month);
    memory.showDay(
      DateTime(2026, 12, 3, 15),
      inDay: true,
      pick: const NotePick('n'),
    );
    expect(memory.view, CalendarView.day);
    expect(memory.day, DateTime(2026, 12, 3));
    expect(memory.pagePick, const NotePick('n'));
    memory.setView(CalendarView.week);
    expect(memory.pagePick, isNull);
  });
}
