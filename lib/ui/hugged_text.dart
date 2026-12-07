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
      TextPainter laid(InlineSpan span) => TextPainter(
        text: TextSpan(style: base, children: [span]),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();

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
      // Whole characters only, then back over any space before the "…", and
      // further while the cut still runs over.
      // The last whole character's end at or before [at].
      int before(int at) {
        var end = 0;
        for (final character in plain.characters) {
          if (end + character.length > at) break;
          end += character.length;
        }
        return end;
      }

      var kept = before(cut);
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

      while (true) {
        while (kept > 0 && plain[kept - 1].trim().isEmpty) {
          kept--;
        }
        if (kept == 0) break;
        final trial = laid(cutAt(kept));
        final fits = trial.width <= box.maxWidth;
        trial.dispose();
        if (fits) break;
        kept = before(kept - 1);
      }
      return shown(cutAt(kept), whole: plain);
    },
  );
}
