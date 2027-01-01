import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/link/link_parts.dart';
import 'package:kapy_notes/ui/link/link_scanner.dart';
import 'package:material_ui/material_ui.dart';

import '../images/fake_camera.dart';
import 'fake_link_flows.dart';

class _StreamingCamera extends FakeCameraPlatform {
  _StreamingCamera(super.directory);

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
    return StreamController<CameraImageData>(
      onCancel: () async {
        calls.add('stop');
      },
    ).stream;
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

  testWidgets(
    'the displayed square reads from a turned, tilted and padded camera frame',
    (tester) async {
      final code = fakeLinkCode();
      final boundary = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Center(
            child: RepaintBoundary(
              key: boundary,
              child: ColoredBox(
                color: Colors.black,
                child: SizedBox.square(
                  dimension: 320,
                  child: Center(
                    child: RotatedBox(
                      quarterTurns: 1,
                      child: Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()
                          ..setEntry(3, 2, 0.001)
                          ..rotateY(0.7),
                        child: LinkCodeTile(code: code, size: 232),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final box =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await box.toImage(pixelRatio: 2);
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        final width = image.width;
        final height = image.height;
        image.dispose();
        final stride = width + 32;
        final luma = Uint8List(stride * height);
        for (var y = 0; y < height; y++) {
          for (var x = 0; x < width; x++) {
            luma[y * stride + x] = bytes.getUint8((y * width + x) * 4);
          }
        }
        final frame = (
          bytes: luma,
          rowBytes: stride,
          width: width,
          height: height,
        );
        expect(await readSquareCode(frame), code.url);
        for (var i = 0; i < luma.length; i++) {
          luma[i] = 255 - luma[i];
        }
        expect(await readSquareCode(frame), code.url);
        luma.fillRange(0, luma.length, 0);
        expect(await readSquareCode(frame), isNull);
      });
    },
  );
}
