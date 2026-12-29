import 'package:flutter/foundation.dart';

import '../../calendar/calendar_model.dart';

/// The Calendar page's three ways to look at time.
/// Which of the tasks the Calendar's sidebar lists: Tasks' own Today,
/// the ones to plan, or Tasks' Done.
enum CalendarTaskList {
  today('Today'),
  toPlan('To plan'),
  done('Done');

  const CalendarTaskList(this.label);
  final String label;
}

enum CalendarView {
  day('Day'),
  week('Week'),
  month('Month');

  const CalendarView(this.label);
  final String label;
}

/// What Details is open for: a meeting, a task or a note. Tasks and notes are
/// held by id, so Details follows them as they change.
sealed class CalendarPick {
  const CalendarPick();
}

class MeetingPick extends CalendarPick {
  const MeetingPick(this.event);
  final CalendarEvent event;

  @override
  bool operator ==(Object other) =>
      other is MeetingPick && other.event.key == event.key;

  @override
  int get hashCode => event.key.hashCode;
}

class TaskPick extends CalendarPick {
  const TaskPick(this.taskId);
  final String taskId;

  @override
  bool operator ==(Object other) => other is TaskPick && other.taskId == taskId;

  @override
  int get hashCode => taskId.hashCode;
}

class NotePick extends CalendarPick {
  const NotePick(this.noteId);
  final String noteId;

  @override
  bool operator ==(Object other) => other is NotePick && other.noteId == noteId;

  @override
  int get hashCode => noteId.hashCode;
}

/// What one window keeps of the calendar: whether the panel is open beside
/// its notes, what the panel's Details shows, and the Calendar page's view,
/// day, Details and the Day divider.
///
/// Held by the window in memory and never written or synced, so a new window
/// opens with the panel closed and the divider in the middle.
class CalendarMemory extends ChangeNotifier {
  CalendarMemory({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  /// How far across Day's divider sits, as a share of the page.
  static const double defaultDivider = 0.5;
  static const double minDivider = 0.3;
  static const double maxDivider = 0.7;

  bool _panelOpen = false;
  CalendarPick? _panelPick;
  CalendarView _view = CalendarView.day;
  CalendarView? _dayFrom;
  DateTime? _day;
  CalendarPick? _pagePick;
  DateTime? _pickDay;
  double _divider = defaultDivider;
  bool _threeDays = false;
  CalendarTaskList _taskList = CalendarTaskList.today;

  bool get panelOpen => _panelOpen;

  /// The tasks the sidebar lists.
  CalendarTaskList get taskList => _taskList;

  void showTaskList(CalendarTaskList list) {
    if (_taskList == list) return;
    _taskList = list;
    notifyListeners();
  }

  CalendarPick? get panelPick => _panelPick;
  CalendarView get view => _view;

  /// Week or Month, while Day shows a day a click there opened: where one
  /// Escape goes back to (KAP-1049). Null once the view is changed any other
  /// way.
  CalendarView? get dayFrom => _dayFrom;
  CalendarPick? get pagePick => _pagePick;

  /// Where something new made by a click will land while When is open for
  /// it: its day, and its hour or null for none.
  ({DateTime day, int? minute})? get landing => _landing;
  ({DateTime day, int? minute})? _landing;

  void land(({DateTime day, int? minute})? at) {
    if (at == _landing) return;
    _landing = at;
    landingTitle.value = '';
    notifyListeners();
  }

  /// What's typed so far for the new task or note that will land there.
  final ValueNotifier<String> landingTitle = ValueNotifier('');

  @override
  void dispose() {
    landingTitle.dispose();
    super.dispose();
  }

  /// The day the page's pick was opened from, for its way back in Week and
  /// Month; the page's day by default.
  DateTime get pickDay => _pickDay ?? day;
  double get divider => _divider;

  /// Whether Week shows three days from the page's day rather than its
  /// week, as the page sets it in a window too narrow for seven (KAP-1076).
  bool get threeDays => _threeDays;

  /// How many days Week shows, and steps by.
  int get weekDays => _threeDays ? 3 : 7;

  /// Week's name while it shows three days: "3 days", its number held to
  /// its word by a narrow space, as a number and its unit are set, which
  /// also keeps it no wider than "Month" in the view's button.
  static const String threeDaysLabel = '3\u202Fdays';

  /// What [view] is called: Week is [threeDaysLabel] while it shows three.
  String labelOf(CalendarView view) =>
      view == CalendarView.week && _threeDays ? threeDaysLabel : view.label;

  /// The page's day: today until another is picked.
  DateTime get day {
    final day = _day;
    if (day != null) return day;
    final now = _now();
    return DateTime(now.year, now.month, now.day);
  }

  void setPanelOpen(bool open) {
    if (_panelOpen == open) return;
    _panelOpen = open;
    _panelPick = null;
    notifyListeners();
  }

  void togglePanel() => setPanelOpen(!_panelOpen);

  void pickInPanel(CalendarPick? pick) {
    if (_panelPick == pick) return;
    _panelPick = pick;
    notifyListeners();
  }

  void setView(CalendarView view) {
    _dayFrom = null;
    if (_view == view) return;
    _view = view;
    _pagePick = null;
    notifyListeners();
  }

  /// Shows [day] on the page: in Day when [inDay], with [pick]'s Details.
  /// [clicked] is a click on the day in Week or Month, which [dayFrom]
  /// remembers for Escape; Day opened any other way has nowhere to go back.
  void showDay(
    DateTime day, {
    bool inDay = false,
    bool clicked = false,
    CalendarPick? pick,
  }) {
    _day = DateTime(day.year, day.month, day.day);
    if (inDay) {
      _dayFrom = clicked && _view != CalendarView.day ? _view : null;
      _view = CalendarView.day;
    }
    _pagePick = pick;
    notifyListeners();
  }

  /// Opens [pick] in the page's pane, from [on] in Week or Month.
  void pickOnPage(CalendarPick? pick, {DateTime? on}) {
    final day = on == null ? _pickDay : DateTime(on.year, on.month, on.day);
    if (_pagePick == pick && _pickDay == day) return;
    _pagePick = pick;
    _pickDay = pick == null ? null : day;
    notifyListeners();
  }

  /// Moves the page a day, a week (or three days) or a month, as its view
  /// steps.
  void step(int by) {
    final day = this.day;
    _day = switch (_view) {
      CalendarView.day => DateTime(day.year, day.month, day.day + by),
      CalendarView.week => DateTime(
        day.year,
        day.month,
        day.day + weekDays * by,
      ),
      CalendarView.month => DateTime(day.year, day.month + by),
    };
    _pagePick = null;
    notifyListeners();
  }

  void showToday() {
    _day = null;
    _pagePick = null;
    notifyListeners();
  }

  /// Shows three days at a time in Week, or its seven again, as the row
  /// is laid out: those who show it are laid out after it in the same
  /// frame, so it tells no one.
  void fitThreeDays(bool three) => _threeDays = three;

  /// Shows three days at a time in Week, or its seven again.
  void setThreeDays(bool three) {
    if (_threeDays == three) return;
    _threeDays = three;
    notifyListeners();
  }

  void setDivider(double share) {
    final clamped = share.clamp(minDivider, maxDivider).toDouble();
    if (clamped == _divider) return;
    _divider = clamped;
    notifyListeners();
  }
}
