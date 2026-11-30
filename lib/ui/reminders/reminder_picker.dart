import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/region_time.dart';
import '../../core/theme.dart';
import '../day_strip.dart';
import '../editor/editor_context_menu.dart';
import '../floating_surface.dart';
import '../notes_grouping.dart';
import '../sheet_grabber.dart';
import 'reminder_notices.dart';
import 'reminder_time.dart';

/// What a [ReminderPicker] gives a time to.
enum ReminderFor { note, task }

/// The one picker for a note's reminder and a task's time (P1–P3, P6, D1–D3):
/// a day, one of four quick times or one of your own, and a button that says
/// what will happen. On a phone it is a sheet's contents, with Other… opening
/// a wheel in place; on a desktop a popover's, with a field to type a time
/// in and Return to set it, and the chip that matches the field lit.
///
/// One day and one time are always picked. A time already past keeps the
/// button off and says so. Setting or changing calls [askPermission] before
/// [onSet], the only place the app asks for permission; Remove never asks.
class ReminderPicker extends StatefulWidget {
  const ReminderPicker({
    super.key,
    required this.kind,
    required this.now,
    required this.onSet,
    required this.askPermission,
    this.current,
    this.noteDay,
    this.onRemove,
    this.onCancel,
    this.notice,
    this.phone,
  });

  final ReminderFor kind;

  /// The clock: what today is, and whether a time has passed, both when the
  /// picker opens and again when Set or Save is pressed.
  final DateTime Function() now;

  /// The reminder or time there is, which makes this Change reminder with
  /// Remove and Save; null to set a new one.
  final ({DateTime day, int minute})? current;

  /// The note's own day. A new reminder starts on it while it's today or
  /// later, a day row offers it, and for a note, picking another day says
  /// the note moves.
  final DateTime? noteDay;

  final void Function(DateTime day, int minute) onSet;

  /// Asks the system for permission to show reminders, the first time.
  final VoidCallback askPermission;

  /// Takes the reminder or time away. Shown only with [current].
  final VoidCallback? onRemove;

  /// Closes a desktop popover without a change: Cancel and Escape.
  final VoidCallback? onCancel;

  /// A line above the button about this device: [CantRemindLine] or
  /// [MayComeLateLine].
  final Widget? notice;

  /// Lays out as a phone's sheet rather than a desktop's popover. Defaults
  /// to the platform.
  final bool? phone;

  @override
  State<ReminderPicker> createState() => _ReminderPickerState();
}

class _ReminderPickerState extends State<ReminderPicker> {
  late DateTime _day;
  late int _minute;
  bool _wheel = false;
  bool _month = false;
  late final TextEditingController _typed;
  final FocusNode _fieldFocus = FocusNode();

  DateTime get _today => dateOnly(widget.now());

  bool get _phone => widget.phone ?? !AppPlatform.hasPointer;

  @override
  void initState() {
    super.initState();
    final current = widget.current;
    final noteDay = widget.noteDay;
    final now = widget.now();
    final today = dateOnly(now);
    if (current != null) {
      _day = dateOnly(current.day);
      _minute = current.minute;
    } else {
      _day = noteDay != null && !dateOnly(noteDay).isBefore(today)
          ? dateOnly(noteDay)
          : today;
      final ahead = reminderPresets.where(
        (minute) => atMinute(_day, minute).isAfter(now),
      );
      if (ahead.isEmpty) {
        _day = DateTime(today.year, today.month, today.day + 1);
      }
      _minute = ahead.firstOrNull ?? reminderPresets.first;
    }
    _typed = TextEditingController(text: minuteTime(_minute));
    _typed.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _typed.text.length,
    );
    _fieldFocus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _typed.dispose();
    _fieldFocus.dispose();
    super.dispose();
  }

  /// The time picked, or null while a desktop's field holds none.
  int? get _picked => _phone ? _minute : parseTypedTime(_typed.text);

  bool get _past {
    final minute = _picked;
    return minute != null && !atMinute(_day, minute).isAfter(widget.now());
  }

  bool get _ready => _picked != null && !_past;

  void _set() {
    final minute = _picked;
    if (minute == null) return;
    if (_past) {
      setState(() {});
      return;
    }
    widget.askPermission();
    widget.onSet(_day, minute);
  }

  void _pickMinute(int minute) => setState(() {
    final text = minuteTime(minute);
    _minute = minute;
    _wheel = false;
    _typed.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  });

  void _pickDay(DateTime day) => setState(() {
    _day = dateOnly(day);
    _month = false;
  });

  Future<void> _openMonth() async {
    if (_phone) {
      setState(() {
        _month = !_month;
        _wheel = false;
      });
      return;
    }
    final day = await showDayPicker(
      context,
      today: _today,
      filled: _day,
      firstWeekday: firstWeekday(context),
    );
    if (day != null && mounted) _pickDay(day);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<RegionTime>(
    valueListenable: RegionTime.current,
    builder: (context, _, _) => _phone ? _sheet(context) : _popover(context),
  );

  String get _title => switch ((widget.kind, widget.current != null)) {
    (ReminderFor.task, _) => 'Time',
    (ReminderFor.note, false) => 'Remind me',
    (ReminderFor.note, true) => 'Change reminder',
  };

  /// The one line over the buttons, if any: a past time, a note moving to
  /// the day picked, or what a task's time does.
  String? get _line {
    if (_past) return 'That time has passed.';
    final noteDay = widget.noteDay;
    switch (widget.kind) {
      case ReminderFor.note:
        if (noteDay == null || dateOnly(noteDay) == _day) return null;
        return 'The note moves to '
            '${reminderDay(_day, today: _today, midSentence: true)}.';
      case ReminderFor.task:
        if (_picked == null) return null;
        return _day.isAfter(_today)
            ? 'You’ll get a reminder at this time. A later day keeps the task '
                  'under Later until then.'
            : 'You’ll get a reminder at this time.';
    }
  }

  /// Today, Tomorrow, then the day picked or the note's own day where it is
  /// neither of those.
  List<DateTime> get _days {
    final tomorrow = DateTime(_today.year, _today.month, _today.day + 1);
    final noteDay = widget.noteDay;
    final third = _day != _today && _day != tomorrow
        ? _day
        : noteDay != null && dateOnly(noteDay).isAfter(tomorrow)
        ? dateOnly(noteDay)
        : null;
    return [_today, tomorrow, ?third];
  }

  TextStyle _text(
    double size,
    double line,
    Color color, {
    double weight = AppWeight.regular,
    bool tabular = false,
  }) => chromeStyle(
    size: size,
    line: line,
    weight: weight,
    color: color,
    tabular: tabular,
  );

  Widget _chip({
    required Key key,
    required String label,
    required bool lit,
    required VoidCallback onTap,
  }) {
    final palette = context.palette;
    final phone = _phone;
    return Semantics(
      key: key,
      button: true,
      selected: lit,
      child: Material(
        color: lit ? palette.accentFill : palette.controlBackground,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            height: phone ? 36 : 28,
            padding: EdgeInsets.symmetric(horizontal: phone ? 12 : 11),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                style: _text(
                  phone ? 15 : 13,
                  phone ? 20 : 16,
                  lit ? palette.onAccent : palette.textPrimary,
                  weight: lit ? AppWeight.medium : AppWeight.regular,
                  tabular: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _dayRow() {
    final palette = context.palette;
    final phone = _phone;
    final extent = phone ? 36.0 : 28.0;
    return Wrap(
      spacing: phone ? 8 : 6,
      runSpacing: phone ? 8 : 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final day in _days)
          _chip(
            key: ValueKey('reminder-day-${day.month}-${day.day}'),
            label: reminderDay(day, today: _today),
            lit: day == _day,
            onTap: () => _pickDay(day),
          ),
        Tooltip(
          message: 'Another day',
          child: Material(
            key: const ValueKey('reminder-month'),
            color: _month ? palette.menuHighlight : palette.controlBackground,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: _openMonth,
              child: SizedBox.square(
                dimension: extent,
                child: Center(
                  child: KapyIcon(
                    ReminderIcons.calendar,
                    size: phone ? 18 : 15,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _timeChips() {
    final phone = _phone;
    final custom = _wheel || !reminderPresets.contains(_minute);
    final typed = _picked;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final minute in reminderPresets)
          _chip(
            key: ValueKey('reminder-time-$minute'),
            label: chipTime(minute),
            lit: phone ? !custom && minute == _minute : minute == typed,
            onTap: () => _pickMinute(minute),
          ),
        if (phone)
          _chip(
            key: const ValueKey('reminder-time-other'),
            label: custom ? chipTime(_minute) : 'Other…',
            lit: custom,
            onTap: () => setState(() {
              _wheel = !_wheel || !custom;
              _month = false;
            }),
          ),
      ],
    );
  }

  Widget _timeField() {
    final palette = context.palette;
    return Container(
      key: const ValueKey('reminder-field'),
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: palette.controlBackground,
        borderRadius: BorderRadius.circular(AppRadii.control),
        border: Border.all(
          color: _fieldFocus.hasFocus ? palette.accent : palette.fillEdge,
          width: 1.5,
          strokeAlign: BorderSide.strokeAlignOutside,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _typed,
              focusNode: _fieldFocus,
              contextMenuBuilder: kapyTextFieldMenu,
              autofocus: true,
              cursorColor: palette.accent,
              cursorWidth: 1.5,
              style: _text(14, 18, palette.textPrimary, tabular: true),
              decoration: const InputDecoration(
                border: InputBorder.none,
                filled: false,
                isCollapsed: true,
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _set(),
            ),
          ),
          ExcludeSemantics(
            child: Text(
              typedTimeHint(),
              style: _text(12, 14, palette.textTertiary),
            ),
          ),
        ],
      ),
    );
  }

  Widget? _lineText() {
    final line = _line;
    if (line == null) return null;
    final phone = _phone;
    return Text(
      line,
      key: const ValueKey('reminder-line'),
      style: _text(
        phone ? 14 : 12,
        phone ? 20 : 16,
        context.palette.textTertiary,
      ),
    );
  }

  ButtonStyle _button({required bool filled, required double height}) {
    final palette = context.palette;
    return FilledButton.styleFrom(
      minimumSize: Size(0, height),
      fixedSize: Size.fromHeight(height),
      padding: EdgeInsets.symmetric(horizontal: _phone ? 16 : 12),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: _text(
        _phone ? 16 : 13,
        _phone ? 20 : 16,
        palette.textPrimary,
        weight: AppWeight.medium,
        tabular: true,
      ),
    ).copyWith(
      backgroundColor: filled
          ? null
          : KapyTheme.fillStates(
              palette.controlBackground,
              ink: palette.textPrimary,
              disabled: palette.controlBackground,
            ),
      foregroundColor: filled
          ? null
          : WidgetStatePropertyAll(palette.textPrimary),
    );
  }

  Widget _sheet(BuildContext context) {
    final palette = context.palette;
    final line = _lineText();
    final bottom = MediaQuery.paddingOf(context).bottom;
    final label = widget.current == null
        ? 'Remind me ${reminderWhen(_day, _minute, today: _today, midSentence: true)}'
        : 'Save';
    final set = FilledButton(
      key: const ValueKey('reminder-set'),
      onPressed: _ready ? _set : null,
      style: _button(filled: true, height: 48),
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    Widget section(String name, Widget body) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name, style: _text(13, 16, palette.textSecondary)),
        const SizedBox(height: 8),
        body,
      ],
    );
    return Container(
      key: const ValueKey('reminder-sheet'),
      decoration: BoxDecoration(
        color: palette.cardBackground,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadii.phoneList),
        ),
      ),
      padding: EdgeInsets.fromLTRB(20, 0, 20, bottom > 20 ? bottom + 16 : 36),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetPill(),
            const SizedBox(height: 24),
            Semantics(
              header: true,
              child: Text(
                _title,
                style: _text(
                  17,
                  22,
                  palette.textPrimary,
                  weight: AppWeight.semibold,
                ),
              ),
            ),
            const SizedBox(height: 18),
            section('Day', _dayRow()),
            if (_month) ...[
              const SizedBox(height: 18),
              DayPicker(
                month: DateTime(_day.year, _day.month),
                today: _today,
                filled: _day,
                counts: (_) => const {},
                firstWeekday: firstWeekday(context),
                sheet: true,
                onPicked: _pickDay,
              ),
            ],
            const SizedBox(height: 18),
            section('Time', _timeChips()),
            if (_wheel) ...[
              const SizedBox(height: 18),
              _TimeWheel(
                minute: _minute,
                onChanged: (minute) => setState(() => _minute = minute),
              ),
            ],
            if (widget.notice case final notice?) ...[
              const SizedBox(height: 18),
              notice,
            ],
            if (line != null) ...[const SizedBox(height: 18), line],
            const SizedBox(height: 18),
            if (widget.current == null)
              set
            else
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('reminder-remove'),
                      onPressed: widget.onRemove,
                      style: _button(filled: false, height: 48),
                      child: const Text('Remove'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: set),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _popover(BuildContext context) {
    final palette = context.palette;
    final line = _lineText();
    Widget section(String name, List<Widget> body) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(name, style: _text(12, 14, palette.textSecondary)),
        for (final part in body) ...[const SizedBox(height: 6), part],
      ],
    );
    final buttons = <Widget>[
      if (widget.current != null)
        FilledButton(
          key: const ValueKey('reminder-remove'),
          onPressed: widget.onRemove,
          style: _button(filled: false, height: 30),
          child: const Text('Remove'),
        ),
      const Spacer(),
      if (widget.current == null) ...[
        FilledButton(
          key: const ValueKey('reminder-cancel'),
          onPressed: widget.onCancel,
          style: _button(filled: false, height: 30),
          child: const Text('Cancel'),
        ),
        const SizedBox(width: 8),
      ],
      FilledButton(
        key: const ValueKey('reminder-set'),
        onPressed: _ready ? _set : null,
        style: _button(filled: true, height: 30),
        child: Text(widget.current == null ? 'Remind me' : 'Save'),
      ),
    ];
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            widget.onCancel?.call(),
      },
      child: FocusScope(
        child: DefaultTextStyle(
          style: FloatingSurface.textStyle(context),
          child: Container(
            key: const ValueKey('reminder-popover'),
            width: widget.kind == ReminderFor.task ? 282 : 320,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: palette.cardBackground,
              borderRadius: BorderRadius.circular(AppRadii.surface),
              border: Border.all(
                color: palette.brightness == Brightness.dark
                    ? palette.pageBorder
                    : palette.separator,
                strokeAlign: BorderSide.strokeAlignOutside,
              ),
            ),
            child: InkLayer(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      _title,
                      style: _text(
                        13,
                        16,
                        palette.textPrimary,
                        weight: AppWeight.semibold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  section('Day', [_dayRow()]),
                  const SizedBox(height: 14),
                  section('Time', [_timeField(), _timeChips()]),
                  if (widget.notice case final notice?) ...[
                    const SizedBox(height: 14),
                    notice,
                  ],
                  if (line != null) ...[const SizedBox(height: 14), line],
                  const SizedBox(height: 16),
                  Row(children: buttons),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// P1b's wheel: hours and minutes in five-minute steps, with AM and PM on a
/// 12-hour clock, five rows of 36 with the picked one on a band in the
/// middle.
class _TimeWheel extends StatefulWidget {
  const _TimeWheel({required this.minute, required this.onChanged});

  final int minute;
  final ValueChanged<int> onChanged;

  @override
  State<_TimeWheel> createState() => _TimeWheelState();
}

class _TimeWheelState extends State<_TimeWheel> {
  static const double _row = 36;
  late final bool _clock24 = RegionTime.clock24;
  late int _hour = widget.minute ~/ 60;

  /// The minute past the hour, kept as stored (9:07 stays 9:07) until the
  /// minute wheel itself moves; only its lit row shows the nearest step.
  late int _past = widget.minute % 60;
  late final FixedExtentScrollController _hours = FixedExtentScrollController(
    initialItem: _clock24 ? _hour : (_hour + 11) % 12,
  );
  late final FixedExtentScrollController _minutes = FixedExtentScrollController(
    initialItem: math.min((_past + 2) ~/ 5, 11),
  );
  late final FixedExtentScrollController _half = FixedExtentScrollController(
    initialItem: _hour < 12 ? 0 : 1,
  );

  @override
  void dispose() {
    _hours.dispose();
    _minutes.dispose();
    _half.dispose();
    super.dispose();
  }

  void _changed() => widget.onChanged(_hour * 60 + _past);

  Widget _column({
    required Key key,
    required FixedExtentScrollController controller,
    required int count,
    required bool loop,
    required String Function(int index) label,
    required ValueChanged<int> onSelected,
  }) {
    final palette = context.palette;
    Widget row(int index) => AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final selected = controller.hasClients
            ? (controller.offset / _row).round()
            : controller.initialItem;
        final away = (index - selected) % count;
        final distance = loop
            ? math.min(away, count - away)
            : (index - selected).abs();
        final style = chromeStyle(
          size: 20,
          line: 28,
          weight: distance == 0 ? AppWeight.medium : AppWeight.regular,
          color: switch (distance) {
            0 => palette.textPrimary,
            1 => palette.textSecondary,
            _ => palette.textTertiary.withValues(alpha: 0.45),
          },
          tabular: true,
        );
        return Center(child: Text(label(index % count), style: style));
      },
    );
    return SizedBox(
      width: 64,
      child: ListWheelScrollView.useDelegate(
        key: key,
        controller: controller,
        itemExtent: _row,
        diameterRatio: 100,
        perspective: 0.0001,
        physics: const FixedExtentScrollPhysics(),
        onSelectedItemChanged: (index) => onSelected(index % count),
        childDelegate: loop
            ? ListWheelChildLoopingListDelegate(
                children: [for (var i = 0; i < count; i++) row(i)],
              )
            : ListWheelChildListDelegate(
                children: [for (var i = 0; i < count; i++) row(i)],
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SizedBox(
      key: const ValueKey('reminder-wheel'),
      height: _row * 5,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: _row * 2,
            height: _row,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: palette.controlBackground,
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _column(
                key: const ValueKey('reminder-wheel-hour'),
                controller: _hours,
                count: _clock24 ? 24 : 12,
                loop: true,
                label: (index) => _clock24 ? '$index' : '${index + 1}',
                onSelected: (index) {
                  final half = _clock24 ? 0 : (_hour < 12 ? 0 : 12);
                  _hour = _clock24 ? index : (index + 1) % 12 + half;
                  _changed();
                },
              ),
              const SizedBox(width: 8),
              _column(
                key: const ValueKey('reminder-wheel-minute'),
                controller: _minutes,
                count: 12,
                loop: true,
                label: (index) => (index * 5).toString().padLeft(2, '0'),
                onSelected: (index) {
                  _past = index * 5;
                  _changed();
                },
              ),
              if (!_clock24) ...[
                const SizedBox(width: 8),
                _column(
                  key: const ValueKey('reminder-wheel-half'),
                  controller: _half,
                  count: 2,
                  loop: false,
                  label: (index) => index == 0 ? 'AM' : 'PM',
                  onSelected: (index) {
                    _hour = _hour % 12 + index * 12;
                    _changed();
                  },
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
