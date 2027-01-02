import 'package:material_ui/material_ui.dart';

enum CallFace {
  ringing,
  hello,
  listening,
  thinking,
  speaking,
  muted,
  paused,
  bye,
}

class KapyCallFace extends CustomPainter {
  const KapyCallFace(this.face, {required this.dark});

  final CallFace face;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final small = size.width <= 24;
    final ink = Paint()..color = const Color(0xFF171717);
    final line = Paint()
      ..color = ink.color
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 2.7;
    final fill = Paint();
    canvas.save();
    canvas.scale(size.width / 48);
    canvas.translate(1, 2);
    canvas.drawRect(
      const Rect.fromLTWH(-1, -2, 48, 48),
      fill..color = const Color(0xFFFFE4C6),
    );
    canvas.drawRect(
      const Rect.fromLTWH(-1, 34, 48, 12),
      fill..color = const Color(0xFFF9BD80),
    );
    final head = Path()
      ..moveTo(4, 34)
      ..lineTo(4, 32)
      ..cubicTo(4, 26, 5, 20, 9, 15);
    final ear = Path();
    switch (face) {
      case CallFace.ringing:
        head.cubicTo(5, 5, 13, 2, 16, 10);
        ear
          ..moveTo(11.2, 9.5)
          ..lineTo(12.6, 12);
      case CallFace.muted || CallFace.paused:
        head.cubicTo(1.5, 10, 8, 4.5, 16, 10);
        ear
          ..moveTo(9.8, 11.2)
          ..lineTo(12.4, 12.4);
      default:
        head.cubicTo(4, 7, 11, 4, 16, 10);
        ear
          ..moveTo(11.4, 10.9)
          ..lineTo(13.4, 12.9);
    }
    head
      ..quadraticBezierTo(20, 8, 26, 10)
      ..cubicTo(30, 4, 36, 8, 34, 14)
      ..quadraticBezierTo(36, 17, 37, 19)
      ..cubicTo(45, 22, 45, 31, 40, 34);
    canvas.drawPath(head, fill..color = const Color(0xFFEC8E45));
    final muzzle = Path()
      ..moveTo(37, 19)
      ..cubicTo(26, 16, 22, 22, 24, 29);
    canvas.drawPath(
      Path.from(muzzle)
        ..quadraticBezierTo(24.8, 31.8, 27, 34)
        ..lineTo(40, 34)
        ..cubicTo(45, 31, 45, 22, 37, 19),
      fill..color = const Color(0xFFFFF0D6),
    );
    canvas.drawPath(head, line);
    canvas.drawLine(const Offset(-1, 34), const Offset(47, 34), line);
    line
      ..strokeWidth = 2.25
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(muzzle, line);
    if (!small) canvas.drawPath(ear, line);
    _eye(canvas, ink, line, small);
    _snout(canvas, ink, line, small);
    canvas.restore();
    if (dark) {
      canvas.drawCircle(
        size.center(Offset.zero),
        size.width / 2,
        line
          ..color = const Color(0xFFFFE4C6)
          ..strokeWidth = (size.width / 24).clamp(2.0, 6.0),
      );
    }
  }

  void _eye(Canvas canvas, Paint ink, Paint line, bool small) {
    if (small) line.strokeWidth = 3;
    void eye(double x, double y, double rx, double ry) => canvas.drawOval(
      Rect.fromCenter(center: Offset(x, y), width: 2 * rx, height: 2 * ry),
      ink,
    );
    final lid = Path();
    switch (face) {
      case CallFace.ringing:
        return eye(17.5, 19.7, small ? 2.8 : 2.35, small ? 3.12 : 2.8);
      case CallFace.hello:
        lid
          ..moveTo(14.6, 21.5)
          ..quadraticBezierTo(17.7, 15.3, 21, 21.5);
      case CallFace.listening:
        return eye(18, 20.5, small ? 2.45 : 2, small ? 2.67 : 2.35);
      case CallFace.thinking:
        eye(20.2, 17.3, small ? 2.45 : 2, small ? 2.42 : 2.1);
        lid
          ..moveTo(13.3, 17.5)
          ..quadraticBezierTo(13.9, 14.6, 16.7, 14.3);
      case CallFace.speaking:
        lid
          ..moveTo(15.7, 18.8)
          ..quadraticBezierTo(18, 18, 20.3, 18.8)
          ..lineTo(20.3, 20.6)
          ..cubicTo(20.3, 23.5, 15.7, 23.5, 15.7, 20.6);
        return canvas.drawPath(lid, ink);
      case CallFace.muted:
        lid
          ..moveTo(14.8, 20.2)
          ..lineTo(20.9, 20.2);
      case CallFace.paused:
        lid
          ..moveTo(14.5, 19.5)
          ..quadraticBezierTo(17.7, 23.9, 21, 19.5);
      case CallFace.bye:
        lid
          ..moveTo(15.3, 17.6)
          ..lineTo(20.2, 20.5)
          ..lineTo(15.3, 22.8);
    }
    canvas.drawPath(lid, line);
  }

  void _snout(Canvas canvas, Paint ink, Paint line, bool small) {
    final top = small ? 22.6 : 23.0;
    final bottom = small
        ? 25.4
        : face == CallFace.speaking
        ? 25.6
        : 26.0;
    canvas.drawPath(
      Path()
        ..moveTo(30, top)
        ..quadraticBezierTo(34, top - 1.3, 38, top)
        ..quadraticBezierTo(38, bottom, 34, bottom)
        ..quadraticBezierTo(30, bottom, 30, top),
      ink,
    );
    line.strokeWidth = small ? 2.35 : 2.25;
    final mouth = Path();
    switch (face) {
      case CallFace.ringing || CallFace.hello:
        final width = face == CallFace.ringing ? 5.0 : 4.25;
        mouth
          ..moveTo(34 - width, 27)
          ..quadraticBezierTo(34, 28.5, 34 + width, 27)
          ..cubicTo(34 + width, 29.5, 36.6, 31.8, 34, 31.8)
          ..cubicTo(31.4, 31.8, 34 - width, 29.5, 34 - width, 27);
        return canvas.drawPath(mouth, ink);
      case CallFace.listening:
        final y = small ? 28.5 : 28.0;
        mouth
          ..moveTo(34, 24)
          ..lineTo(34, y)
          ..moveTo(30, 29)
          ..quadraticBezierTo(32, small ? 30.5 : 31, 34, y)
          ..quadraticBezierTo(36, small ? 30.5 : 30, 38, 29);
      case CallFace.thinking:
        mouth
          ..moveTo(34, 24)
          ..lineTo(34, 28.2)
          ..lineTo(29.3, 29.4);
      case CallFace.speaking:
        return canvas.drawOval(const Rect.fromLTWH(31.7, 26.9, 4.6, 5), ink);
      case CallFace.muted:
        mouth
          ..moveTo(34, 24)
          ..lineTo(34, 28.7)
          ..moveTo(30.8, 28.7)
          ..lineTo(37.2, 28.7);
      case CallFace.paused:
        mouth
          ..moveTo(34, 24)
          ..lineTo(34, 28.3)
          ..moveTo(31.5, 28.5)
          ..quadraticBezierTo(34, 29.7, 36.5, 28.5);
      case CallFace.bye:
        mouth
          ..moveTo(34, 24)
          ..lineTo(34, 27.7)
          ..moveTo(29.7, 27.9)
          ..quadraticBezierTo(33.5, 32.4, 38.4, 27.9);
    }
    canvas.drawPath(mouth, line);
  }

  @override
  bool shouldRepaint(KapyCallFace oldDelegate) =>
      face != oldDelegate.face || dark != oldDelegate.dark;
}
