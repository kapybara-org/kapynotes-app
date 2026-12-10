import 'package:material_ui/material_ui.dart';

/// The weekday weeks start on and the clock times are written on, for the
/// calendar's days and hours.
///
/// TODO(KAPY-116): once `kapy116/region-clock` is on next/calendar, [of]
/// reads `RegionTime.current.value.firstWeekday` (falling back to the
/// language's, as now) and `RegionTime.clock24`, and listens to
/// `RegionTime.current`. Until then it takes the language's defaults.
@immutable
class CalendarRegion {
  const CalendarRegion({required this.firstWeekday, required this.use24Hour});

  /// The [DateTime.weekday] weeks start on.
  final int firstWeekday;

  /// Whether times read 18:40 rather than 6:40 PM.
  final bool use24Hour;

  /// What a test pins, in place of the device's.
  static CalendarRegion? debugOverride;

  static CalendarRegion of(BuildContext context) {
    final pinned = debugOverride;
    if (pinned != null) return pinned;
    final words = MaterialLocalizations.of(context);
    final first = words.firstDayOfWeekIndex;
    final format = words.timeOfDayFormat(
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return CalendarRegion(
      firstWeekday: first == 0 ? DateTime.sunday : first,
      use24Hour:
          format == TimeOfDayFormat.HH_colon_mm ||
          format == TimeOfDayFormat.H_colon_mm ||
          format == TimeOfDayFormat.HH_dot_mm ||
          format == TimeOfDayFormat.frenchCanadian,
    );
  }

  /// [at]'s time of day: "18:40" or "6:40 PM".
  String time(DateTime at) => minute(at.hour * 60 + at.minute);

  /// A minute after midnight as [time] writes it.
  String minute(int minute) {
    final hour = minute ~/ 60 % 24;
    final mm = (minute % 60).toString().padLeft(2, '0');
    if (use24Hour) return '$hour:$mm';
    return '${_twelve(hour)}:$mm ${hour < 12 ? 'AM' : 'PM'}';
  }

  /// An hour's label down a grid: "9:00", or "9 AM".
  String hour(int hour) => use24Hour
      ? '$hour:00'
      : '${_twelve(hour)} ${hour % 24 < 12 ? 'AM' : 'PM'}';

  /// [from] to [to] on one day: "9:30–9:45", or "11:00 AM–11:45 AM".
  String span(DateTime from, DateTime to) => '${time(from)}–${time(to)}';

  static int _twelve(int hour) => hour % 12 == 0 ? 12 : hour % 12;

  /// The first day of the week [day] is in, at midnight.
  DateTime weekOf(DateTime day) {
    final back = (day.weekday - firstWeekday) % 7;
    return DateTime(day.year, day.month, day.day - back);
  }

  /// The weekdays in order from [firstWeekday].
  List<int> get weekdays => [
    for (var i = 0; i < 7; i++) (firstWeekday - 1 + i) % 7 + 1,
  ];

  @override
  bool operator ==(Object other) =>
      other is CalendarRegion &&
      other.firstWeekday == firstWeekday &&
      other.use24Hour == use24Hour;

  @override
  int get hashCode => Object.hash(firstWeekday, use24Hour);
}
