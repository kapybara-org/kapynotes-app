import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_control.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/ui/meeting_notification.dart';

import '../calendar/calendar_fakes.dart';
import 'fake_meeting_audio.dart';

const _zoom = CallApp(pid: 501, bundleId: 'zoom', name: 'Zoom');

/// The desktop's notification server: what it was asked to show, and the
/// buttons and closing the test makes happen.
class _Notifications implements DesktopNotifications {
  _Notifications([this.caps = const {'actions', 'persistence', 'body'}]);

  final Set<String> caps;
  final shown = <(int, DesktopNotice)>[];
  final closedIds = <int>[];
  bool refuse = false;
  int _next = 1;
  final _actions = StreamController<(int, String)>.broadcast(sync: true);
  final _closed = StreamController<(int, NoticeClosed)>.broadcast(sync: true);
  final _tokens = StreamController<(int, String)>.broadcast(sync: true);
  final _server = StreamController<void>.broadcast(sync: true);
  final _allowedChanges = StreamController<void>.broadcast(sync: true);

  /// GNOME's per-app switch for this app's notifications.
  bool allow = true;

  /// What is on screen now, by number.
  final onScreen = <int, DesktopNotice>{};

  @override
  Future<Set<String>> capabilities() async => caps;

  @override
  Future<int> show(DesktopNotice notice, {int replaces = 0}) async {
    if (refuse) throw StateError('no notification server');
    final id = onScreen.containsKey(replaces) ? replaces : _next++;
    onScreen[id] = notice;
    shown.add((id, notice));
    return id;
  }

  @override
  Future<void> close(int id) async {
    closedIds.add(id);
    onScreen.remove(id);
  }

  @override
  Stream<(int, String)> get actions => _actions.stream;

  @override
  Stream<(int, NoticeClosed)> get closed => _closed.stream;

  @override
  Stream<(int, String)> get activationTokens => _tokens.stream;

  @override
  Stream<void> get serverChanged => _server.stream;

  @override
  Future<bool> allowed() async => allow;

  @override
  Stream<void> get allowedChanged => _allowedChanges.stream;

  /// The person switches this app's notifications off in GNOME's Settings:
  /// what showed is no longer drawn, and nothing says it's closed.
  void switchOff() {
    allow = false;
    _allowedChanges.add(null);
  }

  /// Closed by the desktop or the app itself, by [why].
  void closeAs(NoticeClosed why) {
    final id = currentId;
    onScreen.remove(id);
    _closed.add((id, why));
  }

  /// The server goes, taking what it showed, and [refuse] says whether
  /// another came.
  void serverGone({required bool replaced}) {
    onScreen.clear();
    refuse = !replaced;
    _server.add(null);
  }

  DesktopNotice? get current => onScreen.values.lastOrNull;
  int get currentId => onScreen.keys.last;

  void press(String key) => _actions.add((currentId, key));

  /// A press as GNOME makes it: the token for the window first.
  void pressWithToken(String key, String token) {
    _tokens.add((currentId, token));
    press(key);
  }

  void dismiss() {
    final id = currentId;
    onScreen.remove(id);
    _closed.add((id, NoticeClosed.dismissed));
  }
}

/// A recorder whose recordings are only states: what the notification
/// does to it is what the test reads.
class _Recorder extends MeetingRecorder {
  _Recorder()
    : super(
        audio: FakeMeetingAudio(),
        folders: () => throw StateError('never records here'),
      );

  final log = <String>[];
  MeetingAudioException? refuse;

  /// Holds a Record from starting until completed.
  Completer<void>? hold;

  @override
  Future<void> record({CallApp? call, bool byItself = false}) async {
    log.add('record');
    await hold?.future;
    if (refuse != null) {
      value = const NotRecording();
      throw refuse!;
    }
    final state = value;
    value = Recording(
      call: call ?? (state is Asked ? state.call : null),
      startedAt: clock.now(),
      hearing: MeetingHearing.callAndRoom,
      byItself: byItself,
    );
  }

  @override
  Future<void> pause() async {
    log.add('pause');
    final state = value;
    if (state is Recording) value = state.offTheRecord;
  }

  @override
  Future<void> resume() async {
    log.add('resume');
    final state = value;
    if (state is OffTheRecord) value = state.onTheRecord;
  }

  @override
  Future<void> stop() async {
    log.add('stop');
    value = const Ended(EndReason.stopped, null);
  }

  @override
  Future<void> stopAndDelete() async {
    log.add('stopAndDelete');
    value = const Ended(EndReason.deleted, null);
  }
}

void main() {
  late MeetingPrefs prefs;
  late _Recorder recorder;
  late MeetingControl control;
  late _Notifications notifications;
  late MeetingNotification notification;
  late List<String> opened;

  void make(FakeAsync time) {
    opened = [];
    prefs = MeetingPrefs(MemoryLocalStore());
    recorder = _Recorder();
    control = MeetingControl(
      recorder: recorder,
      prefs: prefs,
      copy: (_) async {},
    );
    notifications = _Notifications();
    notification = MeetingNotification(
      control: control,
      notifications: notifications,
      openNote: (id) => opened.add('open $id'),
      shareNote: (id) => opened.add('share $id'),
      activate: (token) async => opened.add('token $token'),
    );
    time.flushMicrotasks();
  }

  void dispose(FakeAsync time) {
    notification.dispose();
    control.dispose();
    recorder.dispose();
    time.flushMicrotasks();
  }

  group('the one switch', () {
    test(
      'notifications stand in only with buttons and kept notifications',
      () async {
        expect(await MeetingNotification.canShow(_Notifications()), isTrue);
        for (final caps in [
          {'actions', 'body'},
          {'persistence', 'body'},
          <String>{},
        ]) {
          expect(
            await MeetingNotification.canShow(_Notifications(caps)),
            isFalse,
          );
        }
      },
    );

    test('the window where the desktop lets it be placed, else a '
        'notification, else nowhere', () async {
      Future<bool> yes() async => true;
      Future<bool> no() async => false;
      expect(
        await meetingSurface(panel: yes, notifications: _Notifications()),
        MeetingSurface.panel,
      );
      expect(
        await meetingSurface(panel: no, notifications: _Notifications()),
        MeetingSurface.notification,
      );
      expect(
        await meetingSurface(
          panel: no,
          notifications: _Notifications({'body'}),
        ),
        MeetingSurface.none,
      );
      expect(await meetingSurface(panel: no), MeetingSurface.none);
    });
  });

  group('hearing nothing', () {
    test('a recording hearing nothing yet says so; one that heard nothing '
        'says why it isn’t kept, true to what it recorded', () {
      fakeAsync((time) {
        make(time);
        const live = ControlLive(
          offTheRecord: false,
          time: Duration(seconds: 12),
          open: true,
          menu: false,
          lineCopied: false,
          meeting: null,
          roomOnly: false,
          callSilent: true,
          nothingHeard: true,
        );
        expect(notification.noticeFor(live)!.body, 'Not hearing anything yet');
        final both = notification.noticeFor(
          const ControlDeleted(nothingHeard: true),
        )!;
        expect(both.title, 'Nothing was heard');
        expect(
          both.body,
          'Your microphone and this computer’s sound were silent the whole '
          'time, so the recording isn’t kept.',
        );
        expect(both.transient, isTrue);
        expect(
          notification
              .noticeFor(
                const ControlDeleted(nothingHeard: true, onlyMicrophone: true),
              )!
              .body,
          'Your microphone was silent the whole time, so the recording isn’t '
          'kept.',
        );
        expect(
          notification.noticeFor(const ControlDeleted())!.title,
          'Deleted',
        );
        dispose(time);
      });
    });
  });

  group('the question', () {
    test(
      'where this computer can\u2019t write down the meeting\u2019s language, '
      'the question and the recording say so in the control\u2019s words',
      () {
        fakeAsync((time) {
          make(time);
          const asking = ControlAsking(_zoom, null, unwritten: 'fr');
          expect(
            notification.noticeFor(asking)!.body,
            'Recorded on this computer\nThis computer can\u2019t write down '
            'French',
          );
          expect(
            notification.noticeFor(const ControlAsking(_zoom, null))!.body,
            'Written down on this computer',
          );
          expect(
            notification
                .noticeFor(
                  const ControlAsking(_zoom, null, recordedOnly: true),
                )!
                .body,
            'Recorded on this computer',
            reason: 'nothing written down at all: no language to blame',
          );
          const started = ControlStarted(
            byItself: false,
            line: null,
            meeting: null,
            recorded: Duration.zero,
            unwritten: 'fr',
          );
          expect(
            notification.noticeFor(started)!.body,
            'This computer can\u2019t write down French',
          );
          const byItself = ControlStarted(
            byItself: true,
            line: null,
            meeting: null,
            recorded: Duration.zero,
            unwritten: 'fr',
          );
          expect(
            notification.noticeFor(byItself)!.body,
            'Started by itself: this meeting is set to record\n'
            'This computer can\u2019t write down French',
          );
          const live = ControlLive(
            offTheRecord: false,
            time: Duration(minutes: 3),
            open: false,
            menu: false,
            lineCopied: false,
            meeting: null,
            roomOnly: false,
            callSilent: false,
            unwritten: 'fr',
          );
          expect(
            notification.noticeFor(live)!.body,
            'This computer can\u2019t write down French',
          );
          dispose(time);
        });
      },
    );

    test('a meeting with people asks in one line, the longest the control '
        'has: a notification wraps', () {
      fakeAsync((time) {
        make(time);
        final meeting = CalendarEvent(
          kind: CalendarKind.google,
          accountId: 'a',
          calendarId: 'c',
          eventId: 'sync',
          title: 'Design sync',
          start: DateTime(2026, 12, 28, 10),
          end: DateTime(2026, 12, 28, 10, 30),
          attendees: const [
            CalendarPerson(name: 'Sanjay Rao', self: true),
            CalendarPerson(name: 'Arjun Mehta'),
            CalendarPerson(name: 'Priya Shah'),
          ],
        );
        final notice = notification.noticeFor(ControlAsking(_zoom, meeting))!;
        expect(notice.title, 'Design sync');
        expect(notice.body, 'Arjun and Priya · written down on this computer');
        dispose(time);
      });
    });

    test('a call asks with Not now and Record, in the control’s words', () {
      fakeAsync((time) {
        make(time);
        expect(notifications.shown, isEmpty);
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        final notice = notifications.current!;
        expect(notice.title, 'A call in Zoom');
        expect(notice.body, 'Written down on this computer');
        expect(notice.actions, [('not-now', 'Not now'), ('record', 'Record')]);
        expect(notice.urgency, NoticeUrgency.critical);
        expect(notice.resident, isFalse);
        dispose(time);
      });
    });

    test('the question is taken back when its call ends', () {
      fakeAsync((time) {
        make(time);
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        expect(notifications.onScreen, hasLength(1));
        recorder.value = const NotRecording();
        time.flushMicrotasks();
        expect(notifications.onScreen, isEmpty);
        expect(recorder.log, isEmpty);
        dispose(time);
      });
    });

    test('Not now lets the call be, and the notice goes', () {
      fakeAsync((time) {
        make(time);
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        notifications.press('not-now');
        time.flushMicrotasks();
        expect(recorder.value, isA<NotRecording>());
        expect(notifications.onScreen, isEmpty);
        expect(recorder.log, isEmpty);
        dispose(time);
      });
    });

    test('closing the question is Not now: nothing records', () {
      fakeAsync((time) {
        make(time);
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        notifications.dismiss();
        time.flushMicrotasks();
        expect(recorder.value, isA<NotRecording>());
        expect(recorder.log, isEmpty);
        dispose(time);
      });
    });

    test('a desktop that closes the question as Record is pressed still '
        'records', () {
      fakeAsync((time) {
        make(time);
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        notifications.press('record');
        notifications.dismiss();
        time.flushMicrotasks();
        expect(recorder.value, isA<Recording>());
        expect(notifications.current!.title, startsWith('Recording'));
        dispose(time);
      });
    });
  });

  group('recording', () {
    test('Still in the call? that can no longer be seen stops the recording, '
        'as an unseen recording does', () {
      fakeAsync((time) {
        make(time);
        unawaited(recorder.record(call: _zoom));
        time.flushMicrotasks();
        recorder.value = (recorder.value as Recording).copyWith(
          stillThere: true,
        );
        time.flushMicrotasks();
        expect(notifications.current!.title, 'Still in the call?');
        notifications.switchOff();
        time.flushMicrotasks();
        expect(recorder.log, ['record', 'stop']);
        dispose(time);
      });
    });

    test('nobody heard for a while: Still in the call?, with Stop and Keep '
        'recording, kept up as the recording is; Keep recording goes back to '
        'it', () {
      fakeAsync((time) {
        make(time);
        unawaited(recorder.record(call: _zoom));
        time.flushMicrotasks();
        recorder.value = (recorder.value as Recording).copyWith(
          stillThere: true,
        );
        time.flushMicrotasks();
        final asked = notifications.current!;
        expect(asked.title, 'Still in the call?');
        final stops = clockTime((control.face as ControlStillThere).stopsAt);
        expect(
          asked.body,
          'Nobody has been heard for 10 minutes. Recording stops at $stops.',
        );
        expect(asked.actions.map((a) => a.$2), ['Stop', 'Keep recording']);
        expect(asked.urgency, NoticeUrgency.critical);
        expect(asked.resident, isTrue);
        notifications.dismiss();
        time.flushMicrotasks();
        expect(notifications.current!.title, 'Still in the call?');
        notifications.press('keep-recording');
        time.flushMicrotasks();
        expect(notifications.current!.title, 'Recording');
        expect(recorder.log, ['record']);
        dispose(time);
      });
    });

    test('a recording stays, never expiring, with Off the record and Stop, '
        'and no clock: GNOME keeps the title in its list, and screen '
        'readers would read it again each second. It asks nothing, so it '
        'isn\'t critical: its banner goes after its seconds and leaves it in '
        'the list, never over the window\'s top (KAP-1092)', () {
      fakeAsync((time) {
        make(time);
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        final id = notifications.currentId;
        notifications.press('record');
        time.flushMicrotasks();
        var notice = notifications.current!;
        // A new notification in the question's place, not the question
        // changed: GNOME keeps a banner as it first came, so a critical one
        // turned normal would stay over the window's top (KAP-1092).
        expect(notifications.currentId, isNot(id));
        expect(notifications.onScreen, hasLength(1), reason: 'in its place');
        expect(recorder.value, isA<Recording>(), reason: 'not stopped');
        expect(notice.title, 'Recording');
        expect(notice.actions, [
          ('off-the-record', 'Off the record'),
          ('stop', 'Stop'),
        ]);
        expect(notice.urgency, NoticeUrgency.normal);
        expect(notice.resident, isTrue);
        time.elapse(MeetingControl.startedFor + const Duration(seconds: 1));
        expect(notifications.current!.urgency, NoticeUrgency.normal);
        final sent = notifications.shown.length;
        time.elapse(const Duration(seconds: 12));
        notice = notifications.current!;
        expect(notice.title, 'Recording');
        expect(notifications.shown, hasLength(sent), reason: 'not re-sent');
        expect(notifications.onScreen, hasLength(1));
        dispose(time);
      });
    });

    test('Off the record, Resume and Stop do what the control’s do', () {
      fakeAsync((time) {
        make(time);
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        notifications.press('record');
        time.flushMicrotasks();
        notifications.press('off-the-record');
        time.elapse(const Duration(seconds: 3));
        final off = notifications.current!;
        expect(recorder.value, isA<OffTheRecord>());
        expect(off.title, 'Off the record');
        expect(off.body, 'Nothing is recorded');
        expect(off.actions, [('resume', 'Resume'), ('stop', 'Stop')]);
        notifications.press('resume');
        time.flushMicrotasks();
        expect(recorder.value, isA<Recording>());
        notifications.press('stop');
        time.flushMicrotasks();
        expect(recorder.log, ['record', 'pause', 'resume', 'stop']);
        expect(notifications.onScreen, isEmpty);
        dispose(time);
      });
    });

    test('a recording that started by itself says so, with Don’t record', () {
      fakeAsync((time) {
        make(time);
        prefs.offerChatLine = false;
        unawaited(recorder.record(call: _zoom, byItself: true));
        time.flushMicrotasks();
        final notice = notifications.current!;
        expect(notice.title, 'Recording');
        expect(notice.body, 'Started by itself: this meeting is set to record');
        expect(notice.actions.first, ('dont-record', 'Don’t record'));
        expect(notice.resident, isTrue);
        notifications.press('dont-record');
        time.flushMicrotasks();
        expect(recorder.log.last, 'stopAndDelete');
        expect(notifications.current!.title, 'Deleted');
        expect(notifications.current!.transient, isTrue);
        dispose(time);
      });
    });

    test('dismissed, a recording’s notice comes straight back, each time '
        'the person closes it', () {
      fakeAsync((time) {
        make(time);
        unawaited(recorder.record(call: _zoom));
        time.flushMicrotasks();
        for (var i = 0; i < 3; i++) {
          time.elapse(MeetingNotification.keptFor);
          notifications.dismiss();
          time.flushMicrotasks();
          expect(notifications.onScreen, hasLength(1));
          expect(notifications.current!.title, startsWith('Recording'));
        }
        expect(recorder.value, isA<Recording>());
        dispose(time);
      });
    });
  });

  group('never unseen', () {
    test('a question that can’t be shown is let be: nothing records', () {
      fakeAsync((time) {
        make(time);
        notifications.refuse = true;
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        expect(recorder.value, isA<NotRecording>());
        expect(recorder.log, isEmpty);
        dispose(time);
      });
    });

    test('a recording that started by itself and can’t be shown is thrown '
        'away', () {
      fakeAsync((time) {
        make(time);
        notifications.refuse = true;
        unawaited(recorder.record(call: _zoom, byItself: true));
        time.flushMicrotasks();
        expect(recorder.log, ['record', 'stopAndDelete']);
        expect(recorder.value, isA<Ended>());
        dispose(time);
      });
    });

    test('a recording the person started is stopped and kept when its '
        'notice can no longer be shown', () {
      fakeAsync((time) {
        make(time);
        unawaited(recorder.record(call: _zoom));
        time.flushMicrotasks();
        expect(recorder.value, isA<Recording>());
        notifications.serverGone(replaced: false);
        time.flushMicrotasks();
        expect(recorder.log, ['record', 'stop']);
        expect((recorder.value as Ended).reason, EndReason.stopped);
        dispose(time);
      });
    });

    test('a notification server that restarts shows the recording again at '
        'once', () {
      fakeAsync((time) {
        make(time);
        unawaited(recorder.record(call: _zoom));
        time.flushMicrotasks();
        expect(notifications.onScreen, hasLength(1));
        notifications.serverGone(replaced: true);
        time.flushMicrotasks();
        expect(notifications.current!.title, 'Recording');
        expect(notifications.current!.resident, isTrue);
        expect(recorder.value, isA<Recording>());
        dispose(time);
      });
    });

    test('dismissed while the server is gone: stopped, not left unseen', () {
      fakeAsync((time) {
        make(time);
        unawaited(recorder.record(call: _zoom));
        time.flushMicrotasks();
        notifications.refuse = true;
        notifications.dismiss();
        time.flushMicrotasks();
        expect(recorder.log, ['record', 'stop']);
        dispose(time);
      });
    });
  });

  test('a recording that couldn’t start says why, in the control’s words, '
      'and goes', () {
    fakeAsync((time) {
      make(time);
      recorder.refuse = const MeetingAudioException(MeetingAudioError.noSpace);
      recorder.value = const Asked(_zoom);
      time.flushMicrotasks();
      notifications.press('record');
      time.flushMicrotasks();
      final notice = notifications.current!;
      expect(notice.title, 'Couldn’t start recording');
      expect(notice.body, startsWith('There isn’t enough space left on'));
      expect(notice.body, endsWith('Nothing was recorded.'));
      expect(notice.transient, isTrue);
      notifications.dismiss();
      time.flushMicrotasks();
      expect(control.face, isA<ControlHidden>());
      dispose(time);
    });
  });

  group('after the call', () {
    const ready = NotesReady(
      noteId: 'n1',
      title: 'Weekly design sync',
      length: Duration(minutes: 31),
      todos: 2,
      holds: NotesHold.notes,
    );

    test('Writing, updated in place, then Notes are ready with Open, kept '
        'up with its button showing', () {
      fakeAsync((time) {
        make(time);
        control.writing('Weekly design sync', const Duration(minutes: 2));
        time.flushMicrotasks();
        var notice = notifications.current!;
        final id = notifications.currentId;
        expect(notice.title, 'Writing the notes');
        expect(notice.body, 'Weekly design sync · about 2 min');
        expect(notice.actions, isEmpty);
        expect(notice.urgency, NoticeUrgency.normal);
        control.ready(ready);
        time.flushMicrotasks();
        notice = notifications.current!;
        // Critical after normal: a new notification in Writing's place,
        // whose banner comes forward with its buttons.
        expect(notifications.currentId, isNot(id));
        expect(notifications.onScreen, hasLength(1), reason: 'in its place');
        expect(notice.title, 'Notes are ready');
        expect(notice.body, 'Weekly design sync · 31 min · 2 to-dos');
        expect(notice.actions, [('share', 'Share'), ('open', 'Open')]);
        expect(notice.urgency, NoticeUrgency.critical);
        dispose(time);
      });
    });

    test('Open hands the window the desktop’s token, then brings the note '
        'forward, and the notice goes', () {
      fakeAsync((time) {
        make(time);
        control.ready(ready);
        time.flushMicrotasks();
        notifications.pressWithToken('open', 'gnome-token-1');
        time.flushMicrotasks();
        expect(opened, ['token gnome-token-1', 'open n1']);
        expect(control.face, isA<ControlHidden>());
        expect(notifications.onScreen, isEmpty);
        dispose(time);
      });
    });

    test('Share hands the window the token, then opens the note with its '
        'Share', () {
      fakeAsync((time) {
        make(time);
        control.ready(ready);
        time.flushMicrotasks();
        notifications.pressWithToken('share', 'gnome-token-2');
        time.flushMicrotasks();
        expect(opened, ['token gnome-token-2', 'share n1']);
        expect(control.face, isA<ControlHidden>());
        dispose(time);
      });
    });

    test('Open without a token still opens the note', () {
      fakeAsync((time) {
        make(time);
        control.ready(ready);
        time.flushMicrotasks();
        notifications.press('open');
        time.flushMicrotasks();
        expect(opened, ['open n1']);
        dispose(time);
      });
    });

    test('closing Notes are ready closes it, opening nothing', () {
      fakeAsync((time) {
        make(time);
        control.ready(ready);
        time.flushMicrotasks();
        notifications.dismiss();
        time.flushMicrotasks();
        expect(control.face, isA<ControlHidden>());
        expect(opened, isEmpty);
        dispose(time);
      });
    });

    test('Notes are ready is taken back when the control’s time for it is '
        'up', () {
      fakeAsync((time) {
        make(time);
        control.ready(ready);
        time.flushMicrotasks();
        expect(notifications.onScreen, hasLength(1));
        time.elapse(MeetingControl.readyFor + const Duration(seconds: 1));
        expect(notifications.onScreen, isEmpty);
        dispose(time);
      });
    });

    test('Writing closed stays closed until Notes are ready', () {
      fakeAsync((time) {
        make(time);
        control.writing('Weekly design sync', const Duration(minutes: 3));
        time.flushMicrotasks();
        notifications.dismiss();
        time.elapse(const Duration(minutes: 1, seconds: 5));
        expect(notifications.onScreen, isEmpty);
        control.ready(ready);
        time.flushMicrotasks();
        expect(notifications.current!.title, 'Notes are ready');
        dispose(time);
      });
    });
  });

  group('what GNOME won’t show', () {
    test(
      'notifications switched off for this app: they can’t stand in',
      () async {
        final off = _Notifications()..allow = false;
        expect(await MeetingNotification.canShow(off), isFalse);
      },
    );

    test('switched off while recording: the notice goes and the recording '
        'stops, kept', () {
      fakeAsync((time) {
        make(time);
        unawaited(recorder.record(call: _zoom));
        time.flushMicrotasks();
        expect(notifications.onScreen, hasLength(1));
        notifications.switchOff();
        time.flushMicrotasks();
        expect(notifications.onScreen, isEmpty);
        expect(recorder.log, ['record', 'stop']);
        dispose(time);
      });
    });

    test('switched off before a call: its question isn’t sent, and the call '
        'is let be', () {
      fakeAsync((time) {
        make(time);
        notifications.allow = false;
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        expect(notifications.shown, isEmpty);
        expect(recorder.value, isA<NotRecording>());
        dispose(time);
      });
    });

    test('a recording’s notice the desktop closes again as soon as it comes '
        'back: stopped, not shown forever', () {
      fakeAsync((time) {
        make(time);
        unawaited(recorder.record(call: _zoom));
        time.flushMicrotasks();
        notifications.dismiss();
        time.flushMicrotasks();
        expect(notifications.current!.title, 'Recording', reason: 'back once');
        expect(recorder.log, ['record']);
        notifications.closeAs(NoticeClosed.expired);
        time.flushMicrotasks();
        expect(recorder.log, ['record', 'stop']);
        dispose(time);
      });
    });

    test('dismissed twice by the person within a second: back again, still '
        'recording', () {
      fakeAsync((time) {
        make(time);
        unawaited(recorder.record(call: _zoom));
        time.flushMicrotasks();
        notifications.dismiss();
        time.elapse(const Duration(seconds: 1));
        notifications.dismiss();
        time.flushMicrotasks();
        expect(notifications.current!.title, 'Recording');
        expect(recorder.log, ['record']);
        dispose(time);
      });
    });

    test('dismissed again faster than anyone could: stopped, not shown '
        'forever', () {
      fakeAsync((time) {
        make(time);
        unawaited(recorder.record(call: _zoom));
        time.flushMicrotasks();
        notifications.dismiss();
        time.elapse(const Duration(milliseconds: 100));
        notifications.dismiss();
        time.flushMicrotasks();
        expect(recorder.log, ['record', 'stop']);
        dispose(time);
      });
    });

    test(
      'closed again long after it came back: back again, still recording',
      () {
        fakeAsync((time) {
          make(time);
          unawaited(recorder.record(call: _zoom));
          time.flushMicrotasks();
          notifications.dismiss();
          time.elapse(MeetingNotification.keptFor + const Duration(seconds: 1));
          notifications.dismiss();
          time.flushMicrotasks();
          expect(notifications.current!.title, 'Recording');
          expect(recorder.log, ['record']);
          dispose(time);
        });
      },
    );

    test('the question closed by the desktop as Record is pressed, before '
        'the recording has started, is no Not now', () {
      fakeAsync((time) {
        make(time);
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        recorder.hold = Completer<void>();
        notifications.press('record');
        notifications.dismiss();
        time.flushMicrotasks();
        expect(recorder.value, isA<Asked>(), reason: 'not declined');
        recorder.hold!.complete();
        time.flushMicrotasks();
        expect(recorder.value, isA<Recording>());
        dispose(time);
      });
    });

    test('a question closed by the app’s own call is no Not now', () {
      fakeAsync((time) {
        make(time);
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        notifications.closeAs(NoticeClosed.closedByApp);
        time.flushMicrotasks();
        expect(recorder.value, isA<Asked>());
        dispose(time);
      });
    });

    test('Writing closed stays closed when its estimate changes', () {
      fakeAsync((time) {
        make(time);
        control.writing('Weekly design sync', const Duration(minutes: 3));
        time.flushMicrotasks();
        notifications.dismiss();
        time.flushMicrotasks();
        control.writing('Weekly design sync', const Duration(minutes: 1));
        time.flushMicrotasks();
        expect(notifications.onScreen, isEmpty);
        dispose(time);
      });
    });
  });
}
