import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/haptics.dart';
import '../../core/platform.dart';
import '../../core/region_time.dart';
import '../../core/theme.dart';
import '../../data/task_repeat.dart';
import '../day_strip.dart';
import '../editor/editor_context_menu.dart';
import '../floating_glass.dart';
import '../floating_surface.dart';
import '../notes_grouping.dart';
import '../settings_rows.dart';
import '../sheet_grabber.dart';
import '../touch_sheet.dart';
import 'reminder_notices.dart';
import 'reminder_time.dart';
import 'repeat_picker.dart';
import '../calendar/add_to_calendar.dart' show addToCalendarLabel;

/// What [WhenPicker] gives a time to: a note, which moves to the day picked;
/// a task, which waits under Later until a later day; or something new from
/// an empty hour, which takes a title and is added.
enum WhenFor { note, task, added }

/// What [WhenPicker] saves: what the time is for, a day, a minute after
/// midnight on it, and whether it reminds. Something added from an empty
/// hour is a [WhenFor.task] or a [WhenFor.note], as its switch was left,
/// and carries the title typed; anything else keeps the picker's own kind
/// and no title. Something added from a day with no hour, as All day or a
/// day of Month, may keep no time: its [minute] is null then, and only
/// then. A task's time may repeat: [repeat] is its rule, null for one date.
typedef WhenChoice = ({
  WhenFor kind,
  DateTime day,
  int? minute,
  bool alert,
  String? title,
  TaskRepeat? repeat,
});

/// What When shows: its own page, a phone's Repeat page, or Custom.
enum _WhenPage { when, repeat, custom }

/// When (F08): the one control that gives a note or a task a time, and
/// gives an empty hour something new. A Day row (Today, Tomorrow, the day
/// after and a date button), a Time field with four quick times under it,
/// and Remind me, on by default unless the time it opens at has already
/// passed. On a desktop it is a popover's contents,
/// where a time is typed and Return saves; on a phone a sheet's (P1), where
/// a chip is tapped and Other… opens a wheel in place.
///
/// One day and one time are always picked. With Remind me on, a time
/// already past keeps the button off and says so, and saving asks for
/// permission first ([askPermission]), the only place the app asks; Remove
/// and a time without a reminder never ask.
class WhenPicker extends StatefulWidget {
  const WhenPicker({
    super.key,
    required this.kind,
    required this.now,
    required this.onSave,
    required this.askPermission,
    this.current,
    this.opensAt,
    this.noteDay,
    this.onRemove,
    this.onAddToCalendar,
    this.onCancel,
    this.notice,
    this.phone,
    this.repeat,
    this.atRepeat = false,
    this.onTitle,
  });

  final WhenFor kind;

  /// The clock: what today is, and whether a time has passed, both when
  /// When opens and again when Save is pressed.
  final DateTime Function() now;

  /// The time there is, which offers Remove; null when there is none.
  final ({DateTime day, int minute, bool alert})? current;

  /// Where a new time starts, without one to remove: an empty hour's day
  /// and hour, or for something new a day with no hour, which it is added
  /// on with no time unless one is given.
  final ({DateTime day, int? minute})? opensAt;

  /// The note's own day. A new time starts on it while it's today or later,
  /// the Day row offers it, and for a note, picking another day says the
  /// note moves.
  final DateTime? noteDay;

  final ValueChanged<WhenChoice> onSave;

  /// Asks the system for permission to show reminders, the first time.
  final VoidCallback askPermission;

  /// Takes the time away. Shown only with [current].
  final VoidCallback? onRemove;

  /// Add to calendar, for the time there is: a quiet line over Remove and
  /// Save. Shown only with [current]. It hands over the saved time, not a
  /// change made here and not saved.
  final VoidCallback? onAddToCalendar;

  /// Closes a desktop popover without a change: Escape.
  final VoidCallback? onCancel;

  /// A line above the button about this device, shown while Remind me is
  /// on: [CantRemindLine] or [MayComeLateLine].
  final Widget? notice;

  /// Lays out as a phone's sheet rather than a desktop's popover. Defaults
  /// to the platform.
  final bool? phone;

  /// Hears a new task's or note's title as it's typed, so where it will
  /// land can say it.
  final ValueChanged<String>? onTitle;

  /// A task's rule as it stands; null when it doesn't repeat. Notes don't
  /// repeat, so When offers Repeat only for a task.
  final TaskRepeat? repeat;

  /// Opens at Repeat: a phone's Repeat page, a desktop's Repeat menu.
  final bool atRepeat;

  @override
  State<WhenPicker> createState() => _WhenPickerState();
}

class _WhenPickerState extends State<WhenPicker> {
  late DateTime _day;
  late int _minute;
  late bool _alert;
  bool _wheel = false;
  bool _month = false;

  /// Whether something new keeps no time, on a phone's sheet: until a time
  /// is picked there, when it opened on a day with no hour.
  bool _untimed = false;
  WhenFor _adding = WhenFor.task;
  TaskRepeat? _repeat;
  _WhenPage _page = _WhenPage.when;
  final GlobalKey _repeatButton = GlobalKey();
  late final TextEditingController _typed;
  final TextEditingController _title = TextEditingController();
  final FocusNode _fieldFocus = FocusNode();
  final FocusNode _titleFocus = FocusNode();

  DateTime get _today => dateOnly(widget.now());

  bool get _phone => widget.phone ?? !AppPlatform.hasPointer;

  bool get _adds => widget.kind == WhenFor.added;

  @override
  void initState() {
    super.initState();
    final current = widget.current;
    final opensAt = widget.opensAt;
    final noteDay = widget.noteDay;
    final now = widget.now();
    final today = dateOnly(now);
    if (current != null) {
      _day = dateOnly(current.day);
      _minute = current.minute;
    } else if (opensAt case (:final day, minute: final minute?)) {
      _day = dateOnly(day);
      _minute = minute;
    } else if (opensAt != null && _adds) {
      _day = dateOnly(opensAt.day);
      _minute = reminderPresets.first;
      _untimed = true;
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
    _alert =
        !_untimed && (current?.alert ?? atMinute(_day, _minute).isAfter(now));
    _typed = TextEditingController(text: _untimed ? '' : minuteTime(_minute));
    _typed.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _typed.text.length,
    );
    _fieldFocus.addListener(() => setState(() {}));
    _titleFocus.addListener(() => setState(() {}));
    _title.addListener(() => widget.onTitle?.call(_title.text));
    _repeat = widget.repeat;
    if (widget.atRepeat && _repeats) {
      if (_phone) {
        _page = _WhenPage.repeat;
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openRepeatMenu();
        });
      }
    }
  }

  /// Whether what's timed can repeat: a task, or a new task.
  bool get _repeats =>
      widget.kind == WhenFor.task || (_adds && _adding == WhenFor.task);

  /// The rule saved: none for what can't repeat.
  TaskRepeat? get _rule => _repeats ? _repeat : null;

  int get _weekStart => firstWeekday(context);

  /// The date a rule first falls on, from the day picked: the day itself,
  /// or, for a custom week without it, the first that's in it.
  DateTime get _firstDay {
    final rule = _rule;
    if (rule == null || rule.fallsOn(_day)) return _day;
    return rule.onOrAfter(_day) ?? _day;
  }

  Future<void> _openRepeatMenu() async {
    final box = _repeatButton.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final picked = await showRepeatMenu(
      context,
      anchor: box.localToGlobal(Offset.zero) & box.size,
      day: _day,
      weekStart: _weekStart,
      rule: _repeat,
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (picked == 'custom') {
        _page = _WhenPage.custom;
      } else {
        _repeat = repeatChoices(
          _day,
          weekStart: _repeat?.weekStart ?? _weekStart,
        ).firstWhere((c) => c.key == picked).rule;
      }
    });
  }

  @override
  void dispose() {
    _typed.dispose();
    _title.dispose();
    _fieldFocus.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  /// The time picked, or null while a desktop's field holds none.
  int? get _picked =>
      _phone ? (_noTime ? null : _minute) : parseTypedTime(_typed.text);

  /// Whether something new opened on a day with no hour keeps none: a
  /// phone's until a time is picked, a desktop's while its field is empty.
  bool get _noTime =>
      _adds &&
      widget.opensAt != null &&
      widget.opensAt!.minute == null &&
      (_phone ? _untimed : _typed.text.trim().isEmpty);

  /// Whether a reminder would go off in the past: a time without one may sit
  /// anywhere on the calendar.
  bool get _past {
    final minute = _picked;
    return !_noTime &&
        _alert &&
        minute != null &&
        !atMinute(_day, minute).isAfter(widget.now());
  }

  bool get _ready =>
      (_picked != null || _noTime) &&
      !_past &&
      (!_adds || _title.text.trim().isNotEmpty);

  void _save() {
    final minute = _picked;
    if ((minute == null && !_noTime) || (_adds && _title.text.trim().isEmpty)) {
      return;
    }
    if (_past) {
      setState(() {});
      return;
    }
    final alert = _alert && !_noTime;
    if (alert) widget.askPermission();
    widget.onSave((
      kind: _adds ? _adding : widget.kind,
      day: _firstDay,
      minute: _noTime ? null : minute,
      alert: alert,
      title: _adds ? _title.text.trim() : null,
      repeat: _rule,
    ));
  }

  void _pickMinute(int minute) => setState(() {
    final text = minuteTime(minute);
    _minute = minute;
    _untimed = false;
    _wheel = false;
    _typed.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  });

  /// A day picked: a repeat counts from it, and a preset follows it, since
  /// When changes the series.
  void _pickDay(DateTime day) => setState(() {
    final rule = _repeat;
    final preset =
        rule != null && presetOf(rule, _day, weekStart: rule.weekStart) != null;
    _day = dateOnly(day);
    _month = false;
    _repeat = rule?.startingOn(_day, follow: preset);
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

  /// The one line over the buttons, if any: a reminder already past, a note
  /// moving to the day picked, or a task waiting for a later day.
  String? get _line {
    if (_past) return 'That time has passed.';
    final first = _firstDay;
    if (first != _day) return 'First on ${firstOnLabel(first)}';
    final noteDay = widget.noteDay;
    switch (widget.kind) {
      case WhenFor.note:
        if (noteDay == null || dateOnly(noteDay) == _day) return null;
        return 'The note moves to '
            '${reminderDay(_day, today: _today, midSentence: true)}.';
      case WhenFor.task:
        return _day.isAfter(_today)
            ? 'A later day keeps the task under Later until then.'
            : null;
      case WhenFor.added:
        return null;
    }
  }

  /// Today, Tomorrow, then the day picked or the note's own day where it is
  /// past tomorrow, else the day after tomorrow.
  List<DateTime> get _days {
    final tomorrow = DateTime(_today.year, _today.month, _today.day + 1);
    final noteDay = widget.noteDay;
    final third = _day.isAfter(tomorrow)
        ? _day
        : noteDay != null && dateOnly(noteDay).isAfter(tomorrow)
        ? dateOnly(noteDay)
        : DateTime(_today.year, _today.month, _today.day + 2);
    return [_today, tomorrow, third];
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

  /// A chip in the Day or Time row: lit with the grey selected fill, else a
  /// hairline ring (tokens.md:41 keeps the orange fill for buttons and
  /// switches).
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
        color: lit ? palette.selectedBackground : Colors.transparent,
        shape: StadiumBorder(
          side: lit
              ? BorderSide.none
              : BorderSide(
                  color: palette.controlBorder,
                  width: 0.5,
                  strokeAlign: BorderSide.strokeAlignInside,
                ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            height: phone ? 36 : 32,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                style: _text(
                  phone ? 15 : 13,
                  phone ? 20 : 17,
                  lit ? palette.textPrimary : palette.textSecondary,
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
    final extent = phone ? 36.0 : 32.0;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final day in _days)
          _chip(
            key: ValueKey('when-day-${day.month}-${day.day}'),
            label: reminderDay(day, today: _today),
            lit: day == _day,
            onTap: () => _pickDay(day),
          ),
        Tooltip(
          message: 'Another day',
          child: Material(
            key: const ValueKey('when-month'),
            color: _month ? palette.selectedBackground : Colors.transparent,
            shape: CircleBorder(
              side: _month
                  ? BorderSide.none
                  : BorderSide(
                      color: palette.controlBorder,
                      width: 0.5,
                      strokeAlign: BorderSide.strokeAlignInside,
                    ),
            ),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: _openMonth,
              child: SizedBox.square(
                dimension: extent,
                child: Center(
                  child: KapyIcon(
                    ReminderIcons.calendar,
                    size: phone ? 18 : 14,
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

  /// What something new from an empty hour becomes: a task, or a note.
  Widget _addingRow() => Wrap(
    spacing: 6,
    children: [
      for (final (kind, label) in const [
        (WhenFor.task, 'Task'),
        (WhenFor.note, 'Note'),
      ])
        _chip(
          key: ValueKey('when-add-${kind.name}'),
          label: label,
          lit: kind == _adding,
          onTap: () => setState(() => _adding = kind),
        ),
    ],
  );

  Widget _timeChips() {
    final phone = _phone;
    final custom = !_untimed && (_wheel || !reminderPresets.contains(_minute));
    final typed = _picked;
    final canKeepNone =
        _adds && widget.opensAt != null && widget.opensAt!.minute == null;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        if (phone && canKeepNone)
          _chip(
            key: const ValueKey('when-time-none'),
            label: 'No time',
            lit: _untimed,
            onTap: () => setState(() {
              _untimed = true;
              _wheel = false;
            }),
          ),
        for (final minute in reminderPresets)
          _chip(
            key: ValueKey('when-time-$minute'),
            label: chipTime(minute),
            lit: phone
                ? !_untimed && !custom && minute == _minute
                : minute == typed,
            onTap: () => _pickMinute(minute),
          ),
        if (phone)
          _chip(
            key: const ValueKey('when-time-other'),
            label: custom ? chipTime(_minute) : 'Other…',
            lit: custom,
            onTap: () => setState(() {
              _wheel = !_wheel || !custom;
              _untimed = false;
              _month = false;
            }),
          ),
      ],
    );
  }

  /// A desktop's field: 36 tall on the track's fill, ringed in the accent
  /// while it has focus.
  Widget _field({
    required Key key,
    required TextEditingController controller,
    required FocusNode focus,
    required bool autofocus,
    required bool tabular,
    String? hint,
    String? trailing,
  }) {
    final palette = context.palette;
    return Container(
      key: key,
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: palette.trackBackground,
        borderRadius: BorderRadius.circular(AppRadii.group),
        border: focus.hasFocus
            ? Border.all(
                color: palette.accent,
                width: 1.5,
                strokeAlign: BorderSide.strokeAlignInside,
              )
            : null,
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focus,
              contextMenuBuilder: kapyTextFieldMenu,
              autofocus: autofocus,
              cursorColor: palette.accent,
              cursorWidth: 1.5,
              style: _text(14, 18, palette.textPrimary, tabular: tabular),
              decoration: InputDecoration(
                border: InputBorder.none,
                filled: false,
                isCollapsed: true,
                contentPadding: EdgeInsets.zero,
                hintText: hint,
                hintStyle: _text(14, 18, palette.textTertiary),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _save(),
            ),
          ),
          if (trailing != null)
            ExcludeSemantics(
              child: Text(trailing, style: _text(12, 16, palette.textTertiary)),
            ),
        ],
      ),
    );
  }

  /// Remind me and its switch, the whole row the control.
  Widget _remindRow() {
    final palette = context.palette;
    final phone = _phone;
    return MergeSemantics(
      child: Semantics(
        toggled: _alert,
        child: InkWell(
          key: const ValueKey('when-remind'),
          borderRadius: BorderRadius.circular(AppRadii.control),
          onTap: () {
            setState(() => _alert = !_alert);
            Haptics.switched();
          },
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: phone ? 44 : 32),
            child: Row(
              children: [
                KapyIcon(
                  ReminderIcons.bell,
                  size: phone ? 18 : 16,
                  color: palette.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Remind me',
                    style: _text(
                      phone ? 15 : 13,
                      phone ? 20 : 17,
                      palette.textPrimary,
                    ),
                  ),
                ),
                ExcludeFocus(child: SettingsSwitch(value: _alert)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Repeat, between Time and Remind me: the rule on the right, a menu
  /// button on a desktop and a row with › that opens its page on a phone.
  Widget _repeatRow() {
    final palette = context.palette;
    final phone = _phone;
    final label = repeatLabel(_repeat);
    final icon = KapyIcon(
      ReminderIcons.repeat,
      size: phone ? 18 : 16,
      color: palette.textSecondary,
    );
    final name = Text(
      'Repeat',
      style: _text(phone ? 15 : 13, phone ? 20 : 17, palette.textPrimary),
    );
    if (phone) {
      return Semantics(
        button: true,
        label: 'Repeat, $label',
        excludeSemantics: true,
        child: InkWell(
          key: const ValueKey('when-repeat'),
          borderRadius: BorderRadius.circular(AppRadii.control),
          onTap: () => setState(() {
            _page = _WhenPage.repeat;
            _wheel = false;
            _month = false;
          }),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: [
                icon,
                const SizedBox(width: 8),
                name,
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _text(15, 20, palette.textSecondary),
                  ),
                ),
                const SizedBox(width: 4),
                KapyIcon(
                  KapyIcons.chevronRightRounded,
                  size: 16,
                  color: palette.textTertiary,
                ),
              ],
            ),
          ),
        ),
      );
    }
    final words = _repeat != null;
    return SizedBox(
      height: 32,
      child: Row(
        children: [
          icon,
          const SizedBox(width: 8),
          Expanded(child: name),
          Semantics(
            button: true,
            label: 'Repeat, $label',
            excludeSemantics: true,
            child: Material(
              key: _repeatButton,
              color: words ? palette.selectedBackground : Colors.transparent,
              shape: StadiumBorder(
                side: BorderSide(
                  color: palette.controlBorder,
                  strokeAlign: BorderSide.strokeAlignInside,
                ),
              ),
              child: InkWell(
                key: const ValueKey('when-repeat'),
                customBorder: const StadiumBorder(),
                onTap: _openRepeatMenu,
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.only(left: 12, right: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 180),
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _text(
                            13,
                            17,
                            palette.textPrimary,
                            weight: words
                                ? AppWeight.medium
                                : AppWeight.regular,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      KapyIcon(
                        KapyIcons.chevronDownRounded,
                        size: 12,
                        color: palette.textSecondary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// A phone's Repeat page, or Custom on either: in place of When's own.
  Widget _repeatPage() {
    void back() => setState(() => _page = _WhenPage.when);
    if (_page == _WhenPage.custom) {
      return RepeatCustom(
        day: _day,
        today: _today,
        weekStart: _weekStart,
        rule: _repeat,
        phone: _phone,
        onBack: () =>
            setState(() => _page = _phone ? _WhenPage.repeat : _WhenPage.when),
        onDone: (rule) => setState(() {
          _repeat = rule;
          _page = _WhenPage.when;
        }),
      );
    }
    return Column(
      key: const ValueKey('repeat-page'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        RepeatPageHead(
          back: 'When',
          title: 'Repeat',
          onBack: back,
          phone: true,
        ),
        const SizedBox(height: 12),
        RepeatList(
          day: _day,
          weekStart: _repeat?.weekStart ?? _weekStart,
          rule: _repeat,
          onPicked: (rule) => setState(() {
            _repeat = rule;
            _page = _WhenPage.when;
          }),
          onCustom: () => setState(() => _page = _WhenPage.custom),
        ),
      ],
    );
  }

  Widget? _lineText() {
    final line = _line;
    if (line == null) return null;
    final phone = _phone;
    return Text(
      line,
      key: const ValueKey('when-line'),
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
      padding: const EdgeInsets.symmetric(horizontal: 12),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: _phone
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.control),
            )
          : const StadiumBorder(),
      textStyle: _text(
        _phone ? 16 : 13,
        _phone ? 20 : 17,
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

  /// The heading: what something new will be, as its switch says, else
  /// When.
  String get _heading => !_adds
      ? 'When'
      : _adding == WhenFor.note
      ? 'New note'
      : 'New task';

  /// The words on the main button: something new says when it is added,
  /// and a phone's new time says what will happen then; everything else is
  /// Save.
  String get _saveLabel {
    final minute = _picked;
    final rule = _rule;
    String when() => rule != null
        ? '${rule.midSentence} at ${minuteTime(minute!)}'
        : reminderWhen(_day, minute!, today: _today, midSentence: true);
    if (_adds && _noTime) {
      return 'Add ${rule?.midSentence ?? reminderDay(_day, today: _today, midSentence: true)}';
    }
    if (_adds) return minute == null ? 'Add' : 'Add ${when()}';
    if (_phone && widget.current == null) {
      return _alert ? 'Remind me ${when()}' : 'Set for ${when()}';
    }
    return 'Save';
  }

  Widget _sheet(BuildContext context) {
    final palette = context.palette;
    final line = _lineText();
    final bottom = MediaQuery.paddingOf(context).bottom;
    final save = FilledButton(
      key: const ValueKey('when-save'),
      onPressed: _ready ? _save : null,
      style: _button(filled: true, height: 48),
      child: Text(_saveLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    Widget section(String name, Widget body) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name, style: _text(13, 16, palette.textSecondary)),
        const SizedBox(height: 8),
        body,
      ],
    );
    final sheet = Container(
      key: const ValueKey('when-sheet'),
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
            if (_page != _WhenPage.when)
              _repeatPage()
            else ...[
              Semantics(
                header: true,
                child: Text(
                  _heading,
                  style: _text(
                    17,
                    22,
                    palette.textPrimary,
                    weight: AppWeight.semibold,
                  ),
                ),
              ),
              if (_adds) ...[
                const SizedBox(height: 18),
                _field(
                  key: const ValueKey('when-title'),
                  controller: _title,
                  focus: _titleFocus,
                  autofocus: true,
                  tabular: false,
                  hint: 'Title',
                ),
                const SizedBox(height: 10),
                _addingRow(),
              ],
              const SizedBox(height: 18),
              section('Day', _dayRow()),
              if (_month) ...[
                const SizedBox(height: 18),
                DayPicker(
                  month: DateTime(_day.year, _day.month),
                  today: _today,
                  filled: _day,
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
              if (_repeats) ...[const SizedBox(height: 10), _repeatRow()],
              if (!_noTime) ...[const SizedBox(height: 10), _remindRow()],
              if (_alert && !_noTime && widget.notice != null) ...[
                const SizedBox(height: 10),
                widget.notice!,
              ],
              if (line != null) ...[const SizedBox(height: 18), line],
              const SizedBox(height: 18),
              if (_addToCalendar() case final add?) ...[
                add,
                const SizedBox(height: 10),
              ],
              if (widget.current == null)
                save
              else
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        key: const ValueKey('when-remove'),
                        onPressed: widget.onRemove,
                        style: _button(filled: false, height: 48),
                        child: const Text('Remove'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: save),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
    return SheetOverKeyboard(color: palette.cardBackground, child: sheet);
  }

  /// Whether what's on screen differs from the saved [current]: its day,
  /// its time, Remind me or Repeat. Add to calendar hides then, since it
  /// hands over only what's saved.
  bool _changed(({DateTime day, int minute, bool alert}) current) =>
      _day != dateOnly(current.day) ||
      _picked != current.minute ||
      _alert != current.alert ||
      _repeat != widget.repeat;

  /// Add to calendar as a quiet line at the start, for a saved time, shown
  /// only while nothing on screen has changed.
  Widget? _addToCalendar() {
    final add = widget.onAddToCalendar;
    final current = widget.current;
    if (add == null || current == null || _adds || _changed(current)) {
      return null;
    }
    final palette = context.palette;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton.icon(
        key: const ValueKey('when-add-to-calendar'),
        onPressed: add,
        style: TextButton.styleFrom(
          foregroundColor: palette.textSecondary,
          padding: EdgeInsets.symmetric(horizontal: _phone ? 4 : 2),
          minimumSize: Size(0, _phone ? 44 : 28),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: KapyIcon(
          KapyIcons.calendarAddOutlined,
          size: _phone ? 17 : 14,
          color: palette.textSecondary,
        ),
        label: Text(
          addToCalendarLabel,
          style: _text(
            _phone ? 15 : 13,
            _phone ? 20 : 17,
            palette.textSecondary,
          ),
        ),
      ),
    );
  }

  /// F08's popover: 316 wide, 16 in, 14 between its parts.
  Widget _popover(BuildContext context) {
    final palette = context.palette;
    final line = _lineText();
    Widget section(String name, List<Widget> body) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(name, style: _text(12, 16, palette.textTertiary)),
        for (final part in body) ...[const SizedBox(height: 8), part],
      ],
    );
    final parts = <Widget>[
      Semantics(
        header: true,
        child: Text(
          _heading,
          style: _text(13, 17, palette.textPrimary, weight: AppWeight.semibold),
        ),
      ),
      if (_adds)
        _field(
          key: const ValueKey('when-title'),
          controller: _title,
          focus: _titleFocus,
          autofocus: true,
          tabular: false,
          hint: 'Title',
        ),
      if (_adds) _addingRow(),
      section('Day', [_dayRow()]),
      section('Time', [
        _field(
          key: const ValueKey('when-field'),
          controller: _typed,
          focus: _fieldFocus,
          autofocus: !_adds,
          tabular: true,
          hint: _noTime ? 'No time' : null,
          trailing: typedTimeHint(),
        ),
        _timeChips(),
      ]),
      if (_repeats) _repeatRow(),
      if (!_noTime)
        Padding(padding: const EdgeInsets.only(top: 2), child: _remindRow()),
      if (_alert && !_noTime && widget.notice != null) widget.notice!,
      ?line,
      ?_addToCalendar(),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(
          children: [
            if (widget.current != null && !_adds)
              FilledButton(
                key: const ValueKey('when-remove'),
                onPressed: widget.onRemove,
                style: _button(filled: false, height: 32),
                child: const Text('Remove'),
              ),
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton(
                  key: const ValueKey('when-save'),
                  onPressed: _ready ? _save : null,
                  style: _button(filled: true, height: 32),
                  child: Text(
                    _saveLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ],
        ),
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
          child: FloatingGlass(
            key: const ValueKey('when-popover'),
            role: GlassRole.thick,
            look: GlassLook.of(context),
            radius: AppRadii.menu,
            child: Container(
              width: 356,
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
              child: InkLayer(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 14,
                  children: _page == _WhenPage.custom ? [_repeatPage()] : parts,
                ),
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
      key: const ValueKey('when-wheel'),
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
                key: const ValueKey('when-wheel-hour'),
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
                key: const ValueKey('when-wheel-minute'),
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
                  key: const ValueKey('when-wheel-half'),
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
