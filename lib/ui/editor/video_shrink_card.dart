import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../sync/device_name.dart' show thisPhoneWord;
import '../../video/video_shrink.dart';
import 'note_image_layout.dart';

/// Where a smaller copy is being made in the note: the video's first frame,
/// dimmed, with the copy's progress and Cancel over it, then, if it could not
/// be finished, why, with Try again and Remove. [job] is null for a place a
/// copy was left in when the app closed, which can only be removed.
class VideoShrinkCard extends StatelessWidget {
  const VideoShrinkCard({
    super.key,
    required this.job,
    required this.box,
    this.onCancel,
    this.onRetry,
    this.onRemove,
  });

  final ShrinkJob? job;
  final NoteImageBox box;
  final VoidCallback? onCancel;
  final VoidCallback? onRetry;
  final VoidCallback? onRemove;

  static const _cream = Color(0xFFF5F2E9);
  static const _ink = Color(0xFF15171A);

  @override
  Widget build(BuildContext context) {
    final job = this.job;
    final radius = BorderRadius.circular(box.cropped ? 8 : 10);
    final thumbnail = job?.thumbnail;
    final card = ClipRRect(
      borderRadius: radius,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black,
          border: Border.all(
            color: context.palette.separator,
            width: AppHairline.of(context),
          ),
          borderRadius: radius,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (thumbnail != null)
              Image.memory(thumbnail, fit: BoxFit.cover, gaplessPlayback: true),
            const ColoredBox(color: Color(0x9E080807)),
            if (job == null)
              _elsewhere()
            else
              ValueListenableBuilder<ShrinkFailure?>(
                valueListenable: job.failure,
                builder: (context, failure, _) => failure == null
                    ? _progress(job)
                    : _failed(
                        body: switch (failure) {
                          ShrinkFailure.noSpace =>
                            'There is not enough space on your '
                                '$thisPhoneWord. Free some space, then try '
                                'again.',
                          ShrinkFailure.interrupted =>
                            'Keep Kapy Notes open while it works, then try '
                                'again.',
                          ShrinkFailure.tooBig =>
                            'Even made smaller, it does not fit in '
                                '${job.attachmentMaxBytes ~/ (1024 * 1024)} '
                                'MB. Try a shorter video.',
                          ShrinkFailure.unsupported =>
                            'This $thisPhoneWord can\'t make a smaller copy '
                                'of this '
                                'video. A shorter clip, under '
                                '${job.attachmentMaxBytes ~/ (1024 * 1024)} MB, '
                                'goes in as it is.',
                        },
                        retry:
                            failure != ShrinkFailure.tooBig &&
                            failure != ShrinkFailure.unsupported,
                      ),
              ),
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: noteImageGap / 2),
      child: SizedBox(width: box.width, height: box.height, child: card),
    );
  }

  Widget _progress(ShrinkJob job) => ValueListenableBuilder<double?>(
    valueListenable: job.progress,
    builder: (context, value, _) => _Column(
      children: [
        SizedBox.square(
          dimension: 72,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(painter: _Ring(value ?? 0)),
              Center(
                child: Text(
                  '${((value ?? 0) * 100).floor()}%',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ).merge(_weight(AppWeight.semibold)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _title(
          value == null
              ? 'Waiting to make a smaller copy'
              : 'Making a smaller copy',
        ),
        const SizedBox(height: 8),
        _body('Keep Kapy Notes open until it is done.'),
        const SizedBox(height: 20),
        _button(
          key: const ValueKey('video-shrink-cancel'),
          label: 'Cancel',
          onPressed: onCancel,
        ),
      ],
    ),
  );

  /// A place whose copy this device is not making: on another device, the
  /// phone may still be at work on it, or may have been closed before it was
  /// done, and nothing here can tell which.
  Widget _elsewhere() => _Column(
    children: [
      _title('Waiting for a smaller copy'),
      const SizedBox(height: 8),
      _body(
        'The phone this video was added from makes the copy while Kapy Notes '
        'is open there. If it closed before the copy was done, remove this '
        'and add the video again.',
      ),
      const SizedBox(height: 18),
      _button(
        key: const ValueKey('video-shrink-remove'),
        label: 'Remove',
        onPressed: onRemove,
      ),
    ],
  );

  Widget _failed({required String body, required bool retry}) => _Column(
    children: [
      const KapyIcon(KapyIcons.warningRounded, size: 30, color: Colors.white),
      const SizedBox(height: 12),
      _title('Could not make a smaller copy'),
      const SizedBox(height: 8),
      _body(body),
      const SizedBox(height: 18),
      Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 10,
        children: [
          if (retry)
            _button(
              key: const ValueKey('video-shrink-retry'),
              label: 'Try again',
              onPressed: onRetry,
              solid: true,
            ),
          _button(
            key: const ValueKey('video-shrink-remove'),
            label: 'Remove',
            onPressed: onRemove,
          ),
        ],
      ),
    ],
  );

  static TextStyle _weight(double weight) => TextStyle(
    fontWeight: AppWeight.font(weight),
    fontVariations: AppWeight.wght(weight),
  );

  Widget _title(String text) => Text(
    text,
    textAlign: TextAlign.center,
    style: const TextStyle(
      color: Colors.white,
      fontSize: 16,
      height: 21 / 16,
    ).merge(_weight(AppWeight.semibold)),
  );

  Widget _body(String text) => Text(
    text,
    textAlign: TextAlign.center,
    textWidthBasis: TextWidthBasis.longestLine,
    style: const TextStyle(
      color: Color(0xB8FFFFFF),
      fontSize: 13.5,
      height: 19 / 13.5,
    ),
  );

  Widget _button({
    required Key key,
    required String label,
    required VoidCallback? onPressed,
    bool solid = false,
  }) => TextButton(
    key: key,
    onPressed: onPressed,
    style: TextButton.styleFrom(
      minimumSize: const Size(96, 40),
      padding: const EdgeInsets.symmetric(horizontal: 18),
      backgroundColor: solid ? _cream : null,
      foregroundColor: solid ? _ink : Colors.white,
      textStyle: const TextStyle(
        fontSize: 15,
      ).merge(_weight(solid ? AppWeight.semibold : AppWeight.medium)),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.control),
        side: solid
            ? BorderSide.none
            : const BorderSide(color: Color(0x57FFFFFF)),
      ),
    ),
    child: Text(label),
  );
}

class _Column extends StatelessWidget {
  const _Column({required this.children});

  final List<Widget> children;

  /// A wide video's card is short, so what does not fit it is drawn smaller
  /// rather than cut off.
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: math.max(constraints.maxWidth - 36, 0),
            child: Column(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ),
      ),
    ),
  );
}

class _Ring extends CustomPainter {
  const _Ring(this.value);

  final double value;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 3.0;
    final rect = (Offset.zero & size).deflate(stroke);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      paint..color = const Color(0x47FFFFFF),
    );
    if (value <= 0) return;
    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2 * value,
      false,
      paint..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_Ring old) => old.value != value;
}
