import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/caption_buttons.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the runner is told where maximise is, and told again when the '
      'window widens and the buttons move with its right edge', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final told = <Map<Object?, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      CaptionButtons.channel,
      (call) async {
        if (call.method == 'maximizeButton') {
          told.add(call.arguments as Map<Object?, Object?>);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        CaptionButtons.channel,
        null,
      ),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: const Stack(
          children: [Positioned(top: 0, right: 0, child: CaptionButtons())],
        ),
      ),
    );
    await tester.pumpAndSettle();

    final maximize = find.byKey(const ValueKey('caption-maximize'));
    Map<Object?, Object?> at(Rect rect) => {
      'left': rect.left,
      'top': rect.top,
      'width': rect.width,
      'height': rect.height,
    };
    expect(told.last, at(tester.getRect(maximize)));

    tester.view.physicalSize = const Size(1500, 800);
    await tester.pumpAndSettle();
    expect(tester.getRect(maximize).left, 1500 - 2 * 46);
    expect(told.last, at(tester.getRect(maximize)));
  });
}
