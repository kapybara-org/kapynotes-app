import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zxing2/qrcode.dart';

import '../../core/theme.dart';

/// Why a phone's scanner can't see: the camera is off for Kapy Notes, or the
/// phone has none.
enum LinkCameraProblem { off, none }

/// A phone's camera, reading square codes, with the four corner marks over it
/// that turn orange and close in once one is [found].
///
/// Only phones scan (spec §2): computers never build this. The frames are
/// read on the phone itself by a decoder written in Dart, in an isolate of
/// its own, and nothing leaves the phone.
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

  @override
  State<LinkScanner> createState() => _LinkScannerState();
}

class _LinkScannerState extends State<LinkScanner> with WidgetsBindingObserver {
  CameraController? _controller;
  int _generation = 0;
  bool _reading = false;
  DateTime _lastRead = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    if (LinkScanner.debugCamera != null) return;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_open());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_controller == null) unawaited(_open());
    } else if (state == AppLifecycleState.paused) {
      _close();
    }
  }

  @override
  void didUpdateWidget(LinkScanner old) {
    super.didUpdateWidget(old);
    final controller = _controller;
    if (widget.found && !old.found && controller != null) {
      unawaited(HapticFeedback.selectionClick());
    }
  }

  @override
  void dispose() {
    if (LinkScanner.debugCamera == null) {
      WidgetsBinding.instance.removeObserver(this);
    }
    _close();
    super.dispose();
  }

  Future<void> _open() async {
    final generation = ++_generation;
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
      } catch (_) {
        await controller.dispose();
        rethrow;
      }
      if (!mounted || generation != _generation) {
        await controller.dispose();
        return;
      }
      setState(() => _controller = controller);
      await controller.startImageStream(_read);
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

  void _close() {
    _generation++;
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(controller.dispose());
  }

  void _read(CameraImage image) {
    final now = DateTime.now();
    if (_reading ||
        widget.found ||
        now.difference(_lastRead) < const Duration(milliseconds: 150)) {
      return;
    }
    _reading = true;
    _lastRead = now;
    final luma = image.planes.first;
    final frame = (
      bytes: Uint8List.fromList(luma.bytes),
      rowBytes: luma.bytesPerRow,
      width: image.width,
      height: image.height,
    );
    final generation = _generation;
    unawaited(
      Isolate.run(() => readSquareCode(frame)).then((text) {
        _reading = false;
        if (text != null && mounted && generation == _generation) {
          widget.onCode(text);
        }
      }, onError: (Object _) => _reading = false),
    );
  }

  @override
  Widget build(BuildContext context) {
    final debug = LinkScanner.debugCamera;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: Colors.black,
          child: debug != null
              ? debug(widget.onCode, widget.onProblem)
              : _preview(),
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
String? readSquareCode(
  ({Uint8List bytes, int rowBytes, int width, int height}) frame,
) {
  try {
    return QRCodeReader()
        .decode(BinaryBitmap(HybridBinarizer(_Luma(frame))))
        .text;
  } on ReaderException {
    return null;
  }
}

/// A frame's brightness, its first plane, row by row without the padding a
/// camera may leave at the end of each.
class _Luma extends LuminanceSource {
  _Luma(({Uint8List bytes, int rowBytes, int width, int height}) frame)
    : _data = _tight(frame),
      super(frame.width, frame.height);

  final Int8List _data;

  static Int8List _tight(
    ({Uint8List bytes, int rowBytes, int width, int height}) frame,
  ) {
    if (frame.rowBytes == frame.width) return frame.bytes.buffer.asInt8List();
    final tight = Int8List(frame.width * frame.height);
    for (var y = 0; y < frame.height; y++) {
      tight.setRange(
        y * frame.width,
        (y + 1) * frame.width,
        frame.bytes.buffer.asInt8List(y * frame.rowBytes, frame.width),
      );
    }
    return tight;
  }

  @override
  Int8List getRow(int y, Int8List? row) {
    final out = row != null && row.length >= width ? row : Int8List(width);
    out.setRange(0, width, _data, y * width);
    return out;
  }

  @override
  Int8List getMatrix() => _data;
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
