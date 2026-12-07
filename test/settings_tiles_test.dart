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
  testWidgets('a section’s tile is its Hugeicon in white on a top-lit '
      'gradient, and Notes stays amber', (tester) async {
    await _pump(tester, const SettingsTile(SettingsSection.notes, size: 30));

    final box = tester.widget<Container>(
      find.descendant(
        of: find.byType(SettingsTile),
        matching: find.byType(Container),
      ),
    );
    final gradient =
        (box.decoration! as BoxDecoration).gradient! as LinearGradient;
    expect(gradient.colors, const [Color(0xFFFFC53D), Color(0xFFF0A00A)]);
    expect(gradient.begin, Alignment.topCenter);
    final mark = tester.widget<KapyIcon>(find.byType(KapyIcon));
    expect(mark.icon, KapyIcons.noteOutlined);
    expect(mark.color, const Color(0xFFFFFFFF));
    expect(
      tester.getSize(find.byType(KapyIcon)).width,
      closeTo(30 * 0.68, 0.01),
    );
  });

  testWidgets('every section has its own tile', (tester) async {
    final seen = <(Color, Color)>{};
    for (final section in SettingsSection.values) {
      expect(section.tileIcon, isNotNull, reason: section.name);
      seen.add(section.tileColors);
    }
    // General and About share grey, and Privacy and Account share blue.
    expect(seen.length, SettingsSection.values.length - 2);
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
