import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/link/link_scanner.dart';
import 'package:material_ui/material_ui.dart';

/// A phone's whole screen, and a computer's window with the first-run
/// window's room in it.
const phoneSize = Size(390, 844);
const desktopSize = Size(1100, 700);

/// Lays [child] out as the app would on [platform], in [brightness].
Future<void> pumpLinkScreen(
  WidgetTester tester,
  Widget child, {
  required TargetPlatform platform,
  Brightness brightness = Brightness.dark,
  Size? size,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  final phone =
      platform == TargetPlatform.iOS || platform == TargetPlatform.android;
  tester.view
    ..physicalSize = size ?? (phone ? phoneSize : desktopSize)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: brightness == Brightness.dark
          ? KapyTheme.dark()
          : KapyTheme.light(),
      home: Builder(
        builder: (context) =>
            ColoredBox(color: context.palette.sidebarBackground, child: child),
      ),
    ),
  );
  await tester.pump();
}

/// What a test's camera does: a button that reads [fakeText], one that
/// says the camera is off, and one that says there is none.
void fakeCamera(String fakeText) {
  LinkScanner.debugCamera = (onCode, onProblem) => Align(
    alignment: const Alignment(0, -0.5),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          key: const ValueKey('fake-scan'),
          onPressed: () => onCode(fakeText),
          child: const SizedBox.square(dimension: 8),
        ),
        TextButton(
          key: const ValueKey('fake-camera-off'),
          onPressed: () => onProblem(LinkCameraProblem.off),
          child: const SizedBox.square(dimension: 8),
        ),
        TextButton(
          key: const ValueKey('fake-no-camera'),
          onPressed: () => onProblem(LinkCameraProblem.none),
          child: const SizedBox.square(dimension: 8),
        ),
      ],
    ),
  );
  addTearDown(() => LinkScanner.debugCamera = null);
}

/// Lets the progress steps run out their 450 ms each.
Future<void> pace(WidgetTester tester, [int times = 12]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}
