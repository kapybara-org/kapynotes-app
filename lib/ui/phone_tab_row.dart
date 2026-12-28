import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../data/note.dart';
import 'compact_icon_button.dart';
import 'context_menu.dart';
import 'sidebar_timestamp.dart';
import 'touch_sheet.dart';

/// The open notes as tabs under a phone note's header: a row that glides
/// sideways and keeps the open tab in view, with a fade at an end that has
/// more tabs past it, the count of the tabs once they don't all fit, which
/// lists them all, and + at the end, which never scrolls away. The open tab
/// is underlined and carries the × that closes it.
///
/// A hold lifts a tab. Let go and it offers Keep tab on every day, or Keep
/// tab on this day only on a pinned one, and Close tab; slide instead and the tab follows the finger
/// while the others make room, and near either end the row glides on by
/// itself. Pinned tabs come first, each with a small pin, and a drag keeps a
/// tab among its kind.
class PhoneTabRow extends StatefulWidget {
  const PhoneTabRow({
    super.key,
    required this.notes,
    required this.pinned,
    this.listedUnder = const {},
    required this.open,
    required this.onOpen,
    required this.onClose,
    required this.onNew,
    required this.onList,
    required this.onPin,
    required this.onMove,
    required this.onMenu,
  });

  /// The open notes in the order their tabs show, the first [pinned] of them
  /// pinned.
  final List<Note> notes;
  final int pinned;

  /// Where the list shows each tab's note, by note id, where that isn't
  /// under the day the tabs are on, named muted after its title: "Fri 4" or
  /// "Pinned".
  final Map<String, String> listedUnder;

  /// The note open on the page, whose tab is underlined.
  final String? open;

  final ValueChanged<String> onOpen;

  /// The × on the open tab, and Close tab.
  final ValueChanged<String> onClose;

  /// + : a new note in a new tab.
  final VoidCallback onNew;

  /// The count: every tab, in a list.
  final VoidCallback onList;

  /// Keep tab on every day, or with [pin] false Keep tab on this day only.
  final void Function(String noteId, {required bool pin}) onPin;

  /// A tab let go of [to] places from the front.
  final void Function(String noteId, int to) onMove;

  /// A tab held and let go in place: the note's own menu at [at], with the
  /// tab's own lines in [own] under it, keyed by [ownKey]. Answers which of
  /// [own] was picked.
  final Future<String?> Function(
    BuildContext context,
    Note note,
    Offset at,
    List<List<KapyMenuAction>> own,
    String Function(String value) ownKey,
  )
  onMenu;

  /// The row's height, every tab's height to press.
  static const double height = 44;

  @override
  State<PhoneTabRow> createState() => _PhoneTabRowState();
}

/// A tab held and slid along the row: its note, the finger along the row,
/// where on the tab the finger holds it, and the place among the other tabs
/// it goes to if let go now.
typedef _Drag = ({String id, double finger, double grab, int to});

class _PhoneTabRowState extends State<PhoneTabRow>
    with SingleTickerProviderStateMixin {
  /// The room before the first tab and after the last, between two tabs, a
  /// fade at either end, and the widest a title runs before it is cut short.
  static const double _start = 20;
  static const double _end = 16;
  static const double _gap = 18;
  static const double _fade = 44;
  static const double _titleMax = 180;

  /// The open tab's ×: its target, and the room between it and the title.
  static const double _closeExtent = 24;
  static const double _closeGap = 2;

  /// How far a held finger moves before the tab follows it.
  static const double _slop = 8;

  /// The fastest the row glides under a dragged tab, a frame at a time.
  static const double _glideMax = 8;

  final _scroll = ScrollController();
  final _area = GlobalKey();
  late final Ticker _glider = createTicker((_) => _glide());

  /// The tab a hold lifted, until its menu closes or its drag ends.
  String? _lifted;

  /// Where the hold began, until the finger moves far enough to drag.
  Offset? _holdAt;

  _Drag? _drag;

  /// Whether there are tabs past each end of the row.
  bool _moreBefore = false;
  bool _moreAfter = false;

  /// The titles up to the open tab's when the row last brought it into view,
  /// so a title that grows before it, or its own as it is typed, is followed
  /// too.
  List<String> _titlesToOpen = const [];

  List<String> _titlesUpToOpen() => [
    for (final note in widget.notes.take(
      widget.notes.indexWhere((note) => note.id == widget.open) + 1,
    ))
      note.name,
  ];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_edges);
    _titlesToOpen = _titlesUpToOpen();
    WidgetsBinding.instance.addPostFrameCallback((_) => _showOpen());
  }

  @override
  void didUpdateWidget(PhoneTabRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    int openAt(PhoneTabRow row) =>
        row.notes.indexWhere((note) => note.id == row.open);
    final titles = _titlesUpToOpen();
    if (widget.open != oldWidget.open ||
        openAt(widget) != openAt(oldWidget) ||
        widget.pinned != oldWidget.pinned ||
        widget.notes.length != oldWidget.notes.length ||
        !listEquals(titles, _titlesToOpen)) {
      _titlesToOpen = titles;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _showOpen(glide: true),
      );
    }
  }

  @override
  void dispose() {
    _glider.dispose();
    _scroll.dispose();
    super.dispose();
  }

  TextStyle _titleStyle(BuildContext context, {required bool open}) {
    final palette = context.palette;
    return chromeStyle(
      size: AppTypeScale.control,
      line: 20,
      weight: open ? AppWeight.regular : AppWeight.regular,
      color: open ? palette.textPrimary : palette.textSecondary,
    );
  }

  /// How wide a tab's title and pin are.
  double _labelWidth(
    BuildContext context,
    Note note, {
    required bool open,
    required bool pinned,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: note.name,
        style: _titleStyle(context, open: open),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = math.min(painter.width, _titleMax);
    painter.dispose();
    return (pinned ? 13 + 4 : 0) +
        width +
        _dayWidth(context, note) +
        (open ? _closeGap + _closeExtent : 0);
  }

  /// The muted " · Fri 4" or " · Pinned" after the title of a tab whose
  /// note the list shows elsewhere than under the day.
  String? _listedText(Note note) => switch (widget.listedUnder[note.id]) {
    final place? => ' · $place',
    null => null,
  };

  TextStyle _dayStyle(BuildContext context) => chromeStyle(
    size: AppTypeScale.control,
    line: 20,
    weight: AppWeight.regular,
    color: context.palette.textTertiary,
  );

  double _dayWidth(BuildContext context, Note note) {
    final text = _listedText(note);
    if (text == null) return 0;
    final painter = TextPainter(
      text: TextSpan(text: text, style: _dayStyle(context)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  List<double> _widths(BuildContext context) => [
    for (final (index, note) in widget.notes.indexed)
      _labelWidth(
        context,
        note,
        open: note.id == widget.open,
        pinned: index < widget.pinned,
      ),
  ];

  /// The room a tab of [width] takes to press: half a gap either side, and
  /// never under 44.
  static double _slot(double width) =>
      math.max(width + _gap, PhoneTabRow.height);

  /// Where the tab at [index] begins along the row's tabs.
  static double _leftOf(List<double> widths, int index) {
    var left = _start - _gap / 2;
    for (var i = 0; i < index; i++) {
      left += _slot(widths[i]);
    }
    return left;
  }

  void _edges() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final before = position.pixels > 0.5;
    final after = position.pixels < position.maxScrollExtent - 0.5;
    if (before == _moreBefore && after == _moreAfter) return;
    setState(() {
      _moreBefore = before;
      _moreAfter = after;
    });
  }

  /// Brings the open tab clear of the fades, gliding there with [glide].
  void _showOpen({bool glide = false}) {
    if (!mounted || !_scroll.hasClients) return;
    final index = widget.notes.indexWhere((note) => note.id == widget.open);
    if (index < 0) return;
    final widths = _widths(context);
    final position = _scroll.position;
    final slot = _slot(widths[index]);
    final margin = math.min(
      _fade - _gap / 2,
      math.max(0.0, (position.viewportDimension - slot) / 2),
    );
    final left = _leftOf(widths, index) - margin;
    final right = _leftOf(widths, index) + slot + margin;
    var to = position.pixels;
    if (left < to) {
      to = left;
    } else if (right > to + position.viewportDimension) {
      to = right - position.viewportDimension;
    }
    to = to.clamp(0, position.maxScrollExtent);
    if ((to - position.pixels).abs() < 0.5) return;
    if (glide) {
      unawaited(
        _scroll.animateTo(
          to,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
        ),
      );
    } else {
      _scroll.jumpTo(to);
    }
  }

  RenderBox? get _areaBox =>
      _area.currentContext?.findRenderObject() as RenderBox?;

  void _lift(Note note, LongPressStartDetails details) {
    if (AppPlatform.isIOS) {
      unawaited(HapticFeedback.lightImpact());
    } else {
      unawaited(Feedback.forLongPress(context));
    }
    setState(() {
      _lifted = note.id;
      _holdAt = details.globalPosition;
    });
  }

  void _slide(Note note, LongPressMoveUpdateDetails details) {
    final area = _areaBox;
    if (area == null || _lifted != note.id) return;
    final finger = area.globalToLocal(details.globalPosition).dx;
    final drag = _drag;
    if (drag != null) return _dragTo(finger);
    if (details.offsetFromOrigin.distance < _slop) return;
    final widths = _widths(context);
    final index = widget.notes.indexOf(note);
    final chipLeft =
        _leftOf(widths, index) +
        (_slot(widths[index]) - widths[index]) / 2 -
        10 -
        _scroll.offset;
    final start = area.globalToLocal(_holdAt ?? details.globalPosition).dx;
    setState(() {
      _drag = (id: note.id, finger: finger, grab: start - chipLeft, to: index);
    });
    _dragTo(finger);
    unawaited(_glider.start());
  }

  /// The dragged tab's chip under [finger], and its place among the others.
  void _dragTo(double finger) {
    final drag = _drag;
    final area = _areaBox;
    if (drag == null || area == null) return;
    final widths = _widths(context);
    final dragged = widget.notes.indexWhere((note) => note.id == drag.id);
    if (dragged < 0) return;
    final chip = widths[dragged] + 20;
    final left = (finger - drag.grab).clamp(
      0.0,
      math.max(0.0, area.size.width - chip),
    );
    final middle = left + chip / 2 + _scroll.offset;
    final ofPinned = dragged < widget.pinned;
    final first = ofPinned ? 0 : widget.pinned;
    final last = ofPinned ? widget.pinned - 1 : widths.length - 1;
    final slot = _slot(widths[dragged]);
    var at = _start - _gap / 2;
    var place = first;
    var nearest = double.infinity;
    var before = 0;
    for (var index = 0; index <= widths.length; index++) {
      if (index == dragged) continue;
      if (before >= first && before <= last) {
        final distance = (at + slot / 2 - middle).abs();
        if (distance < nearest) {
          nearest = distance;
          place = before;
        }
      }
      if (index < widths.length) at += _slot(widths[index]);
      before++;
    }
    setState(
      () => _drag = (id: drag.id, finger: finger, grab: drag.grab, to: place),
    );
  }

  /// Near either end of the row, the row glides under the dragged tab.
  void _glide() {
    final drag = _drag;
    final area = _areaBox;
    if (drag == null || area == null || !_scroll.hasClients) return;
    final finger = drag.finger;
    final width = area.size.width;
    final speed = finger < _fade
        ? -_glideMax * (_fade - finger) / _fade
        : finger > width - _fade
        ? _glideMax * (finger - (width - _fade)) / _fade
        : 0.0;
    if (speed == 0) return;
    final position = _scroll.position;
    final to = (position.pixels + speed).clamp(0.0, position.maxScrollExtent);
    if (to == position.pixels) return;
    _scroll.jumpTo(to);
    _dragTo(finger);
  }

  Future<void> _letGo(Note note) async {
    final drag = _drag;
    _glider.stop();
    if (drag != null) {
      setState(() {
        _drag = null;
        _lifted = null;
        _holdAt = null;
      });
      widget.onMove(drag.id, drag.to);
      return;
    }
    final area = _areaBox;
    if (area == null || _lifted != note.id) return _drop();
    final widths = _widths(context);
    final index = widget.notes.indexOf(note);
    final pinned = index < widget.pinned;
    final right =
        _leftOf(widths, index) +
        (_slot(widths[index]) + widths[index]) / 2 +
        10 -
        _scroll.offset;
    final choice = await widget.onMenu(
      context,
      note,
      area.localToGlobal(Offset(right, PhoneTabRow.height + 4)),
      [
        [
          KapyMenuAction(
            value: 'tab-pin',
            label: pinned
                ? 'Keep tab on this day only'
                : 'Keep tab on every day',
            icon: KapyIcons.pinOutlined,
          ),
          const KapyMenuAction(
            value: 'tab-close',
            label: 'Close tab',
            icon: KapyIcons.closeRounded,
          ),
        ],
      ],
      (value) => 'phone-tab-menu-${value.substring(4)}',
    );
    if (!mounted) return;
    _drop();
    switch (choice) {
      case 'tab-pin':
        widget.onPin(note.id, pin: !pinned);
      case 'tab-close':
        widget.onClose(note.id);
    }
  }

  void _drop() {
    _glider.stop();
    if (_lifted == null && _drag == null) return;
    setState(() {
      _lifted = null;
      _holdAt = null;
      _drag = null;
    });
  }

  BoxDecoration _card(BuildContext context) {
    final palette = context.palette;
    return BoxDecoration(
      color: palette.cardBackground,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(
        color: palette.controlBorder,
        width: AppHairline.of(context),
      ),
      boxShadow: [
        BoxShadow(
          color: palette.shadowAt(89),
          blurRadius: 16,
          offset: const Offset(0, 6),
        ),
      ],
    );
  }

  Widget _label(
    BuildContext context,
    Note note, {
    required bool open,
    required bool pinned,
    bool closes = false,
  }) {
    final palette = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (pinned) ...[
          KapyIcon(
            KapyIcons.pinOutlined,
            size: 13,
            color: open ? palette.textSecondary : palette.textTertiary,
          ),
          const SizedBox(width: 4),
        ],
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _titleMax),
          child: Text(
            note.name,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: _titleStyle(context, open: open),
          ),
        ),
        if (_listedText(note) case final day?)
          Text(
            day,
            key: ValueKey('phone-day-of-tab-${note.id}'),
            maxLines: 1,
            softWrap: false,
            style: _dayStyle(context),
          ),
        if (open) ...[
          const SizedBox(width: _closeGap),
          closes
              ? Tooltip(
                  message: 'Close tab',
                  child: GestureDetector(
                    key: ValueKey('close-phone-tab-${note.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => widget.onClose(note.id),
                    child: _closeMark(palette),
                  ),
                )
              : _closeMark(palette),
        ],
      ],
    );
  }

  Widget _closeMark(CalcPalette palette) => SizedBox.square(
    dimension: _closeExtent,
    child: Center(
      child: KapyIcon(
        KapyIcons.closeRounded,
        size: 14,
        color: palette.textSecondary,
      ),
    ),
  );

  Widget _tab(
    BuildContext context,
    Note note,
    int index,
    double width, {
    bool dragged = false,
  }) {
    final palette = context.palette;
    final open = note.id == widget.open;
    final pinned = index < widget.pinned;
    final first = pinned ? 0 : widget.pinned;
    final last = pinned ? widget.pinned - 1 : widget.notes.length - 1;
    return Semantics(
      key: ValueKey('phone-tab-${note.id}'),
      button: true,
      selected: open,
      label: [
        note.name,
        ?widget.listedUnder[note.id],
        if (pinned) 'pinned',
      ].join(', '),
      onTap: () => widget.onOpen(note.id),
      customSemanticsActions: {
        CustomSemanticsAction(
          label: pinned ? 'Keep tab on this day only' : 'Keep tab on every day',
        ): () =>
            widget.onPin(note.id, pin: !pinned),
        const CustomSemanticsAction(label: 'Close tab'): () =>
            widget.onClose(note.id),
        if (index > first)
          const CustomSemanticsAction(label: 'Move left'): () =>
              widget.onMove(note.id, index - 1),
        if (index < last)
          const CustomSemanticsAction(label: 'Move right'): () =>
              widget.onMove(note.id, index + 1),
      },
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onOpen(note.id),
        onLongPressStart: (details) => _lift(note, details),
        onLongPressMoveUpdate: (details) => _slide(note, details),
        onLongPressEnd: (_) => unawaited(_letGo(note)),
        onLongPressCancel: _drop,
        child: SizedBox(
          width: _slot(width),
          height: PhoneTabRow.height,
          child: Opacity(
            opacity: dragged ? 0 : 1,
            child: Center(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (_lifted == note.id)
                    Positioned(
                      left: -10,
                      right: -10,
                      top: 5,
                      bottom: 5,
                      child: DecoratedBox(decoration: _card(context)),
                    ),
                  SizedBox(
                    height: PhoneTabRow.height,
                    child: Center(
                      widthFactor: 1,
                      child: _label(
                        context,
                        note,
                        open: open,
                        pinned: pinned,
                        closes: true,
                      ),
                    ),
                  ),
                  if (open)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 2,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: palette.accentText,
                          borderRadius: BorderRadius.circular(1),
                        ),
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

  /// A fade into the phone page the row sits on, so the tabs and the open
  /// tab's underline melt into what is painted behind them, with the
  /// header's hairline drawn whole along its bottom.
  Widget _fadeAt(BuildContext context, {required bool start}) {
    final palette = context.palette;
    final page = palette.sidebarColor;
    return Positioned(
      left: start ? 0 : null,
      right: start ? null : 0,
      top: 0,
      bottom: 0,
      width: _fade,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: start ? Alignment.centerRight : Alignment.centerLeft,
              end: start ? Alignment.centerLeft : Alignment.centerRight,
              colors: [page.withValues(alpha: 0), page],
            ),
            border: Border(
              bottom: BorderSide(
                color: Color.alphaBlend(palette.pageBorder, page),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabs(BuildContext context, List<double> widths) {
    final notes = widget.notes;
    final drag = _drag;
    final dragged = drag == null
        ? -1
        : notes.indexWhere((note) => note.id == drag.id);
    final row = [
      for (final (index, note) in notes.indexed)
        _tab(context, note, index, widths[index], dragged: index == dragged),
    ];
    final area = _areaBox;
    double? chipLeft;
    if (drag != null && dragged >= 0) {
      // The tab held stays in the row, out of sight where it would go, so
      // the hold that drags it carries on.
      row.insert(drag.to, row.removeAt(dragged));
      chipLeft = (drag.finger - drag.grab).clamp(
        0.0,
        math.max(0.0, (area?.size.width ?? 0) - widths[dragged] - 20),
      );
    }
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _edges();
        return false;
      },
      child: Stack(
        key: _area,
        children: [
          SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            physics: drag == null ? null : const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.only(
              left: _start - _gap / 2,
              right: _end - _gap / 2,
            ),
            child: Row(children: row),
          ),
          if (_moreBefore) _fadeAt(context, start: true),
          if (_moreAfter) _fadeAt(context, start: false),
          if (chipLeft != null)
            Positioned(
              key: const ValueKey('phone-tab-dragged'),
              left: chipLeft,
              top: (PhoneTabRow.height - 36) / 2,
              height: 36,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: _card(context),
                  child: Center(
                    widthFactor: 1,
                    child: _label(
                      context,
                      notes[dragged],
                      open: notes[dragged].id == widget.open,
                      pinned: dragged < widget.pinned,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _count(BuildContext context) {
    final palette = context.palette;
    final count = widget.notes.length;
    return Semantics(
      button: true,
      label: 'All $count tabs',
      excludeSemantics: true,
      onTap: widget.onList,
      child: GestureDetector(
        key: const ValueKey('phone-tabs-count'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onList,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: PhoneTabRow.height,
            minHeight: PhoneTabRow.height,
          ),
          child: Center(
            child: Container(
              height: 30,
              padding: const EdgeInsets.only(left: 10, right: 6),
              decoration: BoxDecoration(
                color: palette.selectedBackground,
                borderRadius: BorderRadius.circular(15),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$count',
                    style: chromeStyle(
                      size: AppTypeScale.small,
                      line: 18,
                      weight: AppWeight.regular,
                      color: palette.textPrimary,
                      tabular: true,
                    ),
                  ),
                  const SizedBox(width: 2),
                  KapyIcon(
                    KapyIcons.chevronDownRounded,
                    size: 14,
                    color: palette.textSecondary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final widths = _widths(context);
    final content =
        _start +
        _end -
        _gap +
        widths.fold(0.0, (sum, width) => sum + _slot(width));
    return SizedBox(
      key: const ValueKey('phone-tabs'),
      height: PhoneTabRow.height,
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            Expanded(child: _tabs(context, widths)),
            if (content > constraints.maxWidth - PhoneTabRow.height)
              Visibility(
                visible: _drag == null,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: _count(context),
              ),
            CompactIconButton(
              key: const ValueKey('phone-tabs-new'),
              tooltip: 'New note',
              extent: PhoneTabRow.height,
              radius: 10,
              onPressed: widget.onNew,
              icon: KapyIcon(
                KapyIcons.addRounded,
                size: 18,
                color: palette.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// [notes] in a sheet (A4) headed [title], scrolled to [open], which has a
/// tick, each with the time it was started: a day's notes, or the open tabs.
/// A tap picks a note and closes the sheet; a swipe down, or a tap above it,
/// closes it.
Future<String?> showNotesSheet(
  BuildContext context, {
  required String title,
  required List<Note> notes,
  required String? open,
  required DateTime Function(DateTime) displayTime,
}) {
  const row = 46.0;
  const top = 17 + 44.0;
  final screen = MediaQuery.sizeOf(context);
  final room = screen.height - MediaQuery.paddingOf(context).top;
  final fits =
      (top + notes.length * row + 16 + MediaQuery.paddingOf(context).bottom) /
      room;
  final most = math.min(fits, 0.92);
  final first = math.min(most, 0.55);
  return showTouchSheet<String>(
    context,
    useSafeArea: true,
    builder: (sheet) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: first,
      minChildSize: math.min(first, 0.25),
      maxChildSize: most,
      builder: (sheet, scroll) {
        final palette = sheet.palette;
        final index = notes.indexWhere((note) => note.id == open);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (index < 0 || !scroll.hasClients || scroll.offset > 0) return;
          final position = scroll.position;
          final to = ((index + 1) * row - position.viewportDimension + row / 2)
              .clamp(0.0, position.maxScrollExtent);
          if (to > 0) scroll.jumpTo(to);
        });
        final card = inTouchCard(sheet);
        return DecoratedBox(
          key: const ValueKey('notes-sheet'),
          decoration: BoxDecoration(
            color: palette.paperColor,
            borderRadius: card
                ? null
                : const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!card)
                Center(
                  child: Container(
                    width: 36,
                    height: 5,
                    margin: const EdgeInsets.only(top: 8, bottom: 4),
                    decoration: BoxDecoration(
                      color: palette.controlBorder,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: chromeStyle(
                          size: 19,
                          line: 24,
                          weight: AppWeight.regular,
                          color: palette.textPrimary,
                          family: AppFonts.ui,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      notes.length == 1 ? '1 note' : '${notes.length} notes',
                      style: chromeStyle(
                        size: AppTypeScale.caption,
                        line: 16,
                        weight: AppWeight.regular,
                        color: palette.textTertiary,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  controller: scroll,
                  itemExtent: row,
                  padding: EdgeInsets.only(
                    bottom: 16 + MediaQuery.paddingOf(sheet).bottom,
                  ),
                  itemCount: notes.length,
                  itemBuilder: (context, at) {
                    final note = notes[at];
                    return Semantics(
                      selected: note.id == open,
                      child: InkWell(
                        key: ValueKey('notes-sheet-${note.id}'),
                        onTap: () => Navigator.of(sheet).pop(note.id),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Row(
                            children: [
                              SizedBox.square(
                                dimension: 18,
                                child: note.id == open
                                    ? KapyIcon(
                                        KapyIcons.checkRounded,
                                        size: 16,
                                        color: palette.accentText,
                                      )
                                    : null,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  note.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: chromeStyle(
                                    size: AppTypeScale.row,
                                    line: 22,
                                    weight: AppWeight.regular,
                                    color: palette.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                SidebarTimestamp.clock(
                                  displayTime(note.createdAt),
                                ),
                                style: chromeStyle(
                                  size: AppTypeScale.caption,
                                  line: 16,
                                  weight: AppWeight.regular,
                                  color: palette.textTertiary,
                                  tabular: true,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}
