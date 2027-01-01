import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/phone_note_filters.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<TestGesture> partialPull(WidgetTester tester, double distance) async {
    await tester.pumpWidget(const MaterialApp(home: _Harness(swapped: false)));
    final gesture = await tester.startGesture(const Offset(200, 400));
    await gesture.moveBy(const Offset(0, 24));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 5));
    await gesture.moveBy(Offset(0, distance));
    await tester.pump();
    return gesture;
  }

  testWidgets('a mid-pull list swap does not leave the filter row half open', (
    tester,
  ) async {
    final gesture = await partialPull(tester, 16);
    final before = _visibleHeight(tester);
    expect(before, inExclusiveRange(0, 80), reason: 'the pull opened partway');

    await tester.pumpWidget(const MaterialApp(home: _Harness(swapped: true)));
    await tester.pump();
    expect(
      _visibleHeight(tester),
      inExclusiveRange(0, 80),
      reason: 'the same pull is still open partway after the list is replaced',
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect(_visibleHeight(tester), before >= 40 ? 80 : 0);
  });

  testWidgets('a swap after reversing below halfway closes the row', (
    tester,
  ) async {
    final gesture = await partialPull(tester, -16);
    expect(_visibleHeight(tester), inExclusiveRange(0, 40));
    await tester.pumpWidget(const MaterialApp(home: _Harness(swapped: true)));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_visibleHeight(tester), 0);
  });

  testWidgets('leaving mid-pull does not animate a disposed row', (
    tester,
  ) async {
    final gesture = await partialPull(tester, 16);
    expect(_visibleHeight(tester), inExclusiveRange(0, 80));
    await tester.pumpWidget(const SizedBox.shrink());
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

double _visibleHeight(WidgetTester tester) {
  final controls = find.byKey(const ValueKey('controls'));
  if (controls.evaluate().isEmpty) return 0;
  final clip = find.ancestor(of: controls, matching: find.byType(ClipRect));
  return tester.getSize(clip).height;
}

class _Harness extends StatelessWidget {
  const _Harness({required this.swapped});

  final bool swapped;

  @override
  Widget build(BuildContext context) {
    return PhoneNoteFilters(
      titleButton: false,
      builder: (filters) => Column(
        children: [
          filters.reveal(
            const SizedBox(
              key: ValueKey('controls'),
              height: 80,
              width: double.infinity,
              child: Text('filters'),
            ),
          ),
          Expanded(
            child: swapped
                ? ListView(
                    key: const ValueKey('notes'),
                    children: const [
                      SizedBox(
                        key: ValueKey('note'),
                        height: 48,
                        child: Text('note'),
                      ),
                      SizedBox(height: 2000),
                    ],
                  )
                : const CustomScrollView(
                    key: ValueKey('empty'),
                    primary: true,
                    slivers: [
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: SizedBox(
                          key: ValueKey('empty-body'),
                          child: Text('empty'),
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
