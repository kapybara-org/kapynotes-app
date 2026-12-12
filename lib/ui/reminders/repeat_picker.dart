import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../data/task_repeat.dart';
import '../context_menu.dart';
import '../day_strip.dart';
import '../tag_ui.dart' show PopoverAtPoint;
import '../settings_rows.dart';
import 'reminder_time.dart';

/// One of Repeat's choices: Never (a null rule), or a rule named after the
/// day When has picked.
typedef RepeatChoice = ({String label, TaskRepeat? rule, String key});

/// Repeat's choices for [day]: Never, then the presets, each named after
/// the day, so the person reads the result rather than works it out.
List<RepeatChoice> repeatChoices(DateTime day, {required int weekStart}) => [
  (label: 'Never', rule: null, key: 'never'),
  (label: 'Every day', rule: TaskRepeat.daily(day), key: 'day'),
  (
    label: 'Every weekday',
    rule: TaskRepeat.weekdays(day, weekStart: weekStart),
    key: 'weekday',
  ),
  (
    label: 'Every week on ${TaskRepeat.weekdayName(day.weekday)}',
    rule: TaskRepeat.weekly(day, weekStart: weekStart),
    key: 'week',
  ),
  (
    label: TaskRepeat.monthly(day).short,
    rule: TaskRepeat.monthly(day),
    key: 'month',
  ),
  (
    label: TaskRepeat.yearly(day).short,
    rule: TaskRepeat.yearly(day),
    key: 'year',
  ),
];

/// The preset [rule] is, on [day], or null for a custom one.
RepeatChoice? presetOf(
  TaskRepeat? rule,
  DateTime day, {
  required int weekStart,
}) {
  for (final choice in repeatChoices(
    day,
    weekStart: rule?.weekStart ?? weekStart,
  )) {
    if (choice.rule == rule) return choice;
  }
  return null;
}

/// What Repeat's button says: Never, or the rule in a few words.
String repeatLabel(TaskRepeat? rule) => rule?.short ?? 'Never';

/// A sub-page's top: back to where it came from, and its name.
class RepeatPageHead extends StatelessWidget {
  const RepeatPageHead({
    super.key,
    required this.back,
    required this.title,
    required this.onBack,
    required this.phone,
  });

  final String back;
  final String title;
  final VoidCallback onBack;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SizedBox(
      height: phone ? 44 : 24,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Semantics(
              button: true,
              label: 'Back to $back',
              excludeSemantics: true,
              child: InkWell(
                key: const ValueKey('repeat-back'),
                borderRadius: BorderRadius.circular(AppRadii.control),
                onTap: onBack,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      KapyIcon(
                        KapyIcons.chevronLeftRounded,
                        size: phone ? 18 : 14,
                        color: palette.accent,
                      ),
                      Text(
                        back,
                        style: chromeStyle(
                          weight: AppWeight.regular,
                          size: phone ? 15 : 13,
                          line: phone ? 20 : 17,
                          color: palette.accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Semantics(
            header: true,
            child: Text(
              title,
              style: chromeStyle(
                size: phone ? 17 : 13,
                line: phone ? 22 : 17,
                weight: AppWeight.semibold,
                color: palette.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A phone's Repeat page inside When's sheet: each choice a row with a tick
/// on the one chosen, then Custom… after a hairline.
class RepeatList extends StatelessWidget {
  const RepeatList({
    super.key,
    required this.day,
    required this.weekStart,
    required this.rule,
    required this.onPicked,
    required this.onCustom,
  });

  final DateTime day;
  final int weekStart;
  final TaskRepeat? rule;
  final ValueChanged<TaskRepeat?> onPicked;
  final VoidCallback onCustom;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final preset = presetOf(rule, day, weekStart: weekStart);
    Widget row({
      required Key key,
      required String label,
      required bool chosen,
      required VoidCallback onTap,
      bool more = false,
    }) => Semantics(
      button: true,
      selected: chosen,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: chromeStyle(
                    weight: AppWeight.regular,
                    size: 15,
                    line: 20,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              if (chosen)
                KapyIcon(
                  KapyIcons.checkRounded,
                  size: 18,
                  color: palette.accent,
                ),
              if (more)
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final choice in repeatChoices(day, weekStart: weekStart))
          row(
            key: ValueKey('repeat-${choice.key}'),
            label: choice.label,
            chosen: preset != null && preset.key == choice.key,
            onTap: () => onPicked(choice.rule),
          ),
        Divider(height: 9, thickness: 0.5, color: palette.separator),
        row(
          key: const ValueKey('repeat-custom'),
          label: rule != null && preset == null ? rule!.short : 'Custom…',
          chosen: rule != null && preset == null,
          more: true,
          onTap: onCustom,
        ),
      ],
    );
  }
}

/// Opens Repeat's menu under [anchor], on a desktop: the choices with a
/// tick on the one chosen, and Custom… after a hairline, on When's own
/// fill so nothing under it shows through. Returns the key of the line
/// picked: a choice's, or 'custom'.
Future<String?> showRepeatMenu(
  BuildContext context, {
  required Rect anchor,
  required DateTime day,
  required int weekStart,
  required TaskRepeat? rule,
}) {
  final preset = presetOf(rule, day, weekStart: weekStart);
  final custom = rule != null && preset == null;
  return showKapyPopover<String>(
    context: context,
    barrierLabel: 'Close Repeat',
    pageBuilder: (route, _, _) {
      final palette = route.palette;
      Widget item(String key, String label, bool chosen) => Semantics(
        button: true,
        selected: chosen,
        child: InkWell(
          key: ValueKey('repeat-$key'),
          borderRadius: BorderRadius.circular(AppRadii.control),
          onTap: () => Navigator.of(route).pop(key),
          child: SizedBox(
            height: 32,
            child: Row(
              children: [
                SizedBox(
                  width: 26,
                  child: chosen
                      ? KapyIcon(
                          KapyIcons.checkRounded,
                          size: 14,
                          color: palette.textPrimary,
                        )
                      : null,
                ),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: chromeStyle(
                      size: 13,
                      line: 17,
                      weight: AppWeight.regular,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return CustomSingleChildLayout(
        delegate: PopoverAtPoint(anchor.bottomLeft + const Offset(0, 4)),
        child: Material(
          type: MaterialType.transparency,
          child: Container(
            key: const ValueKey('repeat-menu'),
            width: 232,
            padding: const EdgeInsets.all(4),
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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final choice in repeatChoices(day, weekStart: weekStart))
                  item(choice.key, choice.label, preset?.key == choice.key),
                Divider(height: 9, thickness: 0.5, color: palette.separator),
                item('custom', 'Custom…', custom),
              ],
            ),
          ),
        ),
      );
    },
  );
}

enum _Ends { never, on, after }

/// Custom (a page in When's sheet or popover): every so many days, weeks,
/// months or years; which weekdays; which day of the month; and when it
/// ends. One line says the whole rule in words over Done, the one orange
/// button.
class RepeatCustom extends StatefulWidget {
  const RepeatCustom({
    super.key,
    required this.day,
    required this.today,
    required this.weekStart,
    required this.rule,
    required this.phone,
    required this.onDone,
    required this.onBack,
  });

  /// The day When has picked, which the rule starts on.
  final DateTime day;
  final DateTime today;
  final int weekStart;

  /// The rule to start from; null starts from every week on [day].
  final TaskRepeat? rule;
  final bool phone;
  final ValueChanged<TaskRepeat> onDone;
  final VoidCallback onBack;

  @override
  State<RepeatCustom> createState() => _RepeatCustomState();
}

class _RepeatCustomState extends State<RepeatCustom> {
  late RepeatEvery _every;
  late int _interval;
  late Set<int> _days;
  late bool _nth;
  late _Ends _ends;
  late DateTime _endsOn;
  late int _endsAfter;

  @override
  void initState() {
    super.initState();
    final day = widget.day;
    final rule =
        widget.rule ?? TaskRepeat.weekly(day, weekStart: widget.weekStart);
    _every = rule.every;
    _interval = rule.interval;
    _days = {...?rule.days};
    if (_days.isEmpty) _days = {day.weekday};
    _nth = rule.nth != null;
    _ends = rule.endsOn != null
        ? _Ends.on
        : rule.endsAfter != null
        ? _Ends.after
        : _Ends.never;
    _endsOn = rule.endsOn ?? DateTime(day.year, day.month + 1, day.day);
    _endsAfter = rule.endsAfter ?? 5;
  }

  /// The week of the month [widget.day] falls in: its fifth reads as last.
  MonthWeekday get _weekOfMonth {
    final day = widget.day;
    final last = DateTime(day.year, day.month + 1, 0).day;
    final week = day.day + 7 > last ? -1 : (day.day - 1) ~/ 7 + 1;
    return MonthWeekday(week, day.weekday);
  }

  TaskRepeat get _rule => TaskRepeat(
    every: _every,
    interval: _interval,
    days: _every == RepeatEvery.week ? _days.toList() : null,
    monthDay: _every == RepeatEvery.month && !_nth ? widget.day.day : null,
    nth: _every == RepeatEvery.month && _nth ? _weekOfMonth : null,
    start: widget.day,
    weekStart: widget.rule?.weekStart ?? widget.weekStart,
    endsOn: _ends == _Ends.on ? _endsOn : null,
    endsAfter: _ends == _Ends.after ? _endsAfter : null,
  );

  bool get _phone => widget.phone;

  TextStyle _text(
    double size,
    double line,
    Color color, {
    double weight = AppWeight.regular,
  }) => chromeStyle(
    size: size,
    line: line,
    weight: weight,
    color: color,
    tabular: true,
  );

  Widget _label(String words) => Text(
    words,
    style: _text(
      _phone ? 13 : 12,
      16,
      _phone ? context.palette.textSecondary : context.palette.textTertiary,
    ),
  );

  /// A number with − and + either side of it.
  Widget _stepper({
    required String name,
    required int value,
    required int min,
    required int max,
    required ValueChanged<int> onChanged,
  }) {
    final palette = context.palette;
    final extent = _phone ? 36.0 : 28.0;
    Widget step(String key, KapyIconData icon, String label, int to) {
      final enabled = to >= min && to <= max;
      return Semantics(
        button: true,
        label: label,
        enabled: enabled,
        excludeSemantics: true,
        child: InkWell(
          key: ValueKey('repeat-$name-$key'),
          customBorder: const CircleBorder(),
          onTap: enabled ? () => setState(() => onChanged(to)) : null,
          child: SizedBox.square(
            dimension: extent,
            child: Center(
              child: KapyIcon(
                icon,
                size: _phone ? 16 : 14,
                color: enabled ? palette.textSecondary : palette.textTertiary,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: palette.trackBackground,
        borderRadius: BorderRadius.circular(AppRadii.group),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          step('less', KapyIcons.removeRounded, 'Fewer', value - 1),
          Semantics(
            value: '$value',
            child: SizedBox(
              width: 28,
              child: Text(
                '$value',
                key: ValueKey('repeat-$name'),
                textAlign: TextAlign.center,
                style: _text(
                  _phone ? 15 : 13,
                  _phone ? 20 : 17,
                  palette.textPrimary,
                ),
              ),
            ),
          ),
          step('more', KapyIcons.addRounded, 'More', value + 1),
        ],
      ),
    );
  }

  Widget _segmented<T>(
    String name,
    List<T> options,
    T selected,
    String Function(T) label,
    ValueChanged<T> onSelected,
  ) => SettingsSegmented<T>(
    options: options,
    selected: selected,
    labelFor: label,
    keyFor: (option) => ValueKey('repeat-$name-${label(option)}'),
    onSelected: (option) => setState(() => onSelected(option)),
  );

  /// The week's seven days in the region's order, each a chip whose label
  /// a screen reader and a tooltip give in full, since S and T repeat. One
  /// always stays picked.
  Widget _weekdays() {
    final palette = context.palette;
    final start = widget.rule?.weekStart ?? widget.weekStart;
    final extent = _phone ? 36.0 : 28.0;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (var i = 0; i < 7; i++)
          Builder(
            builder: (context) {
              final weekday = (start - 1 + i) % 7 + 1;
              final name = TaskRepeat.weekdayName(weekday);
              final picked = _days.contains(weekday);
              void toggle() => setState(() {
                if (!picked) {
                  _days.add(weekday);
                } else if (_days.length > 1) {
                  _days.remove(weekday);
                }
              });
              final chip = Semantics(
                button: true,
                selected: picked,
                label: name,
                excludeSemantics: true,
                onTap: toggle,
                child: Material(
                  color: picked
                      ? palette.selectedBackground
                      : Colors.transparent,
                  shape: CircleBorder(
                    side: picked
                        ? BorderSide.none
                        : BorderSide(
                            color: palette.controlBorder,
                            width: 0.5,
                            strokeAlign: BorderSide.strokeAlignInside,
                          ),
                  ),
                  child: InkWell(
                    key: ValueKey('repeat-weekday-$weekday'),
                    customBorder: const CircleBorder(),
                    onTap: toggle,
                    child: SizedBox.square(
                      dimension: extent,
                      child: Center(
                        child: Text(
                          name[0],
                          style: _text(
                            _phone ? 15 : 13,
                            _phone ? 20 : 17,
                            picked
                                ? palette.textPrimary
                                : palette.textSecondary,
                            weight: picked
                                ? AppWeight.medium
                                : AppWeight.regular,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
              return _phone ? chip : Tooltip(message: name, child: chip);
            },
          ),
      ],
    );
  }

  Future<void> _pickEnd() async {
    final day = await showDayPicker(
      context,
      today: widget.today,
      filled: _endsOn,
      firstWeekday: widget.weekStart,
      sheet: _phone,
      title: 'Ends on',
    );
    if (day != null && mounted) {
      setState(() => _endsOn = day.isBefore(widget.day) ? widget.day : day);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = _phone;
    final gap = SizedBox(height: phone ? 18 : 14);
    const kinds = RepeatEvery.values;
    String kindWord(RepeatEvery every) => switch (every) {
      RepeatEvery.day => _interval == 1 ? 'Day' : 'Days',
      RepeatEvery.week => _interval == 1 ? 'Week' : 'Weeks',
      RepeatEvery.month => _interval == 1 ? 'Month' : 'Months',
      RepeatEvery.year => _interval == 1 ? 'Year' : 'Years',
    };
    final nth = _weekOfMonth;
    final rule = _rule;
    final first = rule.onOrAfter(widget.day);
    return Column(
      key: const ValueKey('repeat-custom-page'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RepeatPageHead(
          back: 'Repeat',
          title: 'Custom',
          onBack: widget.onBack,
          phone: phone,
        ),
        gap,
        _label('Every'),
        const SizedBox(height: 8),
        Row(
          children: [
            _stepper(
              name: 'interval',
              value: _interval,
              min: 1,
              max: TaskRepeat.maxInterval,
              onChanged: (n) => _interval = n,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _segmented<RepeatEvery>(
                'every',
                kinds,
                _every,
                kindWord,
                (every) => _every = every,
              ),
            ),
          ],
        ),
        if (_every == RepeatEvery.week) ...[gap, _weekdays()],
        if (_every == RepeatEvery.month) ...[
          gap,
          _segmented<bool>(
            'on',
            const [false, true],
            _nth,
            (byWeekday) => byWeekday
                ? 'On the ${const {1: 'first', 2: 'second', 3: 'third', 4: 'fourth', -1: 'last'}[nth.week]} '
                      '${TaskRepeat.weekdayName(nth.weekday)}'
                : TaskRepeat.monthly(
                    widget.day,
                  ).short.replaceFirst('Every month on', 'On'),
            (byWeekday) => _nth = byWeekday,
          ),
        ],
        gap,
        _label('Ends'),
        const SizedBox(height: 8),
        _segmented<_Ends>(
          'ends',
          _Ends.values,
          _ends,
          (ends) => switch (ends) {
            _Ends.never => 'Never',
            _Ends.on => 'On a date',
            _Ends.after => 'After',
          },
          (ends) => _ends = ends,
        ),
        if (_ends == _Ends.on) ...[
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const ValueKey('repeat-ends-on'),
              onPressed: _pickEnd,
              child: Text(reminderDay(_endsOn, today: widget.today)),
            ),
          ),
        ],
        if (_ends == _Ends.after) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              _stepper(
                name: 'after',
                value: _endsAfter,
                min: 1,
                max: TaskRepeat.maxAfter,
                onChanged: (n) => _endsAfter = n,
              ),
              const SizedBox(width: 8),
              Text(
                _endsAfter == 1 ? 'time' : 'times',
                style: _text(
                  phone ? 15 : 13,
                  phone ? 20 : 17,
                  palette.textSecondary,
                ),
              ),
            ],
          ),
        ],
        gap,
        Text(
          rule.summary,
          key: const ValueKey('repeat-summary'),
          style: _text(phone ? 14 : 12, phone ? 20 : 16, palette.textSecondary),
        ),
        if (first != null && first != widget.day) ...[
          const SizedBox(height: 4),
          Text(
            'First on ${firstOnLabel(first)}',
            key: const ValueKey('repeat-first'),
            style: _text(
              phone ? 14 : 12,
              phone ? 20 : 16,
              palette.textTertiary,
            ),
          ),
        ],
        SizedBox(height: phone ? 18 : 12),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton(
            key: const ValueKey('repeat-done'),
            onPressed: () => widget.onDone(rule),
            style: FilledButton.styleFrom(
              minimumSize: Size(phone ? double.infinity : 0, phone ? 48 : 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
            ),
            child: const Text('Done'),
          ),
        ),
      ],
    );
  }
}

/// "Mon 14 Dec": a first date that isn't the day When picked.
String firstOnLabel(DateTime day) =>
    '${TaskRepeat.weekdayName(day.weekday).substring(0, 3)} ${day.day} '
    '${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][day.month - 1]}';
