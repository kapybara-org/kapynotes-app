import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_zxing/core.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

/// Why a phone's scanner can't see: the camera is off for Kapy Notes, or the
/// phone has none.
enum LinkCameraProblem { off, none }

typedef LinkFrame = ({Uint8List bytes, int rowBytes, int width, int height});

/// A phone's camera, reading square codes, with the four corner marks over it
/// that turn orange and close in once one is [found].
///
/// Only phones scan. The reader's worker decodes frames on this device.
class LinkScanner extends StatefulWidget {
  const LinkScanner({
    super.key,
    required this.onCode,
    required this.onProblem,
    this.found = false,
  });

  /// Each code read, until [found].
  final ValueChanged<String> onCode;
  final ValueChanged<LinkCameraProblem> onProblem;
  final bool found;

  /// Stands in for the camera in a test, which has none.
  @visibleForTesting
  static Widget Function(
    ValueChanged<String> onCode,
    ValueChanged<LinkCameraProblem> onProblem,
  )?
  debugCamera;

  @visibleForTesting
  static Future<String?> Function(LinkFrame)? debugReader;

  @override
  State<LinkScanner> createState() => _LinkScannerState();
}

class _LinkScannerState extends State<LinkScanner> with WidgetsBindingObserver {
  CameraController? _controller;
  Future<void> _cameraWork = Future.value();
  int _generation = 0;
  bool _active = false;
  bool _reading = false;
  String? _lastCode;
  int _emptyFrames = 0;
  final _throttle = Stopwatch();

  @override
  void initState() {
    super.initState();
    if (LinkScanner.debugCamera != null) return;
    WidgetsBinding.instance.addObserver(this);
    _activate(true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _activate(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    if (LinkScanner.debugCamera == null) {
      WidgetsBinding.instance.removeObserver(this);
    }
    _activate(false);
    super.dispose();
  }

  void _activate(bool active) {
    if (active == _active) return;
    _active = active;
    final generation = ++_generation;
    _cameraWork = _cameraWork.then((_) async {
      final controller = _controller;
      _controller = null;
      if (controller != null) await _release(controller);
      if (mounted && generation == _generation && active) {
        await _open(generation);
      }
    });
  }

  Future<void> _open(int generation) async {
    if (!Platform.isAndroid &&
        !Platform.isIOS &&
        LinkScanner.debugReader == null) {
      return widget.onProblem(LinkCameraProblem.none);
    }
    try {
      final cameras = await availableCameras();
      if (!mounted || generation != _generation) return;
      if (cameras.isEmpty) return widget.onProblem(LinkCameraProblem.none);
      final back = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        back,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      try {
        await controller.initialize();
        if (!controller.supportsImageStreaming()) {
          throw CameraException('NoStream', null);
        }
        await _bestEffort(() => controller.setFocusMode(FocusMode.auto));
        if (generation == _generation) {
          await controller.startImageStream((image) {
            if (generation == _generation) unawaited(_read(image, generation));
          });
        }
      } catch (_) {
        await _release(controller);
        rethrow;
      }
      if (!mounted || generation != _generation) {
        await _release(controller);
        return;
      }
      setState(() => _controller = controller);
    } on CameraException catch (error) {
      if (!mounted || generation != _generation) return;
      widget.onProblem(switch (error.code) {
        'CameraAccessDenied' ||
        'CameraAccessDeniedWithoutPrompt' ||
        'CameraAccessRestricted' => LinkCameraProblem.off,
        _ => LinkCameraProblem.none,
      });
    } on PlatformException {
      // Android's camera service can fail to start rather than list no
      // cameras, as an emulator without one does.
      if (!mounted || generation != _generation) return;
      widget.onProblem(LinkCameraProblem.none);
    }
  }

  Future<void> _release(CameraController controller) async {
    if (controller.value.isStreamingImages) {
      await _bestEffort(controller.stopImageStream);
    }
    await _bestEffort(controller.dispose);
  }

  Future<void> _bestEffort(Future<void> Function() action) async {
    try {
      await action();
    } on CameraException {
      return;
    } on PlatformException {
      return;
    }
  }

  Future<void> _read(CameraImage image, int generation) async {
    if (_reading ||
        widget.found ||
        image.planes.isEmpty ||
        _throttle.isRunning && _throttle.elapsedMilliseconds < 80) {
      return;
    }
    _reading = true;
    _throttle
      ..reset()
      ..start();
    final luma = image.planes.first;
    String? text;
    try {
      final read = LinkScanner.debugReader ?? readSquareCode;
      text = await read((
        bytes: luma.bytes,
        rowBytes: luma.bytesPerRow,
        width: image.width,
        height: image.height,
      ));
    } on ZxingException {
      if (mounted && generation == _generation) {
        widget.onProblem(LinkCameraProblem.none);
      }
      return;
    } finally {
      _reading = false;
    }
    if (!mounted || generation != _generation || widget.found) return;
    if (text == null) {
      if (++_emptyFrames >= 8) _lastCode = null;
    } else {
      _deliver(text);
    }
  }

  void _deliver(String text) {
    _emptyFrames = 0;
    if (widget.found || text == _lastCode) return;
    _lastCode = text;
    widget.onCode(text);
  }

  @override
  Widget build(BuildContext context) {
    final debug = LinkScanner.debugCamera;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: Colors.black,
          child: debug != null ? debug(_deliver, widget.onProblem) : _preview(),
        ),
        Center(child: LinkScanCorners(found: widget.found)),
      ],
    );
  }

  Widget _preview() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.shrink();
    }
    final size = controller.value.previewSize;
    if (size == null) return CameraPreview(controller);
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    return ClipRect(
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: portrait ? size.height : size.width,
            height: portrait ? size.width : size.height,
            child: CameraPreview(controller),
          ),
        ),
      ),
    );
  }
}

/// Reads the square code in one frame's brightness, or null where there is
/// none. Runs in an isolate.
Future<String?> readSquareCode(LinkFrame frame) async {
  if (!Platform.isAndroid && !Platform.isIOS) return null;
  const reader = BarcodeReader(formats: {BarcodeFormat.qrCode});
  final code = await reader.readPixels(
    PixelBuffer(
      frame.bytes,
      width: frame.width,
      height: frame.height,
      rowStride: frame.rowBytes,
    ),
  );
  return code?.text;
}

/// The four corner marks over the camera: white while looking, and closing
/// in on the code in orange once one is found (180 ms, easeOutCubic).
class LinkScanCorners extends StatelessWidget {
  const LinkScanCorners({super.key, required this.found});

  final bool found;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final accent = context.palette.accent;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: found ? 1 : 0),
      duration: Duration(milliseconds: reduce ? 150 : 180),
      curve: reduce ? Curves.linear : Curves.easeOutCubic,
      builder: (context, t, _) => SizedBox.square(
        dimension: 240,
        child: Padding(
          padding: EdgeInsets.all(48 * t),
          child: CustomPaint(
            painter: _CornersPainter(Color.lerp(Colors.white, accent, t)!),
          ),
        ),
      ),
    );
  }
}

class _CornersPainter extends CustomPainter {
  _CornersPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const arm = 22.0;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final w = size.width;
    final h = size.height;
    canvas
      ..drawPath(
        Path()
          ..moveTo(0, arm)
          ..lineTo(0, 0)
          ..lineTo(arm, 0),
        paint,
      )
      ..drawPath(
        Path()
          ..moveTo(w - arm, 0)
          ..lineTo(w, 0)
          ..lineTo(w, arm),
        paint,
      )
      ..drawPath(
        Path()
          ..moveTo(0, h - arm)
          ..lineTo(0, h)
          ..lineTo(arm, h),
        paint,
      )
      ..drawPath(
        Path()
          ..moveTo(w - arm, h)
          ..lineTo(w, h)
          ..lineTo(w, h - arm),
        paint,
      );
  }

  @override
  bool shouldRepaint(_CornersPainter old) => old.color != color;
}
