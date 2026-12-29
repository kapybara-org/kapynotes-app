import 'package:flutter/services.dart' show ByteData;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/answer_markdown.dart' show plainInline;
import '../../ai/post_text.dart';
import '../../ai/posts.dart';
import '../../core/theme.dart';
import 'kapy_ai_parts.dart';

/// Posts from a day (KAP-1079), as Kapy AI draws them: My day's Make a
/// post, the choice of network on a post's draft with each network's own
/// mark, the post's words with what isn't in the note marked, and the quiet
/// row that offers another post from the same day.

/// "Make a post · 1 credit" the first time, then "Make a post". Kapy AI
/// Cloud's [credit] only: a model of the person's own costs none.
String makePostLabel({required bool credit}) =>
    credit ? 'Make a post · 1 credit' : 'Make a post';

/// What a sentence a post's note doesn't hold is marked with.
const String notInNoteWords = 'Not in your note';

/// The colour of that mark: the tags' violet, never the accent's orange.
Color notInNoteColor(CalcPalette palette) => palette.tagDots[6];

/// Each network's own mark, as its owner publishes it, in the file for the
/// ground it stands on (assets/posts/SOURCES.md): never tinted, never drawn
/// again in our hand. LinkedIn has none: it gives its mark only to
/// registered developers, so LinkedIn is its name alone.
class PostMark extends StatelessWidget {
  const PostMark(this.network, {super.key, this.size = 14})
    : assert(network != PostNetwork.linkedin, 'LinkedIn has no mark here');

  final PostNetwork network;
  final double size;

  /// Whether [network] has a mark to show.
  static bool has(PostNetwork network) => network != PostNetwork.linkedin;

  static String? asset(PostNetwork network, {required bool dark}) =>
      switch (network) {
        PostNetwork.linkedin => null,
        PostNetwork.x =>
          dark ? 'assets/posts/x_white.svg' : 'assets/posts/x_black.png',
        PostNetwork.instagram =>
          'assets/posts/instagram_${dark ? 'white' : 'black'}.svg',
        PostNetwork.threads =>
          'assets/posts/threads_${dark ? 'white' : 'black'}.svg',
      };

  @override
  Widget build(BuildContext context) {
    final path = asset(
      network,
      dark: context.palette.brightness == Brightness.dark,
    )!;
    final mark = path.endsWith('.svg')
        ? SvgPicture(
            _PublishedSvg(path),
            width: size,
            height: size,
            excludeFromSemantics: true,
          )
        : Image.asset(
            path,
            width: size,
            height: size,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            excludeFromSemantics: true,
          );
    return SizedBox.square(
      key: ValueKey('post-mark-${network.wire}'),
      dimension: size,
      child: mark,
    );
  }
}

/// A mark's SVG as its owner publishes it, with the fill its own
/// stylesheet gives each class put on the shapes ([withClassFills]): the
/// renderer reads no stylesheet, and would draw a white mark black.
class _PublishedSvg extends SvgAssetLoader {
  const _PublishedSvg(super.assetName);

  @override
  String provideSvg(ByteData? message) =>
      withClassFills(super.provideSvg(message));
}

final _classFill = RegExp(
  r'\.([\w-]+)\s*\{\s*fill:\s*(#[0-9a-fA-F]{3,8}|[a-zA-Z]+)\s*;?\s*\}',
);
final _classAttribute = RegExp(r'class="([\w-]+)"');

/// [svg] with each `class="…"` whose stylesheet rule is a fill alone
/// given that fill as an attribute too; nothing else changes.
String withClassFills(String svg) {
  final fills = {
    for (final rule in _classFill.allMatches(svg)) rule[1]!: rule[2]!,
  };
  if (fills.isEmpty) return svg;
  return svg.replaceAllMapped(_classAttribute, (match) {
    final fill = fills[match[1]];
    return fill == null ? match[0]! : '${match[0]} fill="$fill"';
  });
}

/// The small segmented choice of network on a post's draft: LinkedIn by
/// its name, X by its mark alone, which is its letter, and Instagram and
/// Threads by mark and name. Where the four don't fit so, every mark goes
/// and the names stay. The chosen one is the
/// version on screen; [written] are those with a version already, which
/// come back for free, and the rest write one for a credit.
class PostNetworkChoice extends StatelessWidget {
  const PostNetworkChoice({
    super.key,
    required this.chosen,
    required this.onPick,
    this.written = const {},
    this.touch = false,
  });

  final PostNetwork? chosen;
  final Set<PostNetwork> written;

  /// Null while it can't change: an answer is being written, or the note
  /// can't be read.
  final ValueChanged<PostNetwork>? onPick;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final height = touch ? 36.0 : 30.0;
    return Semantics(
      container: true,
      label: 'Network',
      child: Container(
        key: const ValueKey('post-networks'),
        height: height,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: palette.sidebarBackground,
          borderRadius: BorderRadius.circular(height / 2),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final needs = {
              for (final network in PostNetwork.values)
                network: _labelWidth(context, network),
            };
            final share = box.maxWidth / PostNetwork.values.length;
            double need(PostNetwork network, {required bool marks}) =>
                _need(network, needs[network]!, marks: marks) + _segmentInset;
            bool fits(bool marks) =>
                PostNetwork.values
                    .map((network) => need(network, marks: marks))
                    .reduce((a, b) => a + b) <=
                box.maxWidth;
            final marks = fits(true);
            final even = PostNetwork.values.every(
              (network) => need(network, marks: marks) <= share,
            );
            return Row(
              children: [
                for (final network in PostNetwork.values)
                  Expanded(
                    flex: even ? 1 : need(network, marks: marks).ceil(),
                    child: _segment(context, network, height - 6, mark: marks),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Each segment's inset at either end, together.
  static const double _segmentInset = 2 * 4 + 1;

  /// The gap between a mark and its network's name.
  static const double markGap = 5;

  double get _markSize => touch ? 14 : 12;

  /// Whether [network]'s name stands beside its mark: X's mark is its
  /// letter, so it stands alone.
  static bool _named(PostNetwork network) => network != PostNetwork.x;

  /// What [network]'s segment holds, [label] wide, with or without marks.
  double _need(PostNetwork network, double label, {required bool marks}) {
    if (!marks || !PostMark.has(network)) return label;
    return _named(network) ? _markSize + markGap + label : _markSize;
  }

  TextStyle _labelStyle(CalcPalette palette, {required bool on}) => kapyText(
    touch ? 13 : 12,
    16,
    on ? palette.textPrimary : palette.textSecondary,
    weight: on ? FontWeight.w500 : FontWeight.w400,
  );

  /// [network]'s label at its widest, chosen.
  double _labelWidth(BuildContext context, PostNetwork network) {
    final painter = TextPainter(
      text: TextSpan(
        text: network.label,
        style: _labelStyle(context.palette, on: true),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  /// One network: its mark, where all four fit whole with theirs, and its
  /// name, but for X's beside its mark, which never shortens while the
  /// four fit whole without marks.
  Widget _segment(
    BuildContext context,
    PostNetwork network,
    double height, {
    required bool mark,
  }) {
    final palette = context.palette;
    final on = network == chosen;
    final pick = onPick;
    final shown = mark && PostMark.has(network);
    return Semantics(
      button: true,
      selected: on,
      inMutuallyExclusiveGroup: true,
      label: network == PostNetwork.instagram
          ? PostNetwork.instagram.title
          : network.label,
      excludeSemantics: true,
      child: Material(
        color: on ? palette.segmentSelected : Colors.transparent,
        borderRadius: BorderRadius.circular(height / 2),
        elevation: 0,
        child: InkWell(
          key: ValueKey('post-network-${network.wire}'),
          borderRadius: BorderRadius.circular(height / 2),
          onTap: on || pick == null ? null : () => pick(network),
          child: SizedBox(
            height: height,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (shown) ...[
                    PostMark(network, size: _markSize),
                    if (_named(network)) const SizedBox(width: markGap),
                  ],
                  if (!shown || _named(network))
                    Flexible(
                      child: Text(
                        network.label,
                        key: ValueKey('post-network-label-${network.wire}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _labelStyle(palette, on: on),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A post's words, as plain text: its Markdown as words, a link as its
/// words alone, as Copy has them. Each sentence its note doesn't hold
/// ([claimsNotInNote]) is underlined and followed by [notInNoteWords], so it is
/// seen before the post goes anywhere; nothing is dropped or changed. The
/// sentence's last word and the label are one piece, so the label never
/// starts a line where it would read as the next sentence's; the post is
/// read out whole, each label after its sentence.
class KapyPostText extends StatelessWidget {
  const KapyPostText(
    this.text, {
    super.key,
    required this.style,
    this.note,
    this.asked = '',
  });

  final String text;
  final TextStyle style;

  /// The note's words, to check against; null checks nothing, as for a
  /// version written by hand or a note that can't be read now.
  final String? note;

  /// What the person asked for in the questions that wrote the post: a
  /// name they asked to keep or thank passes as the note's words do.
  final String asked;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final words = postWordsOf(text);
    final flagged = note == null
        ? const <NewClaim>[]
        : claimsNotInNote(words, '${note!}\n\n$asked');
    final mark = notInNoteColor(palette);
    final spans = <InlineSpan>[];
    final read = StringBuffer();
    var at = 0;
    for (final sentence in flagged) {
      final said = words.substring(sentence.start, sentence.end);
      final last = said.lastIndexOf(RegExp(r'\s')) + 1;
      final flaggedStyle = TextStyle(
        decoration: TextDecoration.underline,
        decorationStyle: TextDecorationStyle.dotted,
        decorationColor: mark,
        decorationThickness: 2,
        backgroundColor: mark.withValues(alpha: 0.10),
      );
      spans.add(TextSpan(text: words.substring(at, sentence.start)));
      read
        ..write(words.substring(at, sentence.end))
        ..write(' ($notInNoteWords)');
      spans.add(TextSpan(text: said.substring(0, last), style: flaggedStyle));
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: MediaQuery.withNoTextScaling(
            child: Text.rich(
              TextSpan(
                style: style,
                children: [
                  TextSpan(text: said.substring(last), style: flaggedStyle),
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: NotInNoteMark(color: mark),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      at = sentence.end;
    }
    spans.add(TextSpan(text: words.substring(at)));
    read.write(words.substring(at));
    return Text.rich(
      TextSpan(style: style, children: spans),
      key: const ValueKey('post-text'),
      semanticsLabel: read.toString(),
    );
  }
}

/// [text], a post as the model wrote it, as its words: each line's
/// Markdown and links as words, a heading's or a list's marks off.
String postWordsOf(String text) => [
  for (final line in text.replaceAll('\r\n', '\n').split('\n'))
    plainInline(
      line.replaceFirst(RegExp(r'^\s{0,3}(#{1,6}\s+|[-*+•]\s+|>\s?)'), ''),
    ),
].join('\n').trim();

/// The small label after a sentence its note doesn't hold.
class NotInNoteMark extends StatelessWidget {
  const NotInNoteMark({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('post-not-in-note'),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      notInNoteWords,
      style: kapyText(
        11,
        14,
        context.palette.textPrimary,
        weight: FontWeight.w500,
      ),
    ),
  );
}

/// "Another post from this day: the run after work · 1 credit ›": one
/// quiet grey line under a post's draft, "from this note" or "from these
/// notes" for a post of any other. The label, the model's, keeps to the
/// line and ends in "…" rather than being reworded; the cost stays in
/// sight.
class AnotherPostRow extends StatelessWidget {
  const AnotherPostRow({
    super.key,
    required this.label,
    required this.credit,
    required this.onTap,
    this.from = 'this day',
  });

  final String label;
  final bool credit;
  final VoidCallback? onTap;

  /// Where the post came from, as the row names it.
  final String from;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final style = kapyText(12, 16, palette.textTertiary);
    final words = 'Another post from $from: $label';
    return Semantics(
      button: onTap != null,
      label: '$words${credit ? ' · 1 credit' : ''}',
      excludeSemantics: true,
      child: Material(
        color: palette.sidebarBackground,
        borderRadius: BorderRadius.circular(AppRadii.control),
        child: InkWell(
          key: const ValueKey('post-another'),
          borderRadius: BorderRadius.circular(AppRadii.control),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    words,
                    key: const ValueKey('post-another-label'),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
                Text('${credit ? ' · 1 credit' : ''} ›', style: style),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Make a post, under the words of a day's My day note: one tap opens a
/// Kapy AI chat with the post written as a draft. [credit] the first time,
/// on Kapy AI Cloud, so the cost shows before it is spent.
class MakePostChip extends StatelessWidget {
  const MakePostChip({
    super.key,
    required this.onPressed,
    required this.credit,
    this.touch = false,
  });

  final VoidCallback? onPressed;
  final bool credit;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final label = makePostLabel(credit: credit);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: palette.controlBackground,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('make-post'),
          onTap: onPressed,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: touch ? 16 : 12,
              vertical: touch ? 10 : 6,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                KapyIcon(
                  KapyIcons.sparklesOutlined,
                  size: touch ? 16 : 14,
                  color: palette.textSecondary,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: kapyText(
                    touch ? 15 : 13,
                    touch ? 20 : 16,
                    palette.textPrimary,
                    weight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
