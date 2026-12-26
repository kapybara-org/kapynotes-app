import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ai/kapy_ai.dart';
import '../../core/theme.dart';
import 'kapy_ai_parts.dart';

/// Search words as the panel says them: “Pena Palace opening hours” and
/// “Pena Palace tickets”.
String kapySearchWords(List<String> words) => '“${words.join('” and “')}”';

/// A page by its site's name: its host without "www.".
String kapySite(String address) {
  final uri = Uri.tryParse(address);
  return uri == null || uri.host.isEmpty
      ? address
      : uri.host.replaceFirst(RegExp(r'^www\.'), '');
}

Future<void> _openOutside(Uri uri) async {
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// Before the first search on this device: the words Kapy would search
/// for, what goes where and what it costs, then Search, and Answer (or
/// Change) without searching. Before a search whose words come partly from
/// the notes: those words named, then Search or Not now.
class KapyWebSearchNotice extends StatelessWidget {
  const KapyWebSearchNotice({
    super.key,
    required this.kapyAi,
    required this.ask,
    this.compact = false,
  });

  final KapyAi kapyAi;
  final KapyWebSearchAsk ask;

  /// A phone's sheet, whose words read a size larger.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final body = compact
        ? kapyText(14, 21, palette.textSecondary)
        : kapyText(13, 19, palette.textSecondary);
    final fromNotes = ask.fromNotes;
    final first = fromNotes.isEmpty;
    return DecoratedBox(
      key: const ValueKey('kapy-ai-web-notice'),
      decoration: BoxDecoration(
        color: palette.editorBackground,
        border: Border.all(color: palette.separator),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                KapyIcon(
                  KapyIcons.globalSearchOutlined,
                  size: 20,
                  color: palette.textPrimary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Search the web for this?',
                    style: kapyText(
                      16,
                      22,
                      palette.textPrimary,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text.rich(
              TextSpan(
                text: 'Kapy would search for ',
                children: [
                  TextSpan(
                    text: kapySearchWords(ask.words),
                    style: compact
                        ? kapyText(
                            14,
                            21,
                            palette.textPrimary,
                            weight: FontWeight.w500,
                          )
                        : kapyText(
                            13,
                            19,
                            palette.textPrimary,
                            weight: FontWeight.w500,
                          ),
                  ),
                  TextSpan(
                    text: first
                        ? '. Only those words go to a web search service, '
                              'which doesn’t keep them. Your notes never do. '
                              'Searching adds 2 credits, however many '
                              'searches it takes.'
                        : '. ${kapySearchWords(fromNotes)} '
                              '${fromNotes.length == 1 ? 'is' : 'are'} from '
                              'your notes.',
                  ),
                ],
              ),
              style: body,
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 44,
              child: TextButton(
                key: const ValueKey('kapy-ai-web-search'),
                onPressed: () => unawaited(kapyAi.proceed()),
                style: TextButton.styleFrom(
                  backgroundColor: palette.textPrimary,
                  foregroundColor: palette.editorBackground,
                  shape: const StadiumBorder(),
                  overlayColor: Colors.transparent,
                ),
                child: Text(
                  'Search',
                  style: kapyText(
                    15,
                    20,
                    palette.editorBackground,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 40,
              child: TextButton(
                key: const ValueKey('kapy-ai-web-without'),
                onPressed: () => unawaited(kapyAi.answerWithoutSearching()),
                style: TextButton.styleFrom(
                  foregroundColor: palette.textPrimary,
                  shape: const StadiumBorder(),
                  overlayColor: Colors.transparent,
                ),
                child: Text(
                  !first
                      ? 'Not now'
                      : ask.change
                      ? 'Change without searching'
                      : 'Answer without searching',
                  style: kapyText(
                    15,
                    20,
                    palette.textPrimary,
                    weight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            if (first) ...[
              const SizedBox(height: 12),
              Text(
                'Kapy asks once on this device. You can turn searching off in '
                'Settings › Kapy AI.',
                style: kapyText(12, 16, palette.textTertiary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A line for each search while an answer is on its way: a 14 px spinner
/// in the accent while it runs, a tick once it's done.
class KapySearchingLines extends StatelessWidget {
  const KapySearchingLines(this.lines, {super.key, this.compact = false});

  final List<KapySearchLine> lines;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final style = compact
        ? kapyText(14, 20, palette.textSecondary)
        : kapyText(13, 19, palette.textSecondary);
    return Semantics(
      liveRegion: true,
      child: Column(
        key: const ValueKey('kapy-ai-searching'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, line) in lines.indexed)
            Padding(
              padding: EdgeInsets.only(top: index == 0 ? 3 : 15),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.only(top: compact ? 3 : 2.5),
                    child: SizedBox.square(
                      dimension: 14,
                      child: line.done
                          ? KapyIcon(
                              KapyIcons.checkRounded,
                              size: 14,
                              color: palette.textTertiary,
                            )
                          : Padding(
                              padding: const EdgeInsets.all(1.5),
                              child: CircularProgressIndicator(
                                key: const ValueKey('kapy-ai-searching-spin'),
                                strokeWidth: 1.5,
                                strokeCap: StrokeCap.round,
                                color: palette.accent,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        text: line.done
                            ? 'Searched the web for '
                            : 'Searching the web for ',
                        children: [
                          TextSpan(
                            text: kapySearchWords([line.words]),
                            style: kapyText(
                              compact ? 14 : 13,
                              compact ? 20 : 19,
                              palette.textPrimary,
                              weight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                      style: style,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// What an answer did about the web, under it or on its change's card:
/// the words it searched for and the sites it found, that it found
/// nothing, or why it didn't search with the one way forward.
class KapyWebFooter extends StatelessWidget {
  const KapyWebFooter({
    super.key,
    required this.kapyAi,
    required this.message,
    this.onCard = false,
    this.launch = _openOutside,
  });

  final KapyAi kapyAi;
  final KapyMessage message;

  /// On a change's card, whose search words go without an icon.
  final bool onCard;
  final Future<void> Function(Uri uri) launch;

  /// Whether [message] has anything to say here.
  static bool shows(KapyAi kapyAi, KapyMessage message) =>
      switch (message.web?.status) {
        KapyWebStatus.searched => true,
        KapyWebStatus.off => !kapyAi.webSearch,
        KapyWebStatus.credits => true,
        null => message.pages.isNotEmpty,
      };

  @override
  Widget build(BuildContext context) {
    if (!shows(kapyAi, message)) return const SizedBox.shrink();
    final palette = context.palette;
    final quiet = kapyText(12, onCard ? 17 : 16, palette.textTertiary);
    final web = message.web;
    final pages = message.pages;
    Widget line(KapyIconData? icon, InlineSpan text) => Padding(
      padding: EdgeInsets.only(top: onCard ? 0 : 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Padding(
              padding: const EdgeInsets.only(top: 1.5),
              child: KapyIcon(icon, size: 13, color: palette.textTertiary),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(child: Text.rich(text, style: quiet)),
        ],
      ),
    );
    final said = switch (web) {
      KapyWeb(status: KapyWebStatus.searched, :final words) => line(
        onCard && pages.isNotEmpty ? null : KapyIcons.globeOutlined,
        TextSpan(
          text: pages.isEmpty
              ? 'Searched the web for ${kapySearchWords(words)}. Nothing found.'
              : 'Searched the web for ${kapySearchWords(words)}',
        ),
      ),
      KapyWeb(status: KapyWebStatus.off) => line(
        KapyIcons.globeOffOutlined,
        TextSpan(
          text: 'Searching the web is off. ',
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: GestureDetector(
                key: const ValueKey('kapy-ai-web-turn-on'),
                behavior: HitTestBehavior.opaque,
                onTap: () => kapyAi.webSearch = true,
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Text(
                    'Turn on',
                    style:
                        kapyText(
                          12,
                          onCard ? 17 : 16,
                          palette.textPrimary,
                          weight: FontWeight.w500,
                        ).copyWith(
                          decoration: TextDecoration.underline,
                          decorationColor: palette.textTertiary,
                        ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      KapyWeb(status: KapyWebStatus.credits) => line(
        KapyIcons.globeOffOutlined,
        TextSpan(text: creditsLine(kapyAi.cloudUsage?.resetsAt)),
      ),
      null => null,
    };
    return Column(
      key: const ValueKey('kapy-ai-web'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?said,
        if (pages.isNotEmpty) ...[
          if (said != null) SizedBox(height: onCard ? 10 : 12),
          Text('Sources', style: kapyText(12, 16, palette.textTertiary)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final page in pages) _chip(context, page)],
          ),
        ],
      ],
    );
  }

  /// "Not enough credits left to search the web. More come on 1 February."
  static String creditsLine(DateTime? resetsAt) => [
    'Not enough credits left to search the web.',
    if (resetsAt != null)
      'More come on ${resetsAt.day} ${kapyMonths[resetsAt.month - 1]}.',
  ].join(' ');

  /// A site a search found, by its name, opening the page.
  Widget _chip(BuildContext context, String address) {
    final palette = context.palette;
    final uri = Uri.tryParse(address);
    final opens = uri != null && uri.isScheme('https');
    return Material(
      key: ValueKey('kapy-ai-source-${kapySite(address)}'),
      color: palette.hover,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: opens ? () => unawaited(launch(uri)) : null,
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KapyIcon(
                KapyIcons.globeOutlined,
                size: 13,
                color: palette.textSecondary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  kapySite(address),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: kapyText(
                    13,
                    16,
                    palette.textPrimary,
                    weight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
