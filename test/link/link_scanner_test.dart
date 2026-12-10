import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/link/link_scanner.dart';
import 'package:material_ui/material_ui.dart';

import '../images/fake_camera.dart';

/// Android's camera service failing to start, as CI's emulator without a
/// camera does, rather than listing none.
class _FailingCameras extends FakeCameraPlatform {
  _FailingCameras(super.directory);

  @override
  Future<List<CameraDescription>> availableCameras() async =>
      throw PlatformException(
        code: 'ExecutionException',
        message: 'Device reporting less cameras than anticipated',
      );
}

void main() {
  late Directory directory;
  late CameraPlatform before;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('link-scanner');
    before = CameraPlatform.instance;
  });
  tearDown(() {
    CameraPlatform.instance = before;
    directory.deleteSync(recursive: true);
  });

  Future<List<LinkCameraProblem>> scan(WidgetTester tester) async {
    final problems = <LinkCameraProblem>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: LinkScanner(onCode: (_) {}, onProblem: problems.add),
      ),
    );
    await tester.pumpAndSettle();
    return problems;
  }

  testWidgets('a camera service that fails to start counts as no camera', (
    tester,
  ) async {
    CameraPlatform.instance = _FailingCameras(directory);
    expect(await scan(tester), [LinkCameraProblem.none]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a device that lists no camera has none', (tester) async {
    CameraPlatform.instance = FakeCameraPlatform(directory)..cameras = const [];
    expect(await scan(tester), [LinkCameraProblem.none]);
  });
}
