part of '../settings_dialog.dart';

/// The Shortcuts page on a phone. The computer's Shortcuts page is the
/// keyboard; this one is how a tap outside the app starts Call Kapy or a
/// new note. It never claims to set Back Tap, and it never shows an address.
extension _PhoneShortcutsSection on _SettingsDialogState {
  /// The public way into the Shortcuts editor. An iCloud link would be one
  /// tap shorter, but it has to be made on a signed-in Mac or iPhone, and
  /// this page has to work without one.
  static const _shortcutsEditor = 'shortcuts://create-shortcut';

  bool get _ios16OrUnknown =>
      AppPlatform.appleMajorVersion == 0 || AppPlatform.appleMajorVersion >= 16;

  bool get _backTap => AppPlatform.isIOS && !hasTabletScreen && _ios16OrUnknown;

  bool get _siri => AppPlatform.isIOS && _ios16OrUnknown;

  bool get _actionButton =>
      AppPlatform.isIOS &&
      !hasTabletScreen &&
      AppPlatform.appleMajorVersion >= 18;

  String? get _needsIos16 {
    if (!AppPlatform.isIOS || _ios16OrUnknown) return null;
    final device = thisDeviceWord;
    return hasTabletScreen
        ? 'Siri can use them once this $device is on iOS 16.'
        : 'Back Tap and Siri can use them once this $device is on iOS 16.';
  }

  List<_Group> _phoneShortcutGroups() => [
    _Group('One tap', const [
      _Setting(
        'phone-shortcut-call',
        'Call Kapy',
        subtitle: 'Starts a talk',
        keywords: ['call', 'voice', 'talk'],
      ),
      _Setting(
        'phone-shortcut-new-note',
        'New note',
        subtitle: 'A new one, not the last',
        keywords: ['write', 'blank note'],
      ),
      _Setting(
        'phone-shortcut-voice',
        'New voice note',
        subtitle: 'A new note, then recording',
        keywords: ['voice', 'dictate', 'record'],
      ),
      _Setting(
        'phone-shortcut-task',
        'New task',
        subtitle: 'Opens Tasks, ready to add one',
        keywords: ['task', 'to-do', 'todo'],
      ),
      _Setting(
        'phone-shortcut-photo',
        'Take a photo',
        subtitle: 'A new note, then the camera',
        keywords: ['photo', 'camera', 'picture'],
      ),
    ], note: _needsIos16),
    if (_backTap)
      _Group(
        'Double tap the back',
        [
          _Setting(
            'phone-shortcut-open-shortcuts',
            'New shortcut',
            subtitle: 'Opens Shortcuts, ready for a new one',
            keywords: const ['back tap', 'double tap', 'accessibility'],
            onTap: _openShortcutsEditor,
            control: SettingsRowButton(
              key: const ValueKey('phone-shortcut-open-shortcuts-button'),
              label: 'Open',
              onPressed: _openShortcutsEditor,
              prominent: true,
            ),
          ),
        ],
        lead: const _PhoneShortcutDrawing(_PhoneShortcutDrawingKind.backTap),
        note:
            'Add Call Kapy in the shortcut, or any of the others. Then open '
            'the Settings app, go to Accessibility, Touch, Back Tap, and '
            'choose that shortcut. This page cannot set Back Tap.',
      ),
    if (_siri)
      _Group(
        'Siri',
        const [
          _Setting(
            'phone-shortcut-siri',
            'What to say',
            subtitle: 'Call Kapy in Kapy Notes',
            keywords: ['siri', 'hey siri', 'voice'],
          ),
        ],
        lead: const _PhoneShortcutDrawing(_PhoneShortcutDrawingKind.siri),
        note:
            'Say that to Siri. Call Kapy on its own looks for someone in '
            'your contacts. Say the app name too.',
      ),
    if (_actionButton)
      _Group(
        'Action button',
        const [
          _Setting(
            'phone-shortcut-action-button',
            'If this iPhone has one',
            subtitle: 'Not every iPhone does',
            keywords: ['action button', 'side button'],
          ),
        ],
        lead: const _PhoneShortcutDrawing(
          _PhoneShortcutDrawingKind.actionButton,
        ),
        note:
            'Open the Settings app, tap Action Button, choose Shortcut, and '
            'pick Call Kapy. This page cannot set it.',
      ),
    if (AppPlatform.isAndroid) ...[
      _Group(
        'Hold the icon',
        const [
          _Setting(
            'phone-shortcut-icon',
            'From the home screen',
            subtitle: 'Hold the Kapy Notes icon, then tap one',
            keywords: ['long press', 'hold', 'icon', 'launcher'],
          ),
        ],
        lead: const _PhoneShortcutDrawing(_PhoneShortcutDrawingKind.iconMenu),
        note:
            'Some home screens show four, so Take a photo may be the one '
            'left off.',
      ),
      _Group(
        'Tiles',
        const [
          _Setting(
            'phone-shortcut-tiles',
            'From the top of the screen',
            subtitle: 'Pull down twice, then add one',
            keywords: ['tiles', 'quick settings', 'pull down', 'shade'],
          ),
        ],
        lead: const _PhoneShortcutDrawing(_PhoneShortcutDrawingKind.tiles),
        note:
            'Call Kapy, New note, and New voice note can sit there. New task '
            'and Take a photo stay on the icon.',
      ),
    ],
  ];

  Future<void> _openShortcutsEditor() async {
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(_shortcutsEditor),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      opened = false;
    }
    if (opened || !mounted) return;
    Toast.show(
      context,
      'Could not open Shortcuts',
      icon: KapyIcons.errorOutlined,
      isError: true,
    );
  }
}

enum _PhoneShortcutDrawingKind { backTap, actionButton, siri, iconMenu, tiles }

/// A small drawing of the gesture, not a picture of the system screen.
class _PhoneShortcutDrawing extends StatelessWidget {
  const _PhoneShortcutDrawing(this.kind);

  final _PhoneShortcutDrawingKind kind;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ExcludeSemantics(
      child: SizedBox(
        key: ValueKey('phone-shortcut-drawing-${kind.name}'),
        height: 96,
        child: CustomPaint(
          painter: _PhoneShortcutPainter(
            kind,
            paper: palette.cardBackground,
            line: palette.textTertiary,
            mark: palette.accent,
            quiet: palette.textSecondary.withValues(alpha: 0.45),
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _PhoneShortcutPainter extends CustomPainter {
  const _PhoneShortcutPainter(
    this.kind, {
    required this.paper,
    required this.line,
    required this.mark,
    required this.quiet,
  });

  final _PhoneShortcutDrawingKind kind;
  final Color paper;
  final Color line;
  final Color mark;
  final Color quiet;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = paper;
    final stroke = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final ink = Paint()..color = mark;
    final soft = Paint()..color = quiet;
    switch (kind) {
      case _PhoneShortcutDrawingKind.backTap:
        _backTap(canvas, size, fill, stroke, ink);
      case _PhoneShortcutDrawingKind.actionButton:
        _actionButton(canvas, size, fill, stroke, ink, soft);
      case _PhoneShortcutDrawingKind.siri:
        _siri(canvas, size, ink, soft);
      case _PhoneShortcutDrawingKind.iconMenu:
        _iconMenu(canvas, size, fill, stroke, ink, soft);
      case _PhoneShortcutDrawingKind.tiles:
        _tiles(canvas, size, fill, stroke, ink, soft);
    }
  }

  void _backTap(Canvas canvas, Size size, Paint fill, Paint stroke, Paint ink) {
    final phone = _phoneRect(size);
    _phone(canvas, phone, fill, stroke);
    final center = phone.center.translate(0, -8);
    for (final radius in [7.0, 13.0]) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -0.8,
        2.4,
        false,
        ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..strokeCap = StrokeCap.round,
      );
    }
    ink.style = PaintingStyle.fill;
  }

  void _actionButton(
    Canvas canvas,
    Size size,
    Paint fill,
    Paint stroke,
    Paint ink,
    Paint soft,
  ) {
    final phone = _phoneRect(size);
    _phone(canvas, phone, fill, stroke);
    final button = RRect.fromRectAndRadius(
      Rect.fromLTWH(phone.left - 3, phone.top + 16, 5, 14),
      const Radius.circular(1.5),
    );
    canvas.drawRRect(button, ink);
    for (final top in [36.0, 46.0]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(phone.left - 2, phone.top + top, 3, 7),
          const Radius.circular(1),
        ),
        soft,
      );
    }
  }

  void _siri(Canvas canvas, Size size, Paint ink, Paint soft) {
    const heights = [18.0, 32.0, 46.0, 28.0, 16.0];
    const width = 6.0;
    const gap = 8.0;
    final total = heights.length * width + (heights.length - 1) * gap;
    var left = (size.width - total) / 2;
    final mid = size.height / 2;
    for (var index = 0; index < heights.length; index++) {
      final height = heights[index];
      final bar = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, mid - height / 2, width, height),
        const Radius.circular(3),
      );
      canvas.drawRRect(bar, index == 2 ? ink : soft);
      left += width + gap;
    }
  }

  void _iconMenu(
    Canvas canvas,
    Size size,
    Paint fill,
    Paint stroke,
    Paint ink,
    Paint soft,
  ) {
    final icon = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(size.width / 2 - 46, size.height / 2 + 8),
        width: 36,
        height: 36,
      ),
      const Radius.circular(8),
    );
    canvas.drawRRect(icon, fill);
    canvas.drawRRect(icon, stroke);
    final menu = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(size.width / 2 + 18, size.height / 2 - 6),
        width: 78,
        height: 52,
      ),
      const Radius.circular(8),
    );
    canvas.drawRRect(menu, fill);
    canvas.drawRRect(menu, stroke);
    final menuRect = menu.outerRect;
    for (var index = 0; index < 3; index++) {
      final top = menuRect.top + 12 + index * 14;
      canvas.drawCircle(
        Offset(menuRect.left + 12, top),
        3,
        index == 0 ? ink : soft,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(menuRect.left + 22, top - 2, index == 0 ? 40 : 28, 4),
          const Radius.circular(2),
        ),
        index == 0 ? ink : soft,
      );
    }
  }

  void _tiles(
    Canvas canvas,
    Size size,
    Paint fill,
    Paint stroke,
    Paint ink,
    Paint soft,
  ) {
    final panel = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(size.width / 2, size.height / 2),
        width: math.min(size.width - 48, 220),
        height: 56,
      ),
      const Radius.circular(14),
    );
    canvas.drawRRect(panel, fill);
    canvas.drawRRect(panel, stroke);
    final rect = panel.outerRect;
    const tile = 22.0;
    const gap = 10.0;
    final span = 4 * tile + 3 * gap;
    var left = rect.center.dx - span / 2;
    for (var index = 0; index < 4; index++) {
      final square = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, rect.center.dy - tile / 2, tile, tile),
        const Radius.circular(6),
      );
      canvas.drawRRect(square, index == 0 ? ink : soft);
      left += tile + gap;
    }
  }

  Rect _phoneRect(Size size) => Rect.fromCenter(
    center: Offset(size.width / 2, size.height / 2),
    width: 42,
    height: 76,
  );

  void _phone(Canvas canvas, Rect rect, Paint fill, Paint stroke) {
    final body = RRect.fromRectAndRadius(rect, const Radius.circular(8));
    canvas.drawRRect(body, fill);
    canvas.drawRRect(body, stroke);
  }

  @override
  bool shouldRepaint(covariant _PhoneShortcutPainter old) =>
      kind != old.kind ||
      paper != old.paper ||
      line != old.line ||
      mark != old.mark ||
      quiet != old.quiet;
}
