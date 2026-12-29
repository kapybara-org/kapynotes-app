import 'package:clock/clock.dart';

import '../calendar/calendar_model.dart';
import '../calendar/meeting_notes.dart';
import 'meeting_audio.dart';
import 'meeting_prefs.dart';

/// Browsers on a Mac, by bundle id. With a calendar connected, a call in
/// one counts only while a meeting on it is on: a browser uses the
/// microphone for many things that aren't calls.
const Set<String> macBrowsers = {
  'com.apple.Safari',
  'com.apple.SafariTechnologyPreview',
  'com.google.Chrome',
  'com.google.Chrome.beta',
  'com.google.Chrome.canary',
  'org.chromium.Chromium',
  'org.mozilla.firefox',
  'org.mozilla.firefoxdeveloperedition',
  'com.microsoft.edgemac',
  'com.brave.Browser',
  'company.thebrowser.Browser',
  'com.operasoftware.Opera',
  'com.vivaldi.Vivaldi',
  'app.zen-browser.zen',
};

/// Browsers on Windows, by the lower-case name of their exe, which is what
/// the Windows recorder reports as an app's bundle id.
const Set<String> windowsBrowsers = {
  'chrome.exe',
  'msedge.exe',
  'firefox.exe',
  'brave.exe',
  'opera.exe',
  'opera_gx.exe',
  'vivaldi.exe',
  'arc.exe',
  'zen.exe',
  'chromium.exe',
  'iexplore.exe',
};

/// Browsers on Linux, by the name of the program holding the microphone,
/// which is what the Linux recorder reports as an app's bundle id (the
/// sound server's application.process.binary).
const Set<String> linuxBrowsers = {
  'chrome',
  'google-chrome',
  'google-chrome-stable',
  'google-chrome-beta',
  'google-chrome-unstable',
  'chromium',
  'chromium-browser',
  'firefox',
  'firefox-bin',
  'firefox-esr',
  'librewolf',
  'floorp',
  'waterfox',
  'msedge',
  'microsoft-edge',
  'microsoft-edge-stable',
  'brave',
  'brave-browser',
  'opera',
  'vivaldi',
  'vivaldi-bin',
  'zen',
  'zen-bin',
  'epiphany',
  'WebKitWebProcess',
  'WebKitGPUProcess',
};

/// How early a meeting counts as on: people join a few minutes before.
const Duration meetingEarly = Duration(minutes: 5);

/// What names [event]'s series, and the series of each of its copies in
/// other calendars: a choice made on one occurrence of a repeating meeting
/// is every occurrence's.
Set<String> meetingSeriesKeys(CalendarEvent event) => {
  for (final one in [event, ...event.copies])
    if (one.eventId.isNotEmpty)
      [
        meetingSourceOf(one.kind).name,
        one.calendarId,
        one.eventId,
      ].join('\u0000'),
};

/// The meeting on [events] that is on at [now], or null: a timed one that
/// wasn't cancelled or declined, from [meetingEarly] before its start to its
/// end. With more than one, the one with a call link, then the one that
/// started last.
CalendarEvent? meetingOn(Iterable<CalendarEvent> events, DateTime now) {
  CalendarEvent? best;
  for (final event in events) {
    if (event.allDay ||
        event.cancelled ||
        event.response == CalendarResponse.declined ||
        now.isBefore(event.start.subtract(meetingEarly)) ||
        !now.isBefore(event.end)) {
      continue;
    }
    if (best == null) {
      best = event;
      continue;
    }
    final linked = event.videoLink != null;
    final bestLinked = best.videoLink != null;
    if (linked != bestLinked) {
      if (linked) best = event;
    } else if (event.start.isAfter(best.start)) {
      best = event;
    }
  }
  return best;
}

/// What to do about [call], as the person's choices in [prefs] say, with
/// [meeting] the meeting on their calendar that is on, if any, and
/// [calendarConnected] whether they have a calendar connected at all. Null
/// lets the call be.
///
/// An app turned off never counts. An app the system can't name counts
/// only during a meeting, as does every app when the person chose calendar
/// meetings only, and a browser while a calendar is connected. The
/// meeting's own choice wins over theirs.
MeetingStart? meetingStartFor(
  CallApp call,
  MeetingPrefs prefs, {
  CalendarEvent? meeting,
  bool calendarConnected = true,
}) {
  final id = call.bundleId;
  if (id.isNotEmpty && prefs.app(id)?.on == false) return null;
  final needsMeeting =
      id.isEmpty ||
      ((macBrowsers.contains(id) ||
              windowsBrowsers.contains(id) ||
              linuxBrowsers.contains(id)) &&
          calendarConnected) ||
      prefs.calendarOnly;
  if (needsMeeting && meeting == null) return null;
  final own = meeting == null
      ? null
      : prefs.meetingStart(meetingSeriesKeys(meeting));
  return own ?? prefs.start;
}

/// The rule a [MeetingRecorder] follows: notes [call]'s app in [prefs] as
/// one that used the microphone, reads what is on the calendar now with
/// [readMeetings] and whether one is connected with [calendarConnected],
/// and says what [meetingStartFor] says. A calendar that can't be read
/// counts as no meeting; one that can't be told connected counts as one.
Future<MeetingStart?> Function(CallApp call) meetingRule(
  MeetingPrefs prefs, {
  required Future<List<CalendarEvent>> Function(DateTime from, DateTime to)
  readMeetings,
  Future<bool> Function()? calendarConnected,
}) => (call) async {
  final now = clock.now();
  prefs.sawApp(call.bundleId, call.name, now);
  CalendarEvent? meeting;
  try {
    final events = await readMeetings(
      now.subtract(const Duration(hours: 12)),
      now.add(meetingEarly),
    );
    meeting = meetingOn(events, now);
  } catch (_) {
    meeting = null;
  }
  var connected = true;
  if (meeting == null && calendarConnected != null) {
    try {
      connected = await calendarConnected();
    } catch (_) {
      connected = true;
    }
  }
  return meetingStartFor(
    call,
    prefs,
    meeting: meeting,
    calendarConnected: connected,
  );
};
