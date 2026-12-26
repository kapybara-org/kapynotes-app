import 'package:flutter/foundation.dart';

import 'system_region.dart';

/// How the device is set to show a week and a time of day: the weekday weeks
/// start on and whether the clock runs to 24 hours.
///
/// Both are the person's own settings, which Flutter does not pass on.
/// `MaterialLocalizations.firstDayOfWeekIndex` comes from the language, so a
/// Mac set to English (US) whose week starts on Monday still says Sunday, and
/// `MediaQuery.alwaysUse24HourFormat` is only ever set on phones. So each
/// platform reads its own settings behind the region channel's `time` method:
/// Region on macOS and iOS, Regional preferences and the 24-hour switch on
/// Android, the regional format on Windows, and LC_TIME with GNOME's clock
/// format on Linux.
///
/// A field the platform will not answer stays null, and the callers keep
/// today's look: the language's week and the 24-hour clock.
@immutable
class RegionTime {
  const RegionTime({this.firstWeekday, this.use24Hour});

  /// The [DateTime.weekday] weeks start on, or null where the platform did not
  /// say.
  final int? firstWeekday;

  /// Whether times read 18:40 rather than 6:40 PM, or null where the platform
  /// did not say.
  final bool? use24Hour;

  /// What the app shows by now. Starts empty, which is the look every golden
  /// pins, and changes only through [refresh] — or a test setting it.
  static final ValueNotifier<RegionTime> current = ValueNotifier(
    const RegionTime(),
  );

  /// Whether a time of day is written on the 24-hour clock.
  static bool get clock24 => current.value.use24Hour ?? true;

  /// Asks the platform again and publishes the answer when it differs. Called
  /// at start and whenever the settings may have moved under the app: coming
  /// back to the foreground and a change of locale.
  static Future<void> refresh() async {
    final read = await RegionTime.read();
    if (read != current.value) current.value = read;
  }

  /// The platform's answer, with anything out of range dropped. Never throws:
  /// a missing handler, a platform error and a test with no binding behind
  /// the channel all mean nobody said.
  static Future<RegionTime> read() async {
    try {
      final answer = await SystemRegion.channel
          .invokeMapMethod<String, Object?>('time');
      if (answer == null) return const RegionTime();
      final weekday = answer['firstWeekday'];
      final use24Hour = answer['use24Hour'];
      return RegionTime(
        firstWeekday:
            weekday is int &&
                weekday >= DateTime.monday &&
                weekday <= DateTime.sunday
            ? weekday
            : null,
        use24Hour: use24Hour is bool ? use24Hour : null,
      );
    } catch (_) {
      return const RegionTime();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is RegionTime &&
      other.firstWeekday == firstWeekday &&
      other.use24Hour == use24Hour;

  @override
  int get hashCode => Object.hash(firstWeekday, use24Hour);
}

/// [shown]'s time of day as the device's clock writes it: "18:40" or
/// "6:40 PM". Every time the app writes goes through here. [padHour] keeps the
/// leading zero the 24-hour clock has always had in dated lines ("09:05");
/// the 12-hour clock never has one.
///
/// A plain space before AM and PM, where newer CLDR data has a narrow
/// no-break space: the app's fonts are not known to draw that one.
String clockTime(DateTime shown, {bool padHour = false}) {
  final minute = shown.minute.toString().padLeft(2, '0');
  if (RegionTime.clock24) {
    final hour = shown.hour.toString();
    return '${padHour ? hour.padLeft(2, '0') : hour}:$minute';
  }
  final hour = shown.hour % 12 == 0 ? 12 : shown.hour % 12;
  return '$hour:$minute ${shown.hour < 12 ? 'AM' : 'PM'}';
}
