import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/add_to_calendar.dart';

/// A [CalendarHandoff] that records what it was asked to open instead of
/// opening anything, installed as the app's own until the test ends.
class RecordingHandoff extends CalendarHandoff {
  RecordingHandoff({this.canAdd = true, this.opens = true});

  bool canAdd;
  bool opens;
  final List<(CalendarChoice, CalendarDraft)> opened = [];

  /// Makes this the handoff the app uses, until the test ends.
  RecordingHandoff install() {
    final before = CalendarHandoff.instance;
    CalendarHandoff.instance = this;
    addTearDown(() => CalendarHandoff.instance = before);
    return this;
  }

  @override
  Future<bool> deviceCanAdd() async => canAdd;

  @override
  Future<bool> open(CalendarChoice choice, CalendarDraft draft) async {
    opened.add((choice, draft));
    return opens;
  }
}
