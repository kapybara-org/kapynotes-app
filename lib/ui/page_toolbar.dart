import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kMiddleMouseButton;
import 'package:flutter/rendering.dart'
    show RenderPositionedBox, RenderProxyBox;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../core/window_chrome.dart';
import '../data/update_checker.dart';
import '../sync/presence.dart';
import '../sync/spaces.dart';
import 'chrome_capsule.dart';
import 'context_menu.dart';
import 'day_strip.dart' show DayLeads, DayNavigator, DayRest;
import 'empty_state.dart' show showListWords;
import 'kapy_ai/kapy_ai_panel.dart' show KapyAiDock;
import 'member_avatars.dart';
import 'note_tabs.dart' show NoteTabRow, clickOpensTabBehind;
import 'toolbar.dart' show UpdateRestartButton;
import 'side_panel.dart' show SidePanelDock;
import 'split_view.dart' show PageStart;
import 'unloaded_pictures_status.dart';
import 'window_pane.dart';
import 'window_drag_area.dart';

/// One level of a page's path: a folder, which opens from the path, or a
/// name such as a drawing's.
typedef PagePlace = ({String name, String? folderId});

/// Where a page is: its place on the rail, such as My notes, then the folders
/// down to the open note's, or a drawing's or a day's name.
class PagePath {
  const PagePath({
    required this.icon,
    required this.root,
    this.levels = const [],
  });

  final KapyIconData icon;
  final String root;

  /// Outermost first. The last is where the page is.
  final List<PagePlace> levels;

  /// The whole path in words, as hovering it shows it.
  String get spoken =>
      [root, for (final level in levels) level.name].join(' › ');
}

TextStyle _chrome(double size, double line, FontWeight weight, Color color) =>
    chromeStyle(
      size: size,
      line: line,
      weight: AppWeight.axisOf(weight),
      color: color,
    );

/// What decides how much of a page's top the toolbar takes: whether it has
/// [tabs], with [otherTabs] open beside the one shown, how many [tools] its
/// right end holds besides the calendar and More, and what its row holds
/// before them ([PageToolbar.tabsOwnRow]),
/// or with a path in their place, whether a day stands at its end
/// ([PageToolbar.pathOwnRow]); and how far in from the page's left the
/// toolbar starts, past a Mac's window buttons ([lead]).
typedef ToolbarLayout = ({
  bool tabs,
  bool otherTabs,
  int tools,
  bool listVisible,
  bool underList,
  bool offersNew,
  bool dated,
  double lead,
});

/// A [PageToolbar.crumb] that knows how much of the row it needs whole, as
/// Tasks' Today and its date, whose width changes with the day.
abstract interface class ToolbarCrumb {
  /// The least width that shows it whole, at the text's size.
  double leastWidth(BuildContext context);

  /// The least width of its shortest form, which it takes with less room
  /// than [leastWidth] gives, before the page's own actions say their least.
  double shortestWidth(BuildContext context);

  /// The least width of its large form, at the page name's size, which it
  /// takes only while the row's right end stands whole beside it, so it
  /// steps down once as the row narrows, before anything else gives way.
  /// None where it has one size, as Calendar's title, which takes its
  /// longest form that fits instead.
  double? largeWidth(BuildContext context);
}

/// The window's one toolbar row over the page (Liquid Glass, Final M1): the
/// open notes' tabs on the left, or a page's own title or path, and on the
/// right the date, then one capsule with the calculations switch, the
/// calendar, Kapy AI and More. Nothing comes between it and the page, which
/// scrolls under it.
///
/// While the notes list is hidden it leads with the way back to the list.
/// Its empty stretches drag the window.
class PageToolbar extends StatelessWidget {
  const PageToolbar({
    super.key,
    this.path,
    this.crumb,
    this.tabs,
    this.openTabs = 0,
    this.date,
    required this.listVisible,
    required this.onShowList,
    this.showListShortcut,
    this.showListLabel,
    this.listNoticeWaiting = false,
    this.create,
    this.underList = false,
    this.onOpenFolder,
    this.unloadedPictures = 0,
    this.onShowUnloadedPicture,
    this.members = const [],
    this.present = const [],
    this.currentUserId = '',
    this.onShare,
    this.calculations,
    this.calendar,
    this.assistant,
    this.moreActions = const [],
    this.assistantInMore,
    this.calendarInMore,
    this.actionsInMore,
    this.calculationsInMore = false,
    this.onMore,
    this.onSubmenu,
    this.updates,
    this.actions,
  }) : assert(path != null || crumb != null || tabs != null);

  /// Where a page with no tabs is, at the left.
  final PagePath? path;

  /// Drawn at the left in place of the path, as Tasks' Today and its date.
  final Widget? crumb;

  /// The open notes' tabs, at the left.
  final Widget? tabs;

  /// How many [tabs] there are: with more than one, the room the tabs keep
  /// holds the count of the others too.
  final int openTabs;

  /// The page's day, before the note's actions. Null on a page with no days.
  final Widget? date;

  /// Shows a folder from the path in this tab, or with behind in a new tab
  /// behind it.
  final void Function(String folderId, {required bool behind})? onOpenFolder;

  final bool listVisible;
  final VoidCallback onShowList;
  final String? showListShortcut;

  /// What the way back to the list says it does: Show everything while only
  /// the note shows, where it brings back the rail and the row too.
  final String? showListLabel;

  /// Whether a notice waits at the top of the hidden list, such as the one
  /// before a Pro trial ends: the way back to the list wears a dot.
  final bool listNoticeWaiting;

  /// The list's New, as a + beside the way back to the list while the list
  /// and its New are hidden: [label] is what a screen reader hears. Left out
  /// while Kapy AI's panel is open beside the page.
  final ({String label, String tooltip, VoidCallback onPressed})? create;

  /// Whether the list lies open over the page.
  final bool underList;

  /// How many of the open note's pictures didn't load. While there are any,
  /// the row counts them before the date, and pressing the count calls
  /// [onShowUnloadedPicture].
  final int unloadedPictures;
  final VoidCallback? onShowUnloadedPicture;

  final List<SpaceMember> members;
  final List<Collaborator> present;
  final String currentUserId;

  /// Opens the note's sharing from the avatars of the people it is shared
  /// with. Share itself is the first of More's actions.
  final VoidCallback? onShare;

  /// The open note's calculations switch, first in the actions' capsule,
  /// while the note has a calculation (KAP-601).
  final Widget? calculations;

  /// The calendar's button, before Kapy AI, opening the panel beside the
  /// note.
  final Widget? calendar;

  /// Kapy AI's button, before More. It hides while Kapy AI is off.
  final Widget? assistant;

  /// Everything else the page offers, under More at the row's far end. A
  /// page with no onMore has nothing to put there and shows no More at all.
  final List<KapyMenuAction> moreActions;
  final void Function(String value, MenuSpot at)? onMore;

  /// Kapy AI's button as a line of More, read as More opens: a row short
  /// of room even with Update in More moves the button into it. Without
  /// it the button stays.
  final KapyMenuAction Function()? assistantInMore;

  /// The calendar's button as a line of More likewise, for a row short of
  /// room even then. Without it the button stays.
  final KapyMenuAction Function()? calendarInMore;

  /// Whether [moreActions] holds the calculations switch, so its button
  /// gives way to it as the calendar's does.
  final bool calculationsInMore;

  /// Opens the list of a More line that has one, such as Move to…, beside
  /// More's menu while it stays open, and says whether the menu closes.
  final Future<bool> Function(String value, MenuSpot beside)? onSubmenu;

  /// Offers the update button once a release has downloaded. Null where
  /// the app does not update itself.
  final UpdateChecker? updates;

  /// A page that is not a note puts its own actions before the capsule.
  final List<Widget>? actions;

  /// The page's own [actions] as lines of More, read as More opens, in
  /// groups: a row with no room for them even at their least, beside the
  /// page's name in its shortest form, moves them there, ahead of the rest.
  /// Without it they stay.
  final List<List<KapyMenuAction>> Function()? actionsInMore;

  /// The row: 14 above and below a 36 capsule.
  static const double height = WindowChrome.rowHeight;

  /// From the page's edges to the row's ends.
  static const double inset = 16;

  /// How far in from the window's left a row across the window starts past
  /// the Mac's buttons, so the first thing in it, the way to the list, keeps
  /// as much room from zoom as the buttons keep above them. Nothing in full
  /// screen, where the buttons are in the menu bar, and nothing on Windows
  /// and Linux, which have none there.
  static double get lead =>
      WindowChrome.rowAcross &&
          WindowChrome.overlaysContent &&
          !WindowChrome.fullScreen.value
      ? WindowChrome.trafficLightsWidth - inset
      : 0;

  /// Whether the way to the list and New keep the row's first line, in the
  /// same place, whatever goes under it, as in a wide window: on a Mac past
  /// its buttons, and on Windows and Linux in the window's corner over the
  /// rail, where a path or the tabs take the row's second line and the first
  /// still holds the right end beside them, the day in its capsule and every
  /// button out of More ([fits]). Where it can't, as beside Windows' caption
  /// buttons with a day leading the row or at a larger text size, they lead
  /// the row's second line, as the tabs or the path do.
  static bool _listKeepsFirstLine({required bool fits}) =>
      WindowChrome.rowAcross && (WindowChrome.overlaysContent || fits);

  /// From the row's left end to its first capsule: [inset], or, for a row
  /// that starts at the window's own left edge on Windows and Linux
  /// ([RowAtWindowEdge]), the cards' 8, so the way to the list stands over
  /// the card's edge.
  static double _left(BuildContext context) =>
      WindowChrome.rowAcross &&
          !WindowChrome.overlaysContent &&
          RowAtWindowEdge.of(context)
      ? WindowPane.inset
      : inset;

  /// How far a row across the window, starting where [lead] leaves it,
  /// runs over the pane before the page starts. Zero elsewhere.
  static double _pastPane(BuildContext context) =>
      WindowChrome.rowAcross ? math.max(0.0, PageStart.of(context) - lead) : 0;

  /// In a row across the window with the list open, how much of the row's
  /// start stands over the list's pane, holding the way to the list and New
  /// (in the same place as with the list hidden), so the tabs start over
  /// the page they belong to, as a Mac's split toolbars do. Zero elsewhere.
  /// With [settled], where it comes to rest while the list slides.
  static double _overList(
    BuildContext context, {
    required bool listVisible,
    bool settled = false,
  }) {
    final start = settled
        ? PageStart.settledOf(context)
        : PageStart.of(context);
    return WindowChrome.rowAcross && listVisible && start > 0
        ? math.max(
            start - lead,
            _left(context) + _listButtonsWidth(offersNew: true) + 8,
          )
        : 0;
  }

  /// Over the list's pane, the day after the way to the list and New: in
  /// the first form that fits the pane's part of the row once the list has
  /// settled, so it keeps its place and its form while the list slides, or
  /// in its shortest where none does. On a computer the day always stands
  /// at the row's start, and the tabs give way to it (Sanjay, 28 Dec).
  /// Below [_arrowsWidth], a chip with no previous or next is not that
  /// shortest: the day keeps those, in the row, rather than lose them.
  /// In a wide window the chip still leads past the note (KAP-1058).
  /// What the list's pane leaves the day, after the way to the list and New.
  static double _dayRoomOverList(
    BuildContext context, {
    required bool offersNew,
  }) =>
      _overList(context, listVisible: true, settled: true) -
      _left(context) -
      _listButtonsWidth(offersNew: offersNew) -
      8;

  static DayRest? _dayOverList(
    BuildContext context, {
    required bool offersNew,
  }) {
    final room = _dayRoomOverList(context, offersNew: offersNew);
    return _dayLeads(context, room, allowChip: false) ??
        (_arrowsStay(context) && room + 0.5 >= _arrowsLeast
            ? DayRest.short
            : _arrowsStay(context)
            ? null
            : DayRest.day);
  }

  /// How wide the day over the list is drawn: its own width, or the pane's
  /// room where that is less and the label gives way.
  static double _dayOverWidth(
    BuildContext context,
    DayRest rest,
    Widget? date, {
    required bool offersNew,
  }) {
    final natural = date is DayNavigator
        ? date.shownWidth(context, rest)
        : DayNavigator.restWidth(context, rest);
    if (rest != DayRest.short || !_arrowsStay(context)) return natural;
    return math.min(
      natural,
      math.max(0, _dayRoomOverList(context, offersNew: offersNew)),
    );
  }

  /// Where the page's part of a row over the list's pane starts: the
  /// page's start ([_overList]) as the list slides, but never short of the
  /// day before it and the row's gap, as with the list hidden, so the tabs
  /// stay where they were until the list reaches them, then go with it.
  /// The day's width is [date]'s own where the row has it, or its widest.
  /// Zero where the row doesn't stand over the list's pane.
  static double _pagePartStart(
    BuildContext context, {
    required bool listVisible,
    required bool dated,
    required bool offersNew,
    Widget? date,
    bool settled = false,
  }) {
    final overList = _overList(
      context,
      listVisible: listVisible,
      settled: settled,
    );
    if (overList == 0) return 0;
    // From the place the page's part has with the list hidden, after the
    // way to the list and New, rather than a step past it.
    final start = settled
        ? PageStart.settledOf(context)
        : PageStart.of(context);
    final sliding = math.max(
      start - lead,
      _left(context) + _listButtonsWidth(offersNew: offersNew) + 8 - inset,
    );
    if (!dated) return sliding;
    final rest = _dayOverList(context, offersNew: offersNew);
    // No form over the list: the day keeps previous and next in the row,
    // and the page's part starts where it would with no day before it.
    if (rest == null) return sliding;
    return math.max(
      sliding,
      _left(context) +
          _listButtonsWidth(offersNew: offersNew) +
          8 +
          _dayOverWidth(context, rest, date, offersNew: offersNew) +
          8 -
          inset,
    );
  }

  /// The row's icon buttons, Kapy AI's among them: 28 tall in a capsule.
  static double get buttonExtent => ChromeCapsule.inner;
  static double get buttonRadius => ChromeCapsule.inner / 2;

  /// Narrower than this, a path with levels to fold keeps its icon, a fold
  /// and its last level. A path of one level, such as Drawings › a drawing,
  /// has nothing to fold, so it stays whole down to [_shortWidth].
  static const double _fullWidth = 720;
  static const double _shortWidth = 560;

  /// Below this, on a computer, the day never stands as a chip with no
  /// previous or next. A wide window still may, where even that chip leads
  /// past the note (KAP-1058).
  static const double _arrowsWidth = 1210;

  static bool _arrowsStay(BuildContext context) =>
      AppPlatform.isDesktop && MediaQuery.sizeOf(context).width < _arrowsWidth;

  /// Previous, next, and the least of the date between them.
  static double get _arrowsLeast =>
      2 * ChromeCapsule.side + 2 * CapsuleButton.width + 4;

  /// The least of the row a page with a [crumb] and no tabs keeps at the
  /// left for it, at the text's size, or more where a [ToolbarCrumb] needs
  /// more to show whole.
  static const double _leastCrumb = 80;

  /// More's line for an update moved into it.
  static const String _updateValue = 'update-and-restart';

  /// The row of the tabs under the toolbar's, where they take one of their
  /// own: a capsule, and under it the room the toolbar's row keeps under
  /// its own.
  static double tabsRowHeight(BuildContext context) =>
      AppControlMetrics.scaleBar(
        context,
        ChromeCapsule.outer + (height - ChromeCapsule.outer) / 2,
      );

  /// How much of the page's top a toolbar laid out as [toolbar] takes on a
  /// page [width] wide: its row, and the tabs' own where they take one.
  static double extentOf(
    BuildContext context, {
    required double width,
    required ToolbarLayout toolbar,
  }) => _extentOf(
    context,
    width: math.max(
      0.0,
      width -
          toolbar.lead -
          _pagePartStart(
            context,
            listVisible: toolbar.listVisible,
            dated: toolbar.dated,
            offersNew: _offersNew(
              context,
              listVisible: toolbar.listVisible,
              underList: toolbar.underList,
              offersNew: toolbar.offersNew,
            ),
            settled: true,
          ),
    ),
    toolbar: toolbar,
  );

  static double _extentOf(
    BuildContext context, {
    required double width,
    required ToolbarLayout toolbar,
  }) {
    // Over the list's pane the day stands in the pane's part of the row, or
    // at the right end; elsewhere it may lead the row.
    final leadsDay =
        toolbar.dated &&
        _overList(context, listVisible: toolbar.listVisible) == 0;
    return AppControlMetrics.scaleBar(context, height) +
        ((toolbar.tabs
                ? tabsOwnRow(
                    context,
                    width: width,
                    listVisible: toolbar.listVisible,
                    underList: toolbar.underList,
                    offersNew: toolbar.offersNew,
                    leadsDay: leadsDay,
                    others: toolbar.otherTabs,
                    tools: toolbar.tools,
                  )
                : pathOwnRow(
                    context,
                    width: width,
                    listVisible: toolbar.listVisible,
                    underList: toolbar.underList,
                    offersNew: toolbar.offersNew,
                    dated: toolbar.dated,
                    leadsDay: leadsDay,
                    tools: toolbar.tools,
                  ))
            ? tabsRowHeight(context)
            : 0);
  }

  /// Whether the tabs take a row of their own under the toolbar's, in a
  /// window [width] wide: where the row can't hold the open tab's name, the
  /// count of the other tabs and + beside the day, the calendar and More,
  /// as on an iPad held upright with the list open, or a narrow window.
  /// The way back to the list then leads the tabs in theirs. A day that
  /// can lead the row ([leadsDay]) and finds a form that fits there keeps
  /// them in the row, with the count of the [others] where they are open
  /// and the right end's [tools]; on a computer, one that finds none sends
  /// them to theirs, and leads the toolbar's row alone.
  static bool tabsOwnRow(
    BuildContext context, {
    required double width,
    required bool listVisible,
    required bool underList,
    required bool offersNew,
    bool leadsDay = false,
    bool others = true,
    int tools = 2,
  }) => leadsDay && AppPlatform.isDesktop
      ? _dayLeadsRow(
              context,
              width,
              listVisible: listVisible,
              offersNew: _offersNew(
                context,
                listVisible: listVisible,
                underList: underList,
                offersNew: offersNew,
              ),
              tabs: true,
              others: others,
              tools: tools,
            ) ==
            null
      : _shared(
              context,
              width,
              listVisible: listVisible,
              offersNew: _offersNew(
                context,
                listVisible: listVisible,
                underList: underList,
                offersNew: offersNew,
              ),
            ) <
            NoteTabRow.leastWidth(folded: false, others: true) + _rightEndLeast;

  /// The least the right end takes beside the tabs: the day, a hairline,
  /// the calendar and More, in one capsule.
  static double get _rightEndLeast =>
      2 * ChromeCapsule.side + 64 + 8 + 2 * CapsuleButton.width + 2;

  /// Whether a page with a path in place of tabs, such as a day's own page,
  /// moves the way back to the list and the path to a row of their own
  /// under the toolbar's, in a window [width] wide: where even with the path
  /// given way to nothing, the row can't hold the right end whole, as at
  /// the smallest window beside Windows' caption buttons, or at the largest
  /// text (rc-log741 add.2). On a computer, a day that finds no form beside
  /// the path's least sends the path there too, and leads the row alone.
  static bool pathOwnRow(
    BuildContext context, {
    required double width,
    required bool listVisible,
    required bool underList,
    required bool offersNew,
    required bool dated,
    bool leadsDay = false,
    int tools = 2,
  }) => leadsDay && AppPlatform.isDesktop
      ? _dayLeadsRow(
              context,
              width,
              listVisible: listVisible,
              offersNew: _offersNew(
                context,
                listVisible: listVisible,
                underList: underList,
                offersNew: offersNew,
              ),
              tabs: false,
              tools: tools,
            ) ==
            null
      : _shared(
              context,
              width,
              listVisible: listVisible,
              offersNew: _offersNew(
                context,
                listVisible: listVisible,
                underList: underList,
                offersNew: offersNew,
              ),
            ) <
            _pathRightEndLeast(context, dated: dated);

  /// The least the right end takes beside a path: with a [dated] page, the
  /// day alone in the actions' capsule, as wide as the widest short day,
  /// "Wed 30", at the reader's text size, and a hairline; then the calendar
  /// and More.
  static double _pathRightEndLeast(
    BuildContext context, {
    required bool dated,
  }) {
    var day = 0.0;
    if (dated) {
      final painter = TextPainter(
        text: TextSpan(
          text: 'Wed 30',
          style: chromeStyle(
            size: 13,
            line: 16,
            weight: AppWeight.medium,
            color: const Color(0xFF000000),
            tabular: true,
          ),
        ),
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      day = 6 + painter.width + 8 + 5;
      painter.dispose();
    }
    return 2 * ChromeCapsule.side + day + 2 * CapsuleButton.width + 2;
  }

  /// Whether the row offers New beside the way back to the list: always on
  /// a computer, whose list has no New of its own ([WindowChrome.rowAcross]).
  static bool _offersNew(
    BuildContext context, {
    required bool listVisible,
    required bool underList,
    required bool offersNew,
  }) =>
      offersNew &&
      (WindowChrome.rowAcross ||
          !listVisible && !underList && !KapyAiDock.isOpenBeside(context));

  /// The row's right inset: its own, and the caption buttons' room where
  /// they lie over it.
  static double _right(BuildContext context) =>
      inset + (SidePanelDock.besideOf(context) ? 0 : WindowChrome.captionWidth);

  /// What the tabs and the right end share of a row in a window [width]
  /// wide: all of it past the way back to the list and the gap between
  /// them. While a pane springs open beside the page, the row gives way
  /// once, for the width the page settles at.
  static double _shared(
    BuildContext context,
    double width, {
    required bool listVisible,
    required bool offersNew,
  }) => math.max(
    0.0,
    math.max(0.0, width - SidePanelDock.stillToGive(context)) -
        inset -
        _right(context) -
        16 -
        (listVisible ? 0 : _listButtonsWidth(offersNew: offersNew) + 8),
  );

  /// The capsule with the way to the list, and New where [offersNew].
  static double _listButtonsWidth({required bool offersNew}) =>
      12 + CapsuleButton.width + (offersNew ? CapsuleButton.width + 2 : 0);

  /// [create], unless a pane lying over the page covers where New would
  /// stand, its right edge [fromRight] short of the row's right end: New
  /// then steps aside, and the way to the list stays whole beside the pane.
  static ({String label, String tooltip, VoidCallback onPressed})?
  _newClearOfPane(
    BuildContext context,
    ({String label, String tooltip, VoidCallback onPressed})? create, {
    required double fromRight,
  }) => create != null && fromRight < SidePanelDock.coveredOf(context)
      ? null
      : create;

  /// The way to the list, and New where a pane over the page leaves it room
  /// ([_newClearOfPane]). Stepped aside, New keeps its place empty, so what
  /// follows stays where it was, under the pane, rather than move up to
  /// its edge.
  Widget _listButtonsClear(
    BuildContext context,
    ({String label, String tooltip, VoidCallback onPressed})? create, {
    required double fromRight,
  }) {
    final shown = _newClearOfPane(context, create, fromRight: fromRight);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _listButtons(context, shown),
        if (create != null && shown == null)
          SizedBox(width: CapsuleButton.width + 2),
      ],
    );
  }

  /// The [tabs] of a row whose list is sliding shut, held where the page
  /// still starts until the list's pane has gone past where they stand with
  /// the list hidden, [from] the row's left: they go back with the list
  /// rather than jump at once. Nothing once the list has settled.
  static Widget _slidingShut(
    BuildContext context, {
    required bool tabs,
    required double from,
    required Widget child,
  }) {
    final start = PageStart.of(context);
    final shift = tabs && WindowChrome.rowAcross && start > 0
        ? math.max(0.0, math.max(0.0, start - lead) + inset - from)
        : 0.0;
    // Always the same widget, so the tabs keep their state as it changes.
    return Padding(
      padding: EdgeInsets.only(left: shift),
      child: child,
    );
  }

  /// The right end once the day has moved to the row's start: the calendar
  /// and the page's [tools], each a compact button, a divider, then More,
  /// in their capsule.
  static double _rightEndBeside(int tools) =>
      2 * ChromeCapsule.side +
      (tools + 1) * (ChromeCapsule.inner + 2) +
      5 +
      CapsuleButton.width;

  /// That capsule once an update is ready and the day already leads the
  /// line: the update, [compact] tool buttons, and More, with no hairline.
  /// The hairline is the wider stage, which then does not fit, so the line
  /// takes this one and the update stays out of More.
  static double _updateBeside(int compact) =>
      2 * ChromeCapsule.side +
      CapsuleButton.width +
      (compact > 0 ? 2 : 0) +
      compact * ChromeCapsule.inner +
      math.max(0, compact - 1) * 2 +
      CapsuleButton.width;

  /// The page's day at the row's start, after the way to the list and New
  /// (Sanjay, 27 Dec): the first of its forms ([DayRest]) that, with the gap
  /// after it, fits [room]; null where none does, and it stands at the
  /// right end as before.
  ///
  /// [allowChip] false, below [_arrowsWidth], does not count the chip with
  /// no previous or next as a form that can be placed. The row split still
  /// counts it ([allowChip] true): a window that held the chip on one row
  /// does not grow a second row just because the arrows do not fit there.
  static DayRest? _dayLeads(
    BuildContext context,
    double room, {
    bool allowChip = true,
  }) {
    for (final rest in DayRest.values) {
      if (!allowChip && rest == DayRest.day && _arrowsStay(context)) continue;
      // Within half a pixel, as a page springing narrower lands on its
      // settled width a hair either side of it.
      if (DayNavigator.restWidth(context, rest) + 8 <= room + 0.5) return rest;
    }
    return null;
  }

  /// The day's form leading a row [width] wide on a computer, where it
  /// leaves the tabs their least, with the count of the [others] where they
  /// are open, or a path or crumb its least, and the right end with its
  /// [tools]. A tablet keeps its day at the right end.
  static DayRest? _dayLeadsRow(
    BuildContext context,
    double width, {
    required bool listVisible,
    required bool offersNew,
    required bool tabs,
    bool others = true,
    int tools = 2,
    bool allowChip = true,
  }) => !AppPlatform.isDesktop
      ? null
      : _dayLeads(
          context,
          _shared(
                context,
                width,
                listVisible: listVisible,
                offersNew: offersNew,
              ) -
              _rightEndBeside(tools) -
              (tabs
                  ? NoteTabRow.leastWidth(folded: false, others: others)
                  : MediaQuery.textScalerOf(context).scale(_leastCrumb)),
          allowChip: allowChip,
        );

  /// On a computer, the day's form leading a row of its own where it finds
  /// none beside the tabs or a path ([_dayLeadsRow]): they take the row
  /// under it, and the day the first form that fits beside the right end
  /// with its [tools] still in it. On a computer the day is always at the
  /// row's start (Sanjay, 28 Dec): where none fits, as in the narrowest
  /// window, it is null, and the right end, filling the row, has the day
  /// first in its capsule. A tablet keeps its day at the right end.
  static DayRest? _dayLeadsAbove(
    BuildContext context,
    double width, {
    required bool listVisible,
    required bool offersNew,
    required int tools,
  }) => !AppPlatform.isDesktop
      ? null
      // With nothing between it and the right end, the gap the tabs would
      // keep before it is the day's own. The capsule holds the calendar
      // and the tools, each a compact button, a divider, then More.
      : _dayLeads(
          context,
          _shared(
                context,
                width,
                listVisible: listVisible,
                offersNew: offersNew,
              ) +
              16 -
              _rightEndBeside(tools),
          allowChip: false,
        );

  @override
  Widget build(BuildContext context) {
    final create =
        _offersNew(
          context,
          listVisible: listVisible,
          underList: underList,
          offersNew: this.create != null,
        )
        ? this.create
        : null;
    final overList = _overList(context, listVisible: listVisible);
    if (overList == 0) return _TabsBesideDay(child: _toolbar(context, create));
    final rowHeight = AppControlMetrics.scaleBar(context, height);
    // The day stands after the way to the list and New, in the form the
    // pane's part of the row gives it once the list has settled.
    final date = this.date;
    final dayOver = date == null
        ? null
        : _dayOverList(context, offersNew: create != null);
    final pageStart = _pagePartStart(
      context,
      listVisible: listVisible,
      dated: date != null,
      offersNew: create != null,
      date: date,
    );
    // What the page's part holds is decided by its width once the list
    // has settled, so nothing steps into More or out while it slides.
    final settledBy =
        pageStart -
        _pagePartStart(
          context,
          listVisible: listVisible,
          dated: date != null,
          offersNew: create != null,
          date: date,
          settled: true,
        );
    // One row, whose empty stretches drag the window, over the list's pane
    // as well as the page; what grows open in it fades what it covers.
    // The way to the list, New and the day lie over the row across its
    // whole width, so the day open past the pane still takes its clicks.
    return _TabsBesideDay(
      child: FadesUnderCover(
        child: Stack(
          key: const ValueKey('page-toolbar'),
          children: [
            const Positioned.fill(
              child: WindowDragArea(child: SizedBox.expand()),
            ),
            Padding(
              padding: EdgeInsets.only(left: _left(context)),
              child: RowStart(
                child: Stack(
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: pageStart - _left(context),
                          height: rowHeight,
                        ),
                        Expanded(
                          child: _toolbar(
                            context,
                            null,
                            ownRow: false,
                            dayPlaced: dayOver != null,
                            settledBy: settledBy,
                          ),
                        ),
                      ],
                    ),
                    Positioned(
                      left: 0,
                      top: 0,
                      right: 0,
                      height: rowHeight,
                      child: LayoutBuilder(
                        builder: (context, box) => Row(
                          children: [
                            _listButtonsClear(
                              context,
                              create,
                              fromRight:
                                  box.maxWidth -
                                  _listButtonsWidth(offersNew: true),
                            ),
                            if (date != null && dayOver != null) ...[
                              const SizedBox(width: 8),
                              _LeadingDay(
                                rest: dayOver,
                                // A short label gives way so previous and next
                                // stay inside the pane. A chip that already
                                // fits, or that leads past the note, keeps its
                                // own width (KAP-1058).
                                maxWidth: dayOver == DayRest.short
                                    ? _dayRoomOverList(
                                        context,
                                        offersNew: create != null,
                                      )
                                    : null,
                                child: date,
                              ),
                            ],
                            const Spacer(),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolbar(
    BuildContext context,
    ({String label, String tooltip, VoidCallback onPressed})? create, {
    bool ownRow = true,
    bool dayPlaced = false,
    double settledBy = 0,
  }) {
    final tabs = this.tabs;
    final folded = RowFold.of(context);
    // Placed over the list's pane, the day is not this row's.
    final date = dayPlaced ? null : this.date;
    return LayoutBuilder(
      builder: (context, constraints) {
        // The width once the list has settled, which decides what fits.
        final settledWidth = math.max(0.0, constraints.maxWidth + settledBy);
        final tools = [calculations, assistant].nonNulls.length;
        // The day leads its own row, unless it stands at the right end of
        // the page's part of a row over the list's pane.
        final shares = ownRow && date != null
            ? _dayLeadsRow(
                context,
                constraints.maxWidth,
                listVisible: listVisible,
                offersNew: create != null,
                tabs: tabs != null,
                others: openTabs > 1,
                tools: tools,
                // Not placed as a chip below [_arrowsWidth].
                allowChip: false,
              )
            : null;
        // The chip would have led this row. Growing a second row just so
        // the arrows can lead it is the fold the window already refused:
        // the day stands in the actions' capsule, and the row stays one.
        final heldTheChip =
            shares == null &&
            ownRow &&
            date != null &&
            _arrowsStay(context) &&
            _dayLeadsRow(
                  context,
                  constraints.maxWidth,
                  listVisible: listVisible,
                  offersNew: create != null,
                  tabs: tabs != null,
                  others: openTabs > 1,
                  tools: tools,
                ) !=
                null;
        // Where it has no room beside the tabs or the path, they take the
        // row under it, and it still leads its own.
        final above =
            shares == null &&
                !heldTheChip &&
                ownRow &&
                date != null &&
                crumb == null
            ? _dayLeadsAbove(
                context,
                constraints.maxWidth,
                listVisible: listVisible,
                offersNew: create != null,
                tools: tools,
              )
            : null;
        var leads = shares ?? above;
        var leadWidth = leads == null
            ? 0.0
            : DayNavigator.restWidth(context, leads) + 8;
        final below = above != null
            ? true
            : leads != null
            ? false
            : tabs != null
            ? tabsOwnRow(
                context,
                width: settledWidth,
                listVisible: listVisible,
                underList: underList,
                offersNew: this.create != null,
                leadsDay: ownRow && date != null,
                others: openTabs > 1,
                tools: tools,
              )
            : crumb == null &&
                  pathOwnRow(
                    context,
                    width: settledWidth,
                    listVisible: listVisible,
                    underList: underList,
                    offersNew: this.create != null,
                    dated: date != null,
                    leadsDay: ownRow && date != null,
                    tools: tools,
                  );
        final rowHeight = AppControlMetrics.scaleBar(context, height);
        final width = math.max(
          0.0,
          settledWidth - SidePanelDock.stillToGive(context),
        );
        // New takes its room before the path decides what fits.
        final pathWidth =
            width -
            (create == null ? 0 : CapsuleButton.width + 2) -
            (below ? 0 : leadWidth);
        // What the right end may take: all the row past the way back to
        // the list, less the room the tabs keep at each stage, or with the
        // tabs and the way back to the list in a row of their own, all of
        // it.
        // A pane open under the row's first line, over where the way to
        // the list would lead the second, leaves them nowhere else: there
        // they keep the first line with the calculator, the calendar and
        // Kapy AI in More, rather than all of them in sight (KAP-1038).
        final secondLineCovered =
            ownRow &&
            constraints.maxWidth -
                    inset -
                    _pastPane(context) -
                    _listButtonsWidth(offersNew: true) <
                SidePanelDock.coveredUnderRowOf(context);
        final listStays =
            !listVisible &&
            (above != null ||
                _listKeepsFirstLine(
                  fits:
                      below &&
                      leads == null &&
                      actions == null &&
                      members.isEmpty &&
                      unloadedPictures == 0 &&
                      width -
                              inset -
                              _right(context) -
                              _listButtonsWidth(offersNew: create != null) -
                              8 >=
                          _pathRightEndLeast(context, dated: date != null) +
                              (secondLineCovered
                                  ? 0
                                  : [calculations, assistant].nonNulls.length *
                                        (CapsuleButton.width + 2)),
                ));
        // The list buttons have already left the first line, and the day
        // would otherwise fall into the actions' capsule and grow a second
        // row just to lose previous and next. That line holds the arrows
        // beside the tools: the day leads it, and the label gives way.
        double? leadCap;
        var dayGap = 8.0;
        var rightPad = _right(context);
        // Set once the update fits that line, so the right end is given
        // the room the row actually has, not the inset it usually keeps.
        double? updateLine;
        if (below &&
            leads == null &&
            !listStays &&
            !listVisible &&
            ownRow &&
            date != null &&
            crumb == null &&
            actions == null &&
            members.isEmpty &&
            unloadedPictures == 0 &&
            _arrowsStay(context)) {
          final clearRoom =
              width - inset - _right(context) - _rightEndBeside(tools);
          if (clearRoom + 0.5 >= _arrowsLeast + 8) {
            final clear =
                _dayLeads(context, clearRoom, allowChip: false) ??
                DayRest.short;
            final natural = DayNavigator.restWidth(context, clear) + 8;
            leads = clear;
            leadWidth = math.min(natural, clearRoom);
            if (natural > clearRoom + 0.5) leadCap = clearRoom - 8;
            final updates = this.updates;
            if (updates != null && UpdateRestartButton.ready(updates)) {
              final leftPad = ownRow ? _left(context) : inset;
              final caption = WindowChrome.captionWidth;
              final flush = caption > 0 ? caption : rightPad;
              final ordinary = width - leftPad - rightPad;
              final budget = width - leftPad - flush;
              final capsule = _updateBeside(
                tools + (calendar != null ? 1 : 0),
              );
              final dayOuter = leadWidth - dayGap;
              // The label gives way down to the arrows. Past that, the
              // empty inset before the caption buttons, then the gap, so
              // the update stays in the row without a second line.
              if (_arrowsLeast + dayGap + capsule <= ordinary + 0.5) {
                final day = math.min(dayOuter, ordinary - dayGap - capsule);
                if (day + 0.5 < dayOuter) leadCap = day;
                leadWidth = day + dayGap;
                updateLine = ordinary - leadWidth;
              } else if (dayOuter + capsule <= budget + 0.5) {
                dayGap = math.min(dayGap, budget - dayOuter - capsule);
                leadWidth = dayOuter + dayGap;
                rightPad = flush;
                updateLine = budget - leadWidth;
              } else if (_arrowsLeast + capsule <= budget + 0.5) {
                final day = math.min(
                  dayOuter,
                  math.max(_arrowsLeast, budget - dayGap - capsule),
                );
                dayGap = math.min(dayGap, budget - day - capsule);
                if (day + 0.5 < dayOuter) leadCap = day;
                leadWidth = day + dayGap;
                rightPad = flush;
                updateLine = budget - leadWidth;
              }
            }
          }
        }
        // The tabs already have their own row, and no arrowed form fits the
        // first line beside the tools. The day leads theirs where that row
        // still holds an unfolded tab, its name and ×, so previous and next
        // stay without widening that capsule into More. The label gives way
        // before the tab does.
        final listOnSecond = below && !listVisible && !listStays;
        final secondInner = math.max(
          0.0,
          constraints.maxWidth -
              (inset + (ownRow ? _pastPane(context) : 0)) -
              inset -
              (listOnSecond
                  ? _listButtonsWidth(offersNew: create != null) + 8
                  : 0),
        );
        final kept = tabs != null
            ? NoteTabRow.leastWidth(
                folded: false,
                title: NoteTabRow.minLabelWidth,
                others: openTabs > 1,
              )
            : MediaQuery.textScalerOf(context).scale(_leastCrumb);
        final dayRoom = secondInner - 8 - kept;
        final dayOnTabs =
            below &&
            leads == null &&
            date != null &&
            _arrowsStay(context) &&
            dayRoom + 0.5 >= _arrowsLeast;
        if (ownRow) {
          SidePanelDock.keepRowClear(
            context,
            below && !listVisible && !listStays && secondLineCovered
                ? rowHeight + tabsRowHeight(context)
                : 0,
          );
        }
        final trailingRoom = updateLine ??
            (below
                ? math.max(
                    0.0,
                    width -
                        inset -
                        _right(context) -
                        (listStays
                            ? _listButtonsWidth(offersNew: create != null) + 8
                            : 0) -
                        leadWidth,
                  )
                : _shared(
                    context,
                    settledWidth,
                    listVisible: listVisible,
                    offersNew: create != null,
                  ) -
                  leadWidth);
        Widget unfolds(Widget child) => MouseRegion(
          hitTestBehavior: HitTestBehavior.translucent,
          onEnter: folded ? (_) => RowFold.pointed(context) : null,
          child: child,
        );
        return SizedBox(
          key: ownRow ? const ValueKey('page-toolbar') : null,
          height: rowHeight + (below ? tabsRowHeight(context) : 0),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (ownRow)
                const Positioned.fill(
                  child: WindowDragArea(child: SizedBox.expand()),
                ),
              // What the open day navigator covers fades out beneath it;
              // over the list's pane, the whole row's cover does that.
              _FadesIf(
                fades: ownRow,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: rowHeight,
                      child: _row(
                        context,
                        width: width,
                        pathWidth: pathWidth,
                        trailingRoom: trailingRoom,
                        below: below,
                        listStays: listStays,
                        create: create,
                        newFromRight:
                            constraints.maxWidth -
                            (ownRow ? _left(context) : inset) -
                            _listButtonsWidth(offersNew: true),
                        unfolds: unfolds,
                        date: dayOnTabs ? null : date,
                        leads: leads,
                        leadCap: leadCap,
                        dayGap: dayGap,
                        rightPad: rightPad,
                        ownRow: ownRow,
                        holdDay: dayOnTabs
                            ? (stage) => _dayHeld(context, stage)
                            : null,
                      ),
                    ),
                    if (below)
                      SizedBox(
                        key: const ValueKey('page-tabs-row'),
                        height: tabsRowHeight(context),
                        // Under a row across the window, it starts past
                        // the pane, which stands under the first line only.
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: inset + (ownRow ? _pastPane(context) : 0),
                            right: inset,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // The way back to the list leads the tabs, or
                              // the path, here, so the toolbar's row keeps
                              // all its room for the right end.
                              if (!listVisible && !listStays) ...[
                                _listButtonsClear(
                                  context,
                                  create,
                                  fromRight:
                                      constraints.maxWidth -
                                      inset -
                                      (ownRow ? _pastPane(context) : 0) -
                                      _listButtonsWidth(offersNew: true),
                                ),
                                const SizedBox(width: 8),
                              ],
                              // Previous and next lead this row when the
                              // first line cannot hold them beside the tools,
                              // and this row still holds an unfolded tab.
                              if (dayOnTabs) ...[
                                _LeadingDay(
                                  rest: DayRest.short,
                                  maxWidth: dayRoom,
                                  child: date,
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: unfolds(
                                  Align(
                                    alignment: tabs == null
                                        ? Alignment.centerLeft
                                        : Alignment.topLeft,
                                    child:
                                        tabs ??
                                        SizedBox(
                                          height: ChromeCapsule.outer,
                                          child: FadesUnder(
                                            child: _pathOf(pathWidth),
                                          ),
                                        ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// The toolbar's row: the way back to the list and the tabs, unless they
  /// are [below] in a row of their own, or the page's path; and the right
  /// end.
  Widget _row(
    BuildContext context, {
    required double width,
    required double pathWidth,
    required double trailingRoom,
    required bool below,
    required bool listStays,
    required ({String label, String tooltip, VoidCallback onPressed})? create,
    required double newFromRight,
    required Widget Function(Widget child) unfolds,
    required Widget? date,
    required DayRest? leads,
    double? leadCap,
    required double dayGap,
    required double rightPad,
    required bool ownRow,
    double Function(int stage)? holdDay,
  }) {
    final crumb = this.crumb;
    final tabs = below ? null : this.tabs;
    final crumbRoom = tabs == null && crumb != null
        ? math.max(
            MediaQuery.textScalerOf(context).scale(_leastCrumb),
            switch (crumb) {
              final ToolbarCrumb measured => measured.leastWidth(context),
              _ => 0.0,
            },
          )
        : 0.0;
    final crumbShortRoom = switch (crumb) {
      final ToolbarCrumb measured when tabs == null => measured.shortestWidth(
        context,
      ),
      _ => crumbRoom,
    };
    final updates = this.updates;
    final folded = RowFold.of(context);
    final whole = _RowWhole();
    final crumbLarge = switch (crumb) {
      final ToolbarCrumb measured when tabs == null => measured.largeWidth(
        context,
      ),
      _ => null,
    };
    return Padding(
      padding: EdgeInsets.only(
        // Past the list's pane, the row starts at the page's edge.
        left: ownRow ? _left(context) : inset,
        right: rightPad,
      ),
      child: RowStart(
        child: Row(
          children: [
            if (!listVisible && (!below || listStays)) ...[
              _listButtonsClear(context, create, fromRight: newFromRight),
              const SizedBox(width: 8),
            ],
            // The day follows them, and the tabs or the path follow it.
            if (date != null && leads != null) ...[
              _LeadingDay(rest: leads, maxWidth: leadCap, child: date),
              SizedBox(width: dayGap),
            ],
            // A pointer on the left of a folded row unfolds it;
            // the day keeps it folded, to grow in its capsule.
            Expanded(
              child: _slidingShut(
                context,
                tabs: tabs != null && !below && ownRow && !listVisible,
                from:
                    _left(context) +
                    (!listVisible && (!below || listStays)
                        ? _listButtonsWidth(offersNew: create != null) + 8
                        : 0) +
                    (date is DayNavigator && leads != null
                        ? date.shownWidth(context, leads) + 8
                        : 0),
                child: unfolds(
                  Align(
                    alignment: Alignment.centerLeft,
                    // The tabs fade their capsule alone.
                    child: below
                        ? const SizedBox.shrink()
                        : tabs != null
                        ? _BesideDay(child: tabs)
                        : FadesUnder(
                            child: switch ((crumb, crumbLarge)) {
                              (final crumb?, final large?) => _CrumbRoom(
                                whole: whole,
                                large: large,
                                child: crumb,
                              ),
                              _ => crumb ?? _pathOf(pathWidth),
                            },
                          ),
                  ),
                ),
              ),
            ),
            if (!below) const SizedBox(width: 16),
            // Update coming or going looks for a stage again.
            RowEnd(
              child: ListenableBuilder(
                listenable: Listenable.merge([?updates]),
                builder: (context, _) => FirstFit(
                  maxWidth: trailingRoom,
                  stages: actionsInMore == null || onMore == null
                      ? _TrailingStage.actionsInMore.index
                      : _TrailingStage.values.length,
                  // The open day navigator hangs over the row
                  // rather than send buttons into More.
                  stagesWhileGrown: _TrailingStage.updateInMore.index + 1,
                  // The open tab keeps a whole title at first,
                  // and a short one with the count of the others
                  // while the date and the buttons give way; then
                  // the tabs fold to the open note's name and the
                  // count, and only then does the calendar.
                  reserve: (stage) {
                    final held = holdDay?.call(stage) ?? 0;
                    if (below) return held;
                    return held +
                        (tabs == null && crumb != null
                      ? stage >= _TrailingStage.crumbShort.index
                            ? crumbShortRoom
                            : crumbRoom
                      // A path gives way, its words and then its icon, before
                      // the calendar does (rc-log741 add.2).
                      : tabs == null && stage >= _TrailingStage.tabsFolded.index
                      ? 0
                      : NoteTabRow.leastWidth(
                          folded:
                              folded ||
                              stage >= _TrailingStage.tabsFolded.index,
                          title: stage == _TrailingStage.whole.index
                              ? NoteTabRow.maxLabelWidth
                              : NoteTabRow.minLabelWidth,
                          others:
                              openTabs > 1 &&
                              stage > _TrailingStage.whole.index,
                        ));
                  },
                  // The date moves into the capsule at dayInCapsule; with no
                  // date at the right end, no key moves, and a stage past it
                  // is taken in the frame it is needed.
                  group: (stage) =>
                      !folded &&
                          leads == null &&
                          date != null &&
                          stage >= _TrailingStage.dayInCapsule.index
                      ? 1
                      : 0,
                  content: (
                    folded,
                    below,
                    leads,
                    date != null,
                    openTabs > 1,
                    listVisible,
                    create == null,
                    updates != null && UpdateRestartButton.ready(updates),
                    unloadedPictures > 0,
                    members.length,
                    actions?.length,
                  ),
                  builder: (context, stage) {
                    whole.value = stage == _TrailingStage.whole.index;
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: _trailing(
                        width,
                        day: leads == null ? date : null,
                        split: RowFold.split(context),
                        folded: folded,
                        stage: _TrailingStage.values[stage],
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The page's path, in the form that suits a row [pathWidth] wide.
  Widget _pathOf(double pathWidth) => _Path(
    path: path!,
    form: pathWidth < _shortWidth
        ? _PathForm.last
        : pathWidth >= _fullWidth || path!.levels.length <= 1
        ? _PathForm.full
        : _PathForm.short,
    onOpenFolder: onOpenFolder,
  );

  /// The way back to the list, and New beside it while the list is hidden.
  Widget _listButtons(
    BuildContext context,
    ({String label, String tooltip, VoidCallback onPressed})? create,
  ) {
    final showListShortcut = this.showListShortcut;
    return FadesUnder(
      child: ChromeCapsule(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _dotted(
              context,
              CapsuleButton(
                key: const ValueKey('page-show-list'),
                tooltip: [
                  showListLabel ?? showListWords,
                  ?showListShortcut,
                ].join('  '),
                icon: KapyIcons.menuOpenRounded,
                onPressed: onShowList,
              ),
              dotKey: listNoticeWaiting
                  ? const ValueKey('page-show-list-dot')
                  : null,
            ),
            if (create != null) ...[
              const SizedBox(width: 2),
              CapsuleButton(
                key: const ValueKey('page-new'),
                tooltip: create.tooltip,
                semanticLabel: create.label,
                icon: KapyIcons.addRounded,
                prominent: true,
                onPressed: create.onPressed,
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// How wide the day would be in the trailing row at [stage], so moving it
  /// onto the tabs' row leaves More where it was.
  double _dayHeld(BuildContext context, int stage) {
    final date = this.date;
    if (date is! DayNavigator) return 0;
    if (stage < _TrailingStage.dayInCapsule.index) {
      return date.shownWidth(context, DayRest.whole) + 8;
    }
    final scale = switch (_TrailingStage.values[stage]) {
      _TrailingStage.dayAt175 => 1.75,
      _ when stage >= _TrailingStage.dayAt150.index => 1.5,
      _ => null,
    };
    return date.chipWidth(context, maxScale: scale) + 5;
  }

  /// The count of pictures that didn't load, the collaborators, giving way
  /// first, a page's own actions, the date, and the capsule of the note's
  /// actions: Update while one is ready, calculations, calendar, Kapy AI,
  /// and More behind its hairline.
  List<Widget> _trailing(
    double width, {
    required Widget? day,
    required CapsuleSplit? split,
    required bool folded,
    required _TrailingStage stage,
  }) {
    final updates = this.updates;
    final actions = this.actions;
    final onMore = this.onMore;
    final shown = day;
    // A row short of room has the day alone in the actions' capsule, as a
    // folded row does.
    final short = stage.index >= _TrailingStage.dayInCapsule.index;
    final largest = switch (stage) {
      _TrailingStage.dayAt175 => 1.75,
      _ when stage.index >= _TrailingStage.dayAt150.index => 1.5,
      _ => null,
    };
    // Held in the same place at every stage, so the day keeps its state as
    // its words step down.
    final sized = shown == null
        ? null
        : Builder(
            builder: (context) => MediaQuery.withClampedTextScaling(
              maxScaleFactor: largest ?? double.infinity,
              child: shown,
            ),
          );
    final date = sized == null || folded || !short
        ? sized
        : RowFold.asFolded(child: sized);
    folded = folded || short;
    final updateInMore =
        updates != null &&
        onMore != null &&
        stage.index >= _TrailingStage.updateInMore.index;
    final assistantInMore = onMore == null || assistant == null
        ? null
        : stage.index >= _TrailingStage.assistantInMore.index
        ? this.assistantInMore
        : null;
    final toolsInMore =
        onMore != null && stage.index >= _TrailingStage.toolsInMore.index;
    final room = switch (stage) {
      _TrailingStage.actionsShort => ActionsRoom.short,
      _TrailingStage.actionsShorter ||
      _TrailingStage.crumbShort => ActionsRoom.shorter,
      _TrailingStage.actionsLeast => ActionsRoom.least,
      _ => ActionsRoom.whole,
    };
    final calendarInMore = toolsInMore && calendar != null
        ? this.calendarInMore
        : null;
    final buttons = [
      if (updates != null &&
          !updateInMore &&
          UpdateRestartButton.ready(updates))
        UpdateRestartButton(updates: updates),
      if (!toolsInMore || !calculationsInMore) ?calculations,
      if (calendarInMore == null) ?calendar,
      if (assistantInMore == null) ?assistant,
    ];
    final tools = [?calendarInMore, ?assistantInMore];
    final actionsInMore = stage == _TrailingStage.actionsInMore
        ? this.actionsInMore
        : null;
    return [
      if (unloadedPictures > 0)
        FadesUnder(
          child: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: UnloadedPicturesStatus(
              count: unloadedPictures,
              onPressed: onShowUnloadedPicture,
            ),
          ),
        ),
      if (actions == null && members.any((m) => m.userId != currentUserId))
        // Not flexible: a flexible slot would split the free room with the
        // path and leave the actions short of the row's end.
        FadesUnder(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width / 3),
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: MemberAvatars(
                members: members,
                present: present,
                currentUserId: currentUserId,
                onPressed: onShare,
              ),
            ),
          ),
        ),
      if (actionsInMore == null)
        for (final action in actions ?? const <Widget>[]) ...[
          FadesUnder(
            child: ToolbarActionsRoom(room: room, child: action),
          ),
          const SizedBox(width: 8),
        ],
      if (!folded) ?date,
      if (buttons.isNotEmpty || onMore != null || (folded && date != null)) ...[
        if (date != null && !folded) const SizedBox(width: 8),
        HoldsShutWidth(
          child: ChromeCapsule(
            key: const ValueKey('page-actions'),
            shares: split,
            // The day in it, short of room before it as it opens, takes the
            // whole capsule; the rest steps out beneath it (rc-log741 add.5).
            child: GivesCapsule(
              builder: (context, taken) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (folded && date != null) ...[
                    date,
                    if (buttons.isNotEmpty || onMore != null)
                      StepsOut(out: taken, child: const CapsuleDivider()),
                  ],
                  for (final (index, button) in buttons.indexed) ...[
                    if (index > 0) const SizedBox(width: 2),
                    StepsOut(out: taken, child: button),
                  ],
                  if (onMore != null) ...[
                    if (buttons.isNotEmpty && !folded) const CapsuleDivider(),
                    StepsOut(
                      out: taken,
                      child: updateInMore
                          ? ListenableBuilder(
                              listenable: updates,
                              builder: (context, _) => _more(
                                onMore,
                                update: UpdateRestartButton.ready(updates)
                                    ? updates
                                    : null,
                                tools: tools,
                                lines: actionsInMore,
                              ),
                            )
                          : _more(onMore, tools: tools, lines: actionsInMore),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    ];
  }

  /// More, with a dot while [update] waits at the top of its menu, and
  /// the capsule's buttons moved into it as [tools], its next lines, after
  /// the page's own actions as [lines] where they moved there.
  Widget _more(
    void Function(String value, MenuSpot at) onMore, {
    UpdateChecker? update,
    List<KapyMenuAction Function()> tools = const [],
    List<List<KapyMenuAction>> Function()? lines,
  }) => Builder(
    builder: (buttonContext) {
      final button = CapsuleButton(
        key: const ValueKey('page-more'),
        tooltip: 'More',
        semanticLabel: update == null ? null : 'More, update ready',
        icon: KapyIcons.moreVerticalRounded,
        onPressed:
            moreActions.isEmpty &&
                update == null &&
                tools.isEmpty &&
                lines == null
            ? null
            : () => _showMore(
                buttonContext,
                onMore,
                update: update,
                tools: [for (final tool in tools) tool()],
                lines: [
                  for (final group in lines?.call() ?? const [])
                    if (group.isNotEmpty) group,
                ],
              ),
      );
      return _dotted(
        buttonContext,
        button,
        dotKey: update == null ? null : const ValueKey('page-more-update-dot'),
      );
    },
  );

  /// A capsule [button] with the accent dot at its top right while something
  /// waits behind it: an update in More, or a notice in the hidden list.
  static Widget _dotted(
    BuildContext context,
    Widget button, {
    required Key? dotKey,
  }) {
    if (dotKey == null) return button;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        button,
        Positioned(
          key: dotKey,
          top: 5,
          right: 6,
          child: IgnorePointer(
            child: Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: context.palette.accent,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Opens under More, its right edge on the button's. A choice that opens
  /// a list of its own opens it there too. With [update], "Update and
  /// restart" leads it, then the page's own actions in their groups of
  /// [lines], then any of the capsule's buttons in [tools].
  void _showMore(
    BuildContext context,
    void Function(String value, MenuSpot at) onMore, {
    UpdateChecker? update,
    List<KapyMenuAction> tools = const [],
    List<List<KapyMenuAction>> lines = const [],
  }) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final at = box.localToGlobal(Offset(box.size.width, box.size.height + 8));
    var spot = spotAt(at);
    PopupMenuItem<String> line(KapyMenuAction action) => PopupMenuItem(
      key: ValueKey('page-more-${action.value}'),
      value: action.value,
      enabled: action.enabled,
      // A touch screen gives each action a 44 pt target.
      height: AppControlMetrics.menuRow(touch: 44),
      child: KapyMenuActionRow(action, touch: false),
    );
    final rest = [...tools, ...moreActions];
    unawaited(
      showKapyContextMenu<String>(
        context: context,
        globalPosition: at,
        onClosed: (placed) => spot = placed,
        submenus: submenusOf(moreActions),
        onSubmenu: onSubmenu,
        items: [
          if (update != null)
            PopupMenuItem(
              key: const ValueKey('page-more-update'),
              value: _updateValue,
              height: AppControlMetrics.menuRow(touch: 44),
              child: const KapyMenuActionRow(
                KapyMenuAction(
                  value: _updateValue,
                  label: 'Update and restart',
                  icon: KapyIcons.downloadRounded,
                ),
                touch: false,
              ),
            ),
          for (final (index, group) in lines.indexed) ...[
            for (final action in group) line(action),
            if (index < lines.length - 1 || rest.isNotEmpty)
              const PopupMenuDivider(height: 9),
          ],
          for (final action in rest) line(action),
        ],
      ).then((choice) {
        if (choice == null) return;
        if (choice != _updateValue) return onMore(choice, spot);
        if (update != null && context.mounted) {
          unawaited(UpdateRestartButton.install(context, update));
        }
      }),
    );
  }
}

/// A note's folders in a light line above its title, outermost first, on a
/// page whose top left has its days: "Work › Clients › Acme". They open as
/// the path's do, and a deep one folds its middle into "…".
class NotePathLine extends StatelessWidget {
  const NotePathLine({super.key, required this.folders, this.onOpenFolder});

  final List<PagePlace> folders;
  final void Function(String folderId, {required bool behind})? onOpenFolder;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: EditorMetrics.pathRow,
    child: _Path(
      path: PagePath(icon: KapyIcons.folderOutlined, root: '', levels: folders),
      form: _PathForm.line,
      onOpenFolder: onOpenFolder,
    ),
  );
}

/// How much of the path shows: in the bar, as much as the page's width
/// leaves room for, and above a note's title, its folders.
enum _PathForm {
  /// The root and the last two levels, with anything between folded.
  full,

  /// The root's icon, everything but the last level folded, then the last.
  short,

  /// The last level alone, after its icon.
  last,

  /// The folders alone, quiet and with no icon, in the line above a note's
  /// title: up to three, or the first and the last two with those between
  /// folded.
  line,
}

/// The page's path, on one line that never wraps: in the bar the root's icon
/// and name, then each level after a chevron, and above a note's title its
/// folders alone. Folders open from it.
class _Path extends StatefulWidget {
  const _Path({required this.path, required this.form, this.onOpenFolder});

  final PagePath path;
  final _PathForm form;
  final void Function(String folderId, {required bool behind})? onOpenFolder;

  @override
  State<_Path> createState() => _PathState();
}

class _PathState extends State<_Path> {
  /// Whether the folded levels' menu is open, which turns "…" tonal.
  bool _folding = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final path = widget.path;
    final levels = path.levels;
    final form = widget.form;
    final light = form == _PathForm.line;
    final keyName = light ? 'note-path' : 'page-path';
    final cap = form == _PathForm.full || light ? 200.0 : 160.0;
    // In the bar the levels before the page are 12 / 16 in the tertiary
    // grey and the page 13 / 18 in the primary (1UHJ-0, D4). Above a note's
    // title the folders are 12 / 14 in the secondary grey beside a pointer
    // (E7) and 13 / 16 in the tertiary on a phone (N10).
    final pointer = AppPlatform.hasPointer;
    final above = !light
        ? _chrome(12, 16, FontWeight.w400, palette.textTertiary)
        : pointer
        ? _chrome(12, 14, FontWeight.w400, palette.textSecondary)
        : _chrome(13, 16, FontWeight.w400, palette.textTertiary);
    final here = _chrome(13, 18, FontWeight.w400, palette.textPrimary);
    final last = levels.lastOrNull;
    final base = DefaultTextStyle.of(context).style;
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    );
    var long = false;
    var fixed = 20.0;
    var line = 0.0;

    Widget icon(KapyIconData data) =>
        KapyIcon(data, size: 14, color: palette.textTertiary);
    Widget chevron() {
      fixed += 24;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: KapyIcon(
          KapyIcons.chevronRightRounded,
          size: light && pointer ? 11 : 12,
          color: light && pointer ? palette.textDivider : palette.textTertiary,
        ),
      );
    }

    // Each name's share of a tight line is its width, so the line shrinks
    // evenly and a short name is never cut to make room for a long one.
    Widget level(String name, TextStyle style, [String? folderId]) {
      painter
        ..text = TextSpan(text: name, style: base.merge(style))
        ..layout();
      long |= painter.width > cap;
      final width = math.min(painter.width, cap);
      line += width;
      return Flexible(
        flex: math.max(1, width.ceil()),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: cap),
          child: _Level(
            name: name,
            style: style,
            folderId: folderId,
            keyName: keyName,
            onOpen: widget.onOpenFolder,
          ),
        ),
      );
    }

    Widget fold(Iterable<PagePlace> hidden) {
      fixed += 24;
      return _fold(hidden.toList(), keyName: keyName, light: light);
    }

    final children = switch (form) {
      _PathForm.last => [
        icon(last?.folderId == null ? path.icon : KapyIcons.folderOutlined),
        const SizedBox(width: 6),
        if (last != null)
          level(last.name, here, last.folderId)
        else
          level(path.root, here),
      ],
      _PathForm.short => [
        icon(path.icon),
        const SizedBox(width: 6),
        if (levels.length > 1) ...[
          fold(levels.take(levels.length - 1)),
          chevron(),
        ],
        if (last != null)
          level(last.name, here, last.folderId)
        else
          level(path.root, here),
      ],
      _PathForm.full => [
        icon(path.icon),
        const SizedBox(width: 6),
        level(path.root, levels.isEmpty ? here : above),
        if (levels.length > 2) ...[
          chevron(),
          fold(levels.take(levels.length - 2)),
        ],
        for (final place in levels.skip(math.max(0, levels.length - 2))) ...[
          chevron(),
          level(place.name, place == last ? here : above, place.folderId),
        ],
      ],
      _PathForm.line => [
        for (final (index, place) in levels.indexed)
          if (levels.length <= 3 || index == 0) ...[
            if (index > 0) chevron(),
            level(place.name, above, place.folderId),
          ] else if (index >= levels.length - 2) ...[
            if (index == levels.length - 2) ...[
              chevron(),
              fold(levels.sublist(1, index)),
            ],
            chevron(),
            level(place.name, above, place.folderId),
          ],
      ],
    };
    painter.dispose();
    final row = Row(
      key: ValueKey(keyName),
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
    final hidden =
        long ||
        levels.length >
            switch (form) {
              _PathForm.full => 2,
              _PathForm.line => 3,
              _ => 0,
            };
    final spoken = light
        ? [for (final level in levels) level.name].join(' › ')
        : path.spoken;
    // The last level alone is whole or not there: short of room for its
    // name it is its icon alone, and short of that nothing (rc-log741
    // add.4). Longer paths, too narrow to read even one name, step aside
    // rather than overflow.
    if (form == _PathForm.last) {
      final alone = Tooltip(
        message: spoken,
        child: Semantics(
          label: spoken,
          child: KeyedSubtree(
            key: ValueKey('$keyName-icon'),
            child: icon(
              last?.folderId == null ? path.icon : KapyIcons.folderOutlined,
            ),
          ),
        ),
      );
      return LayoutBuilder(
        builder: (context, constraints) => fixed + line <= constraints.maxWidth
            ? (hidden ? Tooltip(message: spoken, child: row) : row)
            : constraints.maxWidth >= 14
            ? alone
            : const SizedBox.shrink(),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth < fixed + 24
          ? const SizedBox.shrink()
          : hidden || fixed + line > constraints.maxWidth
          ? Tooltip(message: spoken, child: row)
          : row,
    );
  }

  /// "…" for the levels the path leaves out, opening them as a menu; in the
  /// light line, as tall as the line.
  Widget _fold(
    List<PagePlace> hidden, {
    required String keyName,
    required bool light,
  }) {
    final palette = context.palette;
    final height = light ? 16.0 : 24.0;
    return Builder(
      builder: (buttonContext) => TextButton(
        key: ValueKey('$keyName-fold'),
        onPressed: () => _showFold(buttonContext, hidden, keyName: keyName),
        style: TextButton.styleFrom(
          minimumSize: Size(0, height),
          fixedSize: Size.fromHeight(height),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
          backgroundColor: _folding
              ? palette.tonalBackground
              : palette.controlBackground,
          foregroundColor: _folding
              ? palette.tonalForeground
              : palette.textSecondary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: _folding
                ? BorderSide.none
                : BorderSide(color: palette.controlBorder),
          ),
          textStyle: light
              ? _chrome(12, 16, FontWeight.w400, palette.textSecondary)
              : _chrome(13, 16, FontWeight.w400, palette.textSecondary),
        ),
        child: const Text('…', semanticsLabel: 'Notebooks in between'),
      ),
    );
  }

  /// Lists [hidden] 8 under "…", each a level further in, and opens the one
  /// picked as a click on the path would.
  Future<void> _showFold(
    BuildContext context,
    List<PagePlace> hidden, {
    required String keyName,
  }) async {
    final box = context.findRenderObject() as RenderBox?;
    final onOpen = widget.onOpenFolder;
    if (box == null || onOpen == null) return;
    final palette = context.palette;
    setState(() => _folding = true);
    final choice = await showKapyContextMenu<String>(
      context: context,
      globalPosition: box.localToGlobal(Offset(0, box.size.height + 8)),
      items: [
        for (final (depth, place) in hidden.indexed)
          if (place.folderId case final folderId?)
            PopupMenuItem(
              key: ValueKey('$keyName-$folderId'),
              value: folderId,
              height: AppControlMetrics.menuRow(touch: 32),
              child: Padding(
                padding: EdgeInsets.only(left: 12.0 * depth),
                child: Row(
                  children: [
                    KapyIcon(
                      KapyIcons.folderOutlined,
                      size: 16,
                      color: palette.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        place.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _chrome(
                          13,
                          16,
                          FontWeight.w400,
                          palette.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
    if (!mounted) return;
    setState(() => _folding = false);
    if (choice != null) onOpen(choice, behind: clickOpensTabBehind());
  }
}

/// One name on the path. A folder's opens it: in this tab on a click, or in
/// a tab behind on ⌘-click (Ctrl-click elsewhere) or a middle click.
class _Level extends StatelessWidget {
  const _Level({
    required this.name,
    required this.style,
    required this.keyName,
    this.folderId,
    this.onOpen,
  });

  final String name;
  final TextStyle style;

  /// What the path's keys start with: page-path in the bar, note-path in
  /// the line above a note's title.
  final String keyName;
  final String? folderId;
  final void Function(String folderId, {required bool behind})? onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final folderId = this.folderId;
    final onOpen = this.onOpen;
    if (folderId == null || onOpen == null) return text;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Listener(
        onPointerDown: (event) {
          if (event.buttons == kMiddleMouseButton) {
            onOpen(folderId, behind: true);
          }
        },
        child: GestureDetector(
          key: ValueKey('$keyName-open-$folderId'),
          behavior: HitTestBehavior.opaque,
          onTap: () => onOpen(folderId, behind: clickOpensTabBehind()),
          child: Semantics(button: true, child: text),
        ),
      ),
    );
  }
}

/// Back to the list a page came from: "← Tasks" on iOS, and on Android
/// Material's arrow alone, as the system back gesture names nothing either.
class PageBackButton extends StatelessWidget {
  const PageBackButton({super.key, required this.to, required this.onPressed});

  final String to;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (AppPlatform.isAndroid) {
      return IconButton(
        key: const ValueKey('page-back'),
        tooltip: 'Back',
        onPressed: onPressed,
        color: palette.textPrimary,
        icon: KapyIcon(KapyIcons.arrowBackRounded, size: 18),
      );
    }
    return Semantics(
      button: true,
      label: 'Back to $to',
      excludeSemantics: true,
      onTap: onPressed,
      child: TextButton(
        key: const ValueKey('page-back'),
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.only(right: 8),
          foregroundColor: palette.textPrimary,
          splashFactory: NoSplash.splashFactory,
          overlayColor: Colors.transparent,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            KapyIcon(
              KapyIcons.arrowBackRounded,
              size: 18,
              color: palette.textPrimary,
            ),
            const SizedBox(width: 8),
            Text(
              to,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppTypeScale.body,
                fontWeight: AppWeight.font(AppWeight.regular),
                fontVariations: AppWeight.wght(AppWeight.regular),
                color: palette.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// How much of the page's top lies under the toolbar row. A page that
/// scrolls, such as a note, starts its words below it and slides under the
/// row's soft edge; anything else stands below it with [below].
///
/// While Focus mode has put the row away, nothing lies under it: a note
/// starts at its own margin from the window's top and its lines fade out
/// at that edge instead ([focus], [TopEdge]).
class RowInset extends InheritedWidget {
  const RowInset({
    super.key,
    required this.top,
    this.focus = false,
    required super.child,
  });

  final double top;

  /// Whether Focus mode has put the row away from over the page.
  final bool focus;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RowInset>()?.top ?? 0;

  /// Whether Focus mode has put away the row over the page in [context].
  static bool focusOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RowInset>()?.focus ?? false;

  /// [child] under the [toolbar], which covers as much of its top as the
  /// toolbar takes there: its row, and the tabs' own where they take one.
  /// While Focus mode has put the row away ([focus]), none of it.
  static Widget under(
    ToolbarLayout? toolbar, {
    bool focus = false,
    required Widget child,
  }) => toolbar == null || focus
      ? RowInset(top: 0, focus: focus && toolbar != null, child: child)
      : LayoutBuilder(
          builder: (context, box) => RowInset(
            top:
                PageToolbar.extentOf(
                  context,
                  width: box.maxWidth,
                  toolbar: toolbar,
                ) +
                RowRoomBelow.of(context),
            child: child,
          ),
        );

  /// [child] held below the row, for a page that does not scroll under it.
  static Widget below(BuildContext context, Widget child) {
    final top = of(context);
    if (top == 0) return child;
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: RowInset(top: 0, child: child),
    );
  }

  @override
  bool updateShouldNotify(RowInset oldWidget) =>
      top != oldWidget.top || focus != oldWidget.focus;
}

/// The [room] that what stands under the row takes, which [RowInset.under]
/// leaves the page below the row too: the recording at the top of the page.
class RowRoomBelow extends InheritedWidget {
  const RowRoomBelow({super.key, required this.room, required super.child});

  final double room;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RowRoomBelow>()?.room ?? 0;

  @override
  bool updateShouldNotify(RowRoomBelow oldWidget) => room != oldWidget.room;
}

/// The page's colour, solid from the top for [solid] of its height, then
/// fading to nothing at its foot: what a scrolling page's lines fade out
/// under at its top edge.
BoxDecoration _topFade(Color paper, {double solid = RowEdge.solid}) =>
    BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: [0, solid, 1],
        colors: [paper, paper, paper.withMultipliedAlpha(0)],
      ),
    );

/// The page's soft edge under the toolbar row, which a note slides under as
/// it scrolls (Liquid Glass's scroll edge): the page's colour, solid behind
/// the top of the row, then fading to nothing where a note's words start at
/// rest, so nothing is cut off flat and what passes under the row's glass is
/// faint. It covers the page only, never the pane beside it, and draws the
/// same on glass and on the solid looks.
class RowEdge extends StatelessWidget {
  const RowEdge({super.key, required this.toolbar});

  /// What the toolbar over it holds: the edge reaches under the tabs' own
  /// row too, where they take one, and under the recording at the top of
  /// the page ([RowRoomBelow]).
  final ToolbarLayout toolbar;

  /// Below the row, where a note's first words stand at rest and the edge
  /// has faded out.
  static const double gap = 12;

  /// How much of the edge, from the top, is the page's colour at full
  /// strength.
  static const double solid = 0.3;

  @override
  Widget build(BuildContext context) {
    final paper = context.palette.paperColor;
    final room = RowRoomBelow.of(context);
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) {
          final row = PageToolbar.extentOf(
            context,
            width: box.maxWidth,
            toolbar: toolbar,
          );
          return Container(
            margin: EdgeInsets.only(left: PageStart.of(context)),
            height: row + room + gap,
            // Solid behind the recording, whose chips are no glass.
            decoration: _topFade(
              paper,
              solid: room == 0 ? solid : (row + room) / (row + room + gap),
            ),
          );
        },
      ),
    );
  }
}

/// A note's soft edge at the window's top while Focus mode has put the row
/// away: [height] tall, down to where its first words, the path or the
/// title, stand at rest, in the page's [color]. Its lines fade out under it
/// as they scroll off, as they do under the row's [RowEdge], so none is cut
/// off flat at the window's edge.
class TopEdge extends StatelessWidget {
  const TopEdge({super.key, required this.height, required this.color});

  final double height;
  final Color color;

  /// Between the window's top and where a note's head room starts
  /// ([EditorMetrics.headRoom]), as the row's foot is when the row is
  /// there: room for the window's own buttons, which come back with it.
  static const double windowEdge = 28;

  /// How much of the edge, from the top, is the page's colour at full
  /// strength: the window's edge itself, where a line is all but gone.
  static const double solid = 0.25;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      key: const ValueKey('top-edge'),
      height: height,
      decoration: _topFade(color, solid: solid),
    ),
  );
}

/// How far the right end of the row has given way, in the order it does:
/// the open tab shortens (the room [FirstFit] keeps for it), the date folds
/// into the actions' capsule, Update moves into More, then Kapy AI; the
/// tabs fold to the open note's name and the count, then the calculations
/// switch and the calendar move into More, and last of all a page's own
/// actions say less, then less again, and the crumb before them takes its
/// shortest form, then they say the least.
enum _TrailingStage {
  whole,
  tabShort,
  dayInCapsule,
  updateInMore,
  assistantInMore,
  tabsFolded,

  /// The day's words drawn no larger than 1.75×, then 1.5×, the reader's
  /// text size, before the calendar's button gives way (rc-log741 add.4).
  dayAt175,
  dayAt150,
  toolsInMore,
  actionsShort,
  actionsShorter,

  /// A [ToolbarCrumb] in its shortest form, as Tasks' Today without its
  /// date, so its actions keep their count (rc-log741 add.8).
  crumbShort,
  actionsLeast,

  /// The page's own actions as lines of More, where even their least
  /// leaves the page's name no room.
  actionsInMore,
}

/// Whether the row's right end, laid out before the row's start, stands in
/// its whole form.
class _RowWhole {
  bool value = true;
}

/// A [ToolbarCrumb]'s room: all the row leaves while its right end stands
/// whole, and otherwise less than its large form takes, so it steps down
/// once as the row narrows and stays down while the right end gives way.
class _CrumbRoom extends SingleChildRenderObjectWidget {
  const _CrumbRoom({
    required this.whole,
    required this.large,
    required super.child,
  });

  final _RowWhole whole;
  final double large;

  @override
  _RenderCrumbRoom createRenderObject(BuildContext context) =>
      _RenderCrumbRoom(whole, large);

  @override
  void updateRenderObject(BuildContext context, _RenderCrumbRoom renderObject) {
    renderObject
      ..whole = whole
      ..large = large;
  }
}

class _RenderCrumbRoom extends RenderProxyBox {
  _RenderCrumbRoom(this._whole, this._large);

  _RowWhole _whole;
  set whole(_RowWhole value) {
    if (identical(value, _whole)) return;
    _whole = value;
    markNeedsLayout();
  }

  double _large;
  set large(double value) {
    if (value == _large) return;
    _large = value;
    markNeedsLayout();
  }

  BoxConstraints _room(BoxConstraints constraints) => _whole.value
      ? constraints
      : constraints.copyWith(
          maxWidth: math.max(
            constraints.minWidth,
            math.min(constraints.maxWidth, _large - 1),
          ),
        );

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      child?.getDryLayout(_room(constraints)) ?? constraints.smallest;

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(_room(constraints), parentUsesSize: true);
    size = constraints.constrain(child.size);
  }
}

/// The page's day leading the row in [rest] form ([DayLeads]). Coming from
/// the row's right end, where the actions' row builds as it is laid out,
/// it holds its place empty for a frame while that lets the day go, so the
/// two never hold it at once. From another leading place the row has just
/// let go of, as the list opens or shuts, it takes the day at once.
class _LeadingDay extends StatefulWidget {
  const _LeadingDay({required this.rest, this.maxWidth, required this.child});

  final DayRest rest;

  /// The most the day's capsule may take. The label gives way past it.
  final double? maxWidth;
  final Widget child;

  @override
  State<_LeadingDay> createState() => _LeadingDayState();
}

class _LeadingDayState extends State<_LeadingDay> {
  /// Which leading place holds each day now.
  static final _holders = <GlobalKey, _LeadingDayState>{};

  bool _waiting = false;

  /// Whether the row has let this place go, this frame.
  bool _away = false;

  /// The day's element as this last held it.
  BuildContext? _held;

  @override
  void activate() {
    super.activate();
    _away = false;
  }

  @override
  void deactivate() {
    _away = true;
    super.deactivate();
  }

  @override
  void dispose() {
    _holders.removeWhere((_, holder) => holder == this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final key = widget.child.key;
    final held = key is GlobalKey ? key.currentContext : null;
    final holder = key is GlobalKey ? _holders[key] : null;
    final letGo = holder != null && holder != this && holder._away;
    if (held != null && held != _held && !letGo) {
      if (!_waiting) {
        _waiting = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _waiting = false);
        });
      }
      return SizedBox(
        width: math.min(
          DayNavigator.restWidth(context, widget.rest),
          widget.maxWidth ?? double.infinity,
        ),
        height: ChromeCapsule.outer,
      );
    }
    if (key is GlobalKey) {
      _holders[key] = this;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _held = key.currentContext;
      });
    }
    return DayLeads(
      rest: widget.rest,
      maxWidth: widget.maxWidth,
      child: widget.child,
    );
  }
}

/// [child] in a [FadesUnderCover] of its own where it [fades].
class _FadesIf extends StatelessWidget {
  const _FadesIf({required this.fades, required this.child});

  final bool fades;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      fades ? FadesUnderCover(child: child) : child;
}

/// How much a page's own [PageToolbar.actions] may say: all of it, a
/// shorter form, a shorter one still, or the least, as the row runs out of
/// room.
enum ActionsRoom { whole, short, shorter, least }

/// The room [PageToolbar] gives each of a page's own actions.
class ToolbarActionsRoom extends InheritedWidget {
  const ToolbarActionsRoom({
    super.key,
    required this.room,
    required super.child,
  });

  final ActionsRoom room;

  /// All of it outside a toolbar.
  static ActionsRoom of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ToolbarActionsRoom>()?.room ??
      ActionsRoom.whole;

  @override
  bool updateShouldNotify(ToolbarActionsRoom oldWidget) =>
      room != oldWidget.room;
}

/// Tells the tabs where the day at the row's start covers while it is open
/// ([_BesideDay]).
class _TabsBesideDay extends StatefulWidget {
  const _TabsBesideDay({required this.child});

  final Widget child;

  @override
  State<_TabsBesideDay> createState() => _TabsBesideDayState();
}

class _TabsBesideDayState extends State<_TabsBesideDay> {
  RenderObject? Function()? _cover;

  @override
  Widget build(BuildContext context) => NotificationListener<GrowsOpen>(
    onNotification: (note) {
      if (note.rightwards) {
        final cover = note.open ? note.cover : null;
        if (cover != _cover) setState(() => _cover = cover);
      }
      return false;
    },
    child: _DayCover(cover: _cover, child: widget.child),
  );
}

class _DayCover extends InheritedWidget {
  const _DayCover({required this.cover, required super.child});

  final RenderObject? Function()? cover;

  static RenderObject? Function()? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DayCover>()?.cover;

  @override
  bool updateShouldNotify(_DayCover oldWidget) => cover != oldWidget.cover;
}

/// The tabs, which, while the day at the row's start is open over them,
/// fold to the open note's chip ("Lisbon trip budget 2 ⌄") and stand the
/// row's gap past it, so they stay where they were and one click away
/// rather than fade beneath it (Tab bars: never hide the tab bar). Where
/// even the chip has no room before the row's right end, they fade as
/// before.
class _BesideDay extends StatefulWidget {
  const _BesideDay({required this.child});

  final Widget child;

  /// The row's gap between capsules.
  static const double gap = 8;

  @override
  State<_BesideDay> createState() => _BesideDayState();
}

class _BesideDayState extends State<_BesideDay> {
  RenderObject? Function()? _cover;

  /// How far right they stand, once measured, and whether they fit there.
  double? _shift;
  bool _fits = false;
  bool _watching = false;

  static Rect? _rect(RenderObject? box) =>
      box is RenderBox && box.attached && box.hasSize
      ? MatrixUtils.transformRect(
          box.getTransformTo(null),
          Offset.zero & box.size,
        )
      : null;

  void _measure() {
    final cover = GrowsOpen.shown(_cover?.call());
    final mine = _rect(context.findRenderObject());
    final room = _rect(
      context.findAncestorRenderObjectOfType<RenderPositionedBox>(),
    );
    if (cover == null || mine == null || room == null) return;
    final beside = cover.top < mine.bottom && mine.top < cover.bottom;
    final shift = beside
        ? math.max(0.0, cover.right + _BesideDay.gap - mine.left)
        : 0.0;
    // The folded chip whole, its title given way: any less and its count
    // and ⌄ are cut.
    final fits = mine.left + shift + NoteTabRow.foldedMinWidth <= room.right;
    if (shift != _shift || fits != _fits) {
      setState(() {
        _shift = shift;
        _fits = fits;
      });
    }
  }

  void _watch() {
    if (_watching) return;
    _watching = true;
    void frame(Duration _) {
      if (!mounted || _cover == null) {
        _watching = false;
        return;
      }
      _measure();
      SchedulerBinding.instance.addPostFrameCallback(frame);
    }

    SchedulerBinding.instance.addPostFrameCallback(frame);
  }

  /// Holds the keyboard's place while it is in the folded chip, which goes
  /// as the day shuts.
  final _focus = FocusNode(skipTraversal: true, canRequestFocus: false);

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wasFolded = _cover != null;
    _cover = _DayCover.of(context);
    final folded = _cover != null;
    if (folded) {
      _watch();
    } else {
      _shift = null;
      _fits = false;
      // Tab from the open day into the chip shuts the day: the keyboard
      // goes on to the open tab rather than back to the day.
      if (wasFolded && _focus.hasFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _focus.traversalDescendants.firstOrNull?.requestFocus();
        });
      }
    }
    final hidden = folded && !(_shift != null && _fits);
    // One shape open or shut, so the tabs keep their state.
    return IgnorePointer(
      ignoring: hidden,
      child: ExcludeSemantics(
        excluding: hidden,
        child: Opacity(
          opacity: hidden ? 0 : 1,
          // Hidden, they keep their place, so nothing squeezes the chip.
          child: Padding(
            padding: EdgeInsets.only(left: hidden ? 0 : _shift ?? 0),
            child: Focus(
              focusNode: _focus,
              child: RowFold.asFolded(
                folded: folded || RowFold.of(context),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Marks a row that starts at the window's own left edge, as a page's row
/// across the window does ([PageToolbar]).
class RowAtWindowEdge extends InheritedWidget {
  const RowAtWindowEdge({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RowAtWindowEdge>() != null;

  @override
  bool updateShouldNotify(RowAtWindowEdge oldWidget) => false;
}
