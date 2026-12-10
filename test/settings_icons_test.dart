import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/pro_crown.dart';
import 'package:kapy_notes/ui/settings/settings_sections.dart';
import 'package:material_ui/material_ui.dart';

Future<BuildContext> _pump(
  WidgetTester tester,
  Widget child, {
  ThemeData? theme,
}) async {
  late BuildContext context;
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? KapyTheme.light(),
      home: Builder(
        builder: (c) {
          context = c;
          return Center(child: child);
        },
      ),
    ),
  );
  return context;
}

double _contrast(Color a, Color b) {
  final (hi, lo) = a.computeLuminance() > b.computeLuminance()
      ? (a.computeLuminance(), b.computeLuminance())
      : (b.computeLuminance(), a.computeLuminance());
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  testWidgets('a section’s icon is its Hugeicon in grey, with nothing '
      'behind it, centred in its square', (tester) async {
    final context = await _pump(
      tester,
      const SettingsIcon(SettingsSection.notes, size: 20, extent: 28),
    );

    final mark = tester.widget<KapyIcon>(find.byType(KapyIcon));
    expect(mark.icon, KapyIcons.noteOutlined);
    expect(mark.color, context.palette.textSecondary);
    expect(tester.getSize(find.byType(KapyIcon)), const Size(20, 20));
    expect(tester.getSize(find.byType(SettingsIcon)), const Size(28, 28));
    expect(
      find.descendant(
        of: find.byType(SettingsIcon),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Container ||
              widget is DecoratedBox ||
              widget is ColoredBox ||
              widget is Opacity,
        ),
      ),
      findsNothing,
    );
  });

  testWidgets('the page on show takes the words’ colour, and a section a '
      'search missed goes quiet', (tester) async {
    final context = await _pump(
      tester,
      const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SettingsIcon(SettingsSection.general, selected: true),
          SettingsIcon(SettingsSection.about, dimmed: true),
        ],
      ),
    );
    final marks = tester.widgetList<KapyIcon>(find.byType(KapyIcon)).toList();
    expect(marks[0].color, context.palette.textPrimary);
    expect(marks[1].color, context.palette.textTertiary);
    expect(tester.getSize(find.byType(KapyIcon).first), const Size(16, 16));
  });

  test('every section but the account sits in one of four named groups, in '
      'the order Settings lists them', () {
    expect(settingsGroups.map((group) => group.label), [
      'Everyday',
      'Voice and Kapy AI',
      'Keyboard and privacy',
      'People and updates',
    ]);
    expect(settingsGroups.expand((group) => group.sections), [
      for (final section in SettingsSection.values)
        if (section != SettingsSection.account) section,
    ]);
    final icons = {
      for (final section in SettingsSection.values) section.settingsIcon,
    };
    expect(icons.length, SettingsSection.values.length);
  });

  test('a group named over two or more of its sections, and left unnamed '
      'when one is left', () {
    final keyboard = settingsGroups[2];
    expect(
      settingsGroupLabel(keyboard, const [SettingsSection.privacy]),
      isNull,
    );
    expect(
      settingsGroupLabel(keyboard, keyboard.sections),
      'Keyboard and privacy',
    );
    expect(
      settingsGroupLabel(settingsGroups[1], const [
        SettingsSection.voice,
        SettingsSection.kapyAi,
      ]),
      'Voice and Kapy AI',
    );
  });

  testWidgets('Pro’s crown sits on the face only for Pro, cut out at its top '
      'right', (tester) async {
    await _pump(
      tester,
      const CrownedFace(
        extent: 34,
        pro: true,
        child: SizedBox.square(dimension: 34),
      ),
    );
    final face = tester.getRect(find.byType(ClipPath));
    final crown = tester.getRect(find.byKey(const ValueKey('pro-crown')));
    expect(crown.center.dx, greaterThan(face.center.dx));
    expect(crown.center.dy, lessThan(face.top + 4));
    expect(find.byType(ProCrown), findsOneWidget);

    await _pump(
      tester,
      const CrownedFace(
        extent: 34,
        pro: false,
        child: SizedBox.square(dimension: 34),
      ),
    );
    expect(find.byType(ProCrown), findsNothing);
  });

  for (final dark in [false, true]) {
    testWidgets('Pro’s gold words read on its chip and on a card, '
        '${dark ? 'dark' : 'light'}', (tester) async {
      final context = await _pump(
        tester,
        const SizedBox(),
        theme: dark ? KapyTheme.dark() : KapyTheme.light(),
      );
      final palette = context.palette;
      expect(
        _contrast(palette.goldText, palette.goldChip),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(palette.goldText, palette.cardBackground),
        greaterThanOrEqualTo(4.5),
      );
    });
  }
}
