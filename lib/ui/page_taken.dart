import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'kapy_ai/kapy_ask_bar.dart' show KapyBarGround, KapyBarRoom;

/// How wide each half of a page split in two must be to keep a name of
/// about twenty letters whole beside its circle, at the default text: a
/// list's inset, a row's padding and circle, and the words' room, which
/// grows with the reader's text.
const double _halfChrome = 90;
const double _halfWords = 160;

/// How much wider than [onePageBelow] a page must grow to be two again, so
/// a window dragged across the line settles on one side of it rather than
/// flickering between them.
const double _onePageBand = 20;

/// Below this page width a page is one column (KAP-1051, KAP-1076): what
/// would stand beside the page, a task's or a meeting's pane, takes the page
/// instead, as Kapy AI's does in a narrow window, and Calendar's Day is one
/// list. About 510 at the default text, so a 600 window beside the rail
/// keeps two columns and a 500 one doesn't. The Calendar and Tasks pages
/// both go by it, so their panes go over at the same width.
double onePageBelow(BuildContext context) =>
    2 *
        (_halfChrome +
            _halfWords *
                math.max(1, MediaQuery.textScalerOf(context).scale(13) / 13)) +
    9;

/// Whether a page [width] wide is one column, given whether it [was]: with
/// [_onePageBand] of give on the way back to two.
bool onePage(BuildContext context, double width, {required bool was}) =>
    width < onePageBelow(context) + (was ? _onePageBand : 0);

/// A pane over the whole page, in a page of one column ([onePage]), where
/// beside the page or over part of it would leave the pane, or the page,
/// too narrow to read. What's [under] stays as it was, out of sight, of
/// focus and of a screen reader while the pane is up, so the way back
/// finds it where it was left. Calendar's and Tasks' panes both take the
/// page through it.
class PageTaken extends StatelessWidget {
  const PageTaken({
    super.key,
    required this.pane,
    required this.under,
    this.paneKey = const ValueKey('page-pane'),
  });

  /// What takes the page, scrolled under the page's inset; with none, what's
  /// under shows.
  final Widget? pane;
  final Widget under;
  final Key paneKey;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final pane = this.pane;
    final taken = pane != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: taken,
          child: ExcludeFocus(
            excluding: taken,
            child: TickerMode(enabled: !taken, child: under),
          ),
        ),
        if (pane != null)
          KapyBarGround(
            color: palette.sidebarBackground,
            child: ColoredBox(
              key: paneKey,
              color: palette.sidebarBackground,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  20,
                  18,
                  20,
                  math.max(24, KapyBarRoom.of(context)),
                ),
                child: pane,
              ),
            ),
          ),
      ],
    );
  }
}
