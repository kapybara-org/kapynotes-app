import 'package:flutter/foundation.dart';

import '../../calendar/calendar_model.dart';

/// The Calendar page's three ways to look at time.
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

  bool get panelOpen => _panelOpen;
  CalendarPick? get panelPick => _panelPick;
  CalendarView get view => _view;

  /// Week or Month, while Day shows a day a click there opened: where one
  /// Escape goes back to (KAP-1049). Null once the view is changed any other
  /// way.
  CalendarView? get dayFrom => _dayFrom;
  CalendarPick? get pagePick => _pagePick;

  /// The day the page's pick was opened from, for its way back in Week and
  /// Month; the page's day by default.
  DateTime get pickDay => _pickDay ?? day;
  double get divider => _divider;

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

  /// Moves the page a day, a week or a month, as its view steps.
  void step(int by) {
    final day = this.day;
    _day = switch (_view) {
      CalendarView.day => DateTime(day.year, day.month, day.day + by),
      CalendarView.week => DateTime(day.year, day.month, day.day + 7 * by),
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

  void setDivider(double share) {
    final clamped = share.clamp(minDivider, maxDivider).toDouble();
    if (clamped == _divider) return;
    _divider = clamped;
    notifyListeners();
  }
}
