import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/answer_markdown.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../editor/code_highlighting.dart';

/// Lays [child] out scrolled sideways under [padding], for code wider than
/// the answer: the answer's own sideways scroll, so code scrolls the way a
/// table does.
typedef KapyAiSideScroll =
    Widget Function({
      required Key key,
      required EdgeInsets padding,
      required Widget child,
    });

/// Fenced code in an answer: the language over it and Copy beside that, and
/// the code below in the note editor's colours, scrolled sideways when a
/// line is longer than the answer. A language the editor doesn't colour, or
/// none, stays plain. While the code is still being written there is no
/// Copy yet, and the row it sits on keeps its height, so nothing moves when
/// it comes.
class KapyAiCode extends StatefulWidget {
  const KapyAiCode(this.code, {super.key, required this.sideScroll});

  final AnswerCode code;
  final KapyAiSideScroll sideScroll;

  /// The row over the code that holds its language and Copy.
  static const double headerHeight = 36;

  @override
  State<KapyAiCode> createState() => _KapyAiCodeState();
}

class _KapyAiCodeState extends State<KapyAiCode> {
  /// The code and language [_tokens] were worked out for.
  (String, String)? _for;
  List<CodeToken> _tokens = const [];

  List<CodeToken> _tokensOf(String language, String code) {
    final key = (language, code);
    if (key != _for) {
      _for = key;
      _tokens = CodeHighlighter.tokensOf(language, code);
    }
    return _tokens;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final code = widget.code;
    final language = code.language?.trim() ?? '';
    final size = TextRole.body.size;
    final brightness = palette.brightness;
    // Drawn at the weight the rest of the answer is for this light or dark,
    // as the editor draws a note's code, so dark code isn't heavier.
    final style = ladder(
      TextStyle(
        fontFamily: AppFonts.mono,
        fontFamilyFallback: AppFonts.monoFallback,
        fontSize: size,
        height: (size * 21 / 13).roundToDouble() / size,
        color: palette.textPrimary,
      ),
      AppWeight.regular,
      brightness: brightness,
    )!;
    TextStyle tokenStyle(CodeTokenKind kind) {
      final own = codeTokenStyle(palette, kind);
      final weight = own.fontWeight;
      if (weight == null) return own;
      return ladder(
        style.merge(own),
        weight.value.toDouble(),
        brightness: brightness,
      )!;
    }

    final tokens = _tokensOf(language, code.code);
    final spans = <TextSpan>[];
    var at = 0;
    for (final token in tokens) {
      if (token.start > at) {
        spans.add(TextSpan(text: code.code.substring(at, token.start)));
      }
      spans.add(
        TextSpan(
          text: code.code.substring(token.start, token.end),
          style: tokenStyle(token.kind),
        ),
      );
      at = token.end;
    }
    if (at < code.code.length) {
      spans.add(TextSpan(text: code.code.substring(at)));
    }
    final radius = BorderRadius.circular(AppRadii.group);
    return DecoratedBox(
      decoration: BoxDecoration(color: palette.codePanel, borderRadius: radius),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: palette.controlBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: KapyAiCode.headerHeight,
              child: Padding(
                padding: const EdgeInsets.only(left: 14, right: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        kapyAiLanguageName(language) ?? '',
                        key: const ValueKey('kapy-ai-code-language'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextRole.secondary.inColor(
                          palette.textTertiary,
                          line: 16,
                        ),
                      ),
                    ),
                    if (!code.open) _CopyCode(code.code),
                  ],
                ),
              ),
            ),
            widget.sideScroll(
              key: const ValueKey('kapy-ai-code'),
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Text.rich(
                TextSpan(style: style, children: spans),
                key: const ValueKey('kapy-ai-code-text'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What the row over the code calls [language], as an info string gives
/// it: the name a person knows it by ("C++" for `cpp`, "Shell" for any
/// shell), or null for plain text, none, or a language the editor doesn't
/// know, rather than a word nobody explained.
String? kapyAiLanguageName(String language) =>
    switch (CodeHighlighter.languageName(language)) {
      null || 'Plain text' => null,
      'Bash' => 'Shell',
      final name => name,
    };

/// Copy, with its icon: puts the code as it was written on the clipboard.
class _CopyCode extends StatelessWidget {
  const _CopyCode(this.code);

  final String code;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = palette.textSecondary;
    return TextButton(
      key: const ValueKey('kapy-ai-code-copy'),
      onPressed: () {
        unawaited(Clipboard.setData(ClipboardData(text: code)));
        Toast.show(context, 'Copied', icon: KapyIcons.copyRounded);
      },
      style:
          TextButton.styleFrom(
            minimumSize: const Size(0, 28),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: ink,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.control),
            ),
            overlayColor: Colors.transparent,
          ).copyWith(
            backgroundColor: KapyTheme.fillStates(
              Colors.transparent,
              ink: ink,
              disabled: Colors.transparent,
            ),
          ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          KapyIcon(KapyIcons.copyRounded, size: 14, color: ink),
          Text('Copy', style: TextRole.secondary.inColor(ink, line: 16)),
        ],
      ),
    );
  }
}
