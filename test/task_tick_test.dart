import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/tasks/task_marks.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<BoxDecoration> tickUnder(
    WidgetTester tester,
    ThemeData theme, {
    required bool done,
  }) async {
    await tester.pumpWidget(
      Theme(
        data: theme,
        child: Center(child: TaskTick(done: done)),
      ),
    );
    expect(tester.getSize(find.byType(TaskTick)), const Size.square(16));
    return tester
            .widget<Container>(
              find.descendant(
                of: find.byType(TaskTick),
                matching: find.byType(Container),
              ),
            )
            .decoration!
        as BoxDecoration;
  }

  for (final (name, theme, ring, fill) in [
    ('dark', KapyTheme.dark, const Color(0xFF5C5C5C), const Color(0xFFC05815)),
    (
      'light',
      KapyTheme.light,
      const Color(0xFFA3A3A3),
      const Color(0xFFBD5A22),
    ),
  ]) {
    testWidgets('in $name, an open task is a 16 px circle with a 1.5 px ring', (
      tester,
    ) async {
      final look = await tickUnder(tester, theme(), done: false);
      expect(look.shape, BoxShape.circle);
      expect(look.color, isNull);
      expect(look.border, Border.all(color: ring, width: 1.5));
      expect(find.byType(KapyIcon), findsNothing);
    });

    testWidgets('in $name, a ticked task is a filled 16 px circle with a '
        'white tick', (tester) async {
      final look = await tickUnder(tester, theme(), done: true);
      expect(look.shape, BoxShape.circle);
      expect(look.color, fill);
      expect(look.border, isNull);
      final tick = tester.widget<KapyIcon>(find.byType(KapyIcon));
      expect(tick.icon, KapyIcons.checkRounded);
      expect(tick.size, 12);
      expect(tick.color, const Color(0xFFFFFFFF));
    });
  }
}
