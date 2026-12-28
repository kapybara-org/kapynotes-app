import 'package:material_ui/material_ui.dart';

import '../../core/region_time.dart';
import '../list_picker_dialog.dart';

/// The times the day's question can be asked at: every half hour.
final List<int> checkInTimes = [for (var m = 0; m < 24 * 60; m += 30) m];

/// [minute] of the day as the person's clock writes it: "9:00 PM", "21:00".
String checkInClock(int minute) =>
    clockTime(DateTime(2000, 1, 1, minute ~/ 60, minute % 60));

/// Asks which time the day's question comes at, with [selected] in view.
/// Null when nothing was picked. A time off the half hour, from an earlier
/// pick, is listed where it falls so it can still be seen as chosen.
Future<int?> pickCheckInTime(BuildContext context, {required int selected}) {
  final options = {...checkInTimes, selected}.toList()..sort();
  return showDialog<int>(
    context: context,
    builder: (context) => ListPickerDialog<int>(
      title: 'Ask at',
      options: options,
      selected: selected,
      label: checkInClock,
      keyFor: (minute) => 'check-in-time-$minute',
    ),
  );
}
