import 'package:material_ui/material_ui.dart';

import '../../calendar/add_to_calendar.dart';
import '../../core/platform.dart';
import '../../core/toast.dart';
import '../calendars_pane.dart';
import '../context_menu.dart';

/// What Add to calendar's button says, wherever it is.
const String addToCalendarLabel = 'Add to calendar';

/// What it says for a task that repeats: only the date shown is added, since
/// no calendar link can carry the repeat.
const String addOnceToCalendarLabel = 'Add once to calendar';

/// [addToCalendarLabel], or [addOnceToCalendarLabel] for a task that
/// [repeats].
String addToCalendarWords({required bool repeats}) =>
    repeats ? addOnceToCalendarLabel : addToCalendarLabel;

/// A task's menu line that hands it to another calendar app: the task
/// stays here, and that calendar gets a copy to save.
const String copyToCalendarLabel = 'Copy to another calendar…';

/// What a toast says when no calendar opened.
const String addToCalendarFailed = "Couldn't open your calendar";

/// Add to calendar: hands [draft] to the person's own calendar, which shows
/// it in its new-event screen to save. A calendar connected in Settings opens
/// straight away; with more than one, or none, a short choice comes first: a
/// menu under [anchor] on a computer, a sheet on a phone.
Future<void> addToCalendar(
  BuildContext context,
  CalendarDraft draft, {
  Rect? anchor,
}) async {
  final handoff = CalendarHandoff.instance;
  final overlay = Overlay.of(context, rootOverlay: true);
  final source = CalendarScope.peek(context);
  final accounts = source == null ? null : await source.connectedAccounts();
  final deviceCanAdd = await handoff.deviceCanAdd();
  final choices = calendarChoices(
    deviceOn: source?.prefs.deviceCalendarsOn ?? false,
    deviceCanAdd: deviceCanAdd,
    accounts: accounts ?? const [],
  );
  if (!context.mounted) return;
  final choice = choices.length == 1
      ? choices.single
      : await _pick(context, choices, anchor);
  if (choice == null) return;
  if (!await handoff.open(choice, draft) && overlay.mounted) {
    Toast.showOn(overlay, addToCalendarFailed, isError: true);
  }
}

String _key(String value) => 'add-to-calendar-$value';

Future<CalendarChoice?> _pick(
  BuildContext context,
  List<CalendarChoice> choices,
  Rect? anchor,
) async {
  final twice = {
    for (final app in CalendarApp.values)
      if (choices.where((c) => c.app == app).length > 1) app,
  };
  final menu = (
    heading: null,
    groups: [
      [
        for (final (index, choice) in choices.indexed)
          KapyMenuAction(
            value: '$index',
            label: choice.label,
            hint: twice.contains(choice.app) ? choice.account : null,
          ),
      ],
    ],
  );
  final String? picked;
  if (!AppPlatform.hasPointer) {
    picked = await showKapyMenuSheet(
      context,
      menu,
      title: addToCalendarLabel,
      key: _key,
      useRootNavigator: true,
    );
  } else {
    final at = anchor ?? _rectOf(context);
    picked = await showKapyContextMenu<String>(
      context: context,
      globalPosition: at == null ? Offset.zero : at.bottomLeft.translate(0, 4),
      avoidGlobalBounds: at,
      useRootNavigator: true,
      items: kapyMenuItems(menu, key: _key),
    );
  }
  final index = int.tryParse(picked ?? '');
  return index == null ? null : choices[index];
}

Rect? _rectOf(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}
