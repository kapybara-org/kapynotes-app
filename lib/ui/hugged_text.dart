import 'package:material_ui/material_ui.dart';

/// One line of text cut short, when it runs long, by character with the "…"
/// right after the last character kept, never after a space: "Estimate
/// (incl…", not "Estimate (incl …". A screen reader still hears it whole.
class HuggedText extends StatelessWidget {
  HuggedText(String text, {super.key, required this.style, this.textAlign})
    : span = TextSpan(text: text);

  const HuggedText.rich(
    this.span, {
    super.key,
    required this.style,
    this.textAlign,
  });

  final InlineSpan span;
  final TextStyle style;
  final TextAlign? textAlign;

  static const String _ellipsis = '…';

  /// How many times a [HuggedText] has laid its words out to measure them.
  @visibleForTesting
  static int debugLayouts = 0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      Widget shown(InlineSpan span, {String? whole}) => Text.rich(
        span,
        style: style,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
        textAlign: textAlign,
        semanticsLabel: whole,
      );
      if (!box.hasBoundedWidth) return shown(span);
      final base = DefaultTextStyle.of(context).style.merge(style);
      final scaler = MediaQuery.textScalerOf(context);
      final direction = Directionality.of(context);
      // Laid out on one line as long as it runs, as the shown text is.
      TextPainter laid(InlineSpan span) {
        debugLayouts++;
        return TextPainter(
          text: TextSpan(style: base, children: [span]),
          textDirection: direction,
          textScaler: scaler,
          maxLines: 1,
        )..layout();
      }

      final whole = laid(span);
      if (whole.width <= box.maxWidth) {
        whole.dispose();
        return shown(span);
      }
      final plain = span.toPlainText(includeSemanticsLabels: false);
      final mark = laid(const TextSpan(text: _ellipsis));
      final cut = whole
          .getPositionForOffset(
            Offset(box.maxWidth - mark.width, whole.height / 2),
          )
          .offset;
      whole.dispose();
      mark.dispose();
      InlineSpan cutAt(int length) {
        var room = length;
        InlineSpan take(InlineSpan span) {
          if (span is! TextSpan) return span;
          final text = span.text ?? '';
          final own = text.length <= room ? text : text.substring(0, room);
          room -= own.length;
          return TextSpan(
            text: own,
            style: span.style,
            children: [
              for (final child in span.children ?? const <InlineSpan>[])
                if (room > 0) take(child),
            ],
          );
        }

        return TextSpan(
          children: [
            take(span),
            const TextSpan(text: _ellipsis),
          ],
        );
      }

      // The ends of whole characters up to the estimate, each taken back
      // over any space before the "…". The longest that fits with its "…" is
      // kept: the estimate itself in a left-to-right line, and otherwise
      // found by halves, as a right-to-left run's estimate runs long.
      final ends = [0];
      for (final character in plain.characters) {
        final end = ends.last + character.length;
        if (end > cut) break;
        ends.add(end);
      }
      int trimmed(int end) {
        while (end > 0 && plain[end - 1].trim().isEmpty) {
          end--;
        }
        return end;
      }

      bool fits(int length) {
        if (length == 0) return true;
        final trial = laid(cutAt(length));
        final fits = trial.width <= box.maxWidth;
        trial.dispose();
        return fits;
      }

      var low = ends.length - 1;
      if (!fits(trimmed(ends[low]))) {
        var high = low - 1;
        low = 0;
        while (low < high) {
          final mid = (low + high + 1) ~/ 2;
          if (fits(trimmed(ends[mid]))) {
            low = mid;
          } else {
            high = mid - 1;
          }
        }
      }
      final kept = trimmed(ends[low]);
      return shown(cutAt(kept), whole: plain);
    },
  );
}
