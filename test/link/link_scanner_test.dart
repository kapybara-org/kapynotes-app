import 'dart:async';
import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/link/link_scanner.dart';
import 'package:material_ui/material_ui.dart';

import '../images/fake_camera.dart';
import 'fake_link_flows.dart';

class _StreamingCamera extends FakeCameraPlatform {
  _StreamingCamera(super.directory);

  late StreamController<CameraImageData> frames;

  @override
  bool supportsImageStreaming() => true;

  @override
  Future<void> setFocusMode(int cameraId, FocusMode mode) async {
    calls.add(mode.name);
  }

  @override
  Stream<CameraImageData> onStreamedFrameAvailable(
    int cameraId, {
    CameraImageStreamOptions? options,
  }) {
    calls.add('stream');
    frames = StreamController<CameraImageData>(
      onCancel: () async {
        calls.add('stop');
      },
    );
    return frames.stream;
  }
}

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
    LinkScanner.debugReader = (_) async => null;
  });
  tearDown(() {
    LinkScanner.debugReader = null;
    CameraPlatform.instance = before;
    directory.deleteSync(recursive: true);
  });

  Future<List<LinkCameraProblem>> scan(
    WidgetTester tester, {
    ValueChanged<String>? onCode,
  }) async {
    final problems = <LinkCameraProblem>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: LinkScanner(onCode: onCode ?? (_) {}, onProblem: problems.add),
      ),
    );
    await tester.pumpAndSettle();
    return problems;
  }

  testWidgets('a computer reports no camera without opening a reader', (
    tester,
  ) async {
    LinkScanner.debugReader = null;
    final camera = _StreamingCamera(directory);
    CameraPlatform.instance = camera;
    expect(await scan(tester), [LinkCameraProblem.none]);
    expect(camera.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the reader gets the brightness plane including row padding', (
    tester,
  ) async {
    final camera = _StreamingCamera(directory);
    CameraPlatform.instance = camera;
    final bytes = Uint8List(12);
    final reads = <String>[];
    LinkScanner.debugReader = (frame) async {
      expect(frame, (bytes: bytes, rowBytes: 6, width: 4, height: 2));
      return fakeLinkUrl;
    };
    expect(await scan(tester, onCode: reads.add), isEmpty);
    camera.frames.add(
      CameraImageData(
        format: const CameraImageFormat(ImageFormatGroup.yuv420, raw: 35),
        width: 4,
        height: 2,
        planes: [CameraImagePlane(bytes: bytes, bytesPerRow: 6)],
      ),
    );
    await tester.pump();
    expect(reads, [fakeLinkUrl]);
  });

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

  testWidgets('the camera restarts on resume, including a quick interruption', (
    tester,
  ) async {
    final camera = _StreamingCamera(directory);
    CameraPlatform.instance = camera;
    expect(await scan(tester), isEmpty);
    expect(camera.calls, ['auto', 'stream']);
    for (final interrupted in [
      AppLifecycleState.inactive,
      AppLifecycleState.paused,
    ]) {
      final before = camera.calls.length;
      tester.binding.handleAppLifecycleStateChanged(interrupted);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(camera.calls.skip(before), ['stop', 'dispose', 'auto', 'stream']);
    }
    expect(camera.calls.where((c) => c == 'stream'), hasLength(3));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(camera.calls.last, 'dispose');
  });

  testWidgets('a code held in view fires once; the next code still works', (
    tester,
  ) async {
    late ValueChanged<String> frame;
    final reads = <String>[];
    LinkScanner.debugCamera = (onCode, _) {
      frame = onCode;
      return const SizedBox.shrink();
    };
    addTearDown(() => LinkScanner.debugCamera = null);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: LinkScanner(
          onCode: reads.add,
          onProblem: (_) => fail('camera unavailable'),
        ),
      ),
    );
    frame('other');
    frame('other');
    frame(fakeLinkUrl);
    frame(fakeLinkUrl);
    expect(reads, ['other', fakeLinkUrl]);
  });
}
