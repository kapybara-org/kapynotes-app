import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/meetings/call_sense.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_control.dart';
import 'package:kapy_notes/meetings/meeting_language.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';

import '../calendar/calendar_fakes.dart';
import 'fake_meeting_audio.dart';

const _zoom = CallApp(pid: 501, bundleId: 'us.zoom.xos', name: 'zoom.us');
const _meet = CallApp(
  pid: 502,
  bundleId: 'com.google.Chrome',
  name: 'Google Chrome',
);

final _standup = CalendarEvent(
  kind: CalendarKind.google,
  accountId: 'a',
  calendarId: 'c',
  eventId: 'standup',
  title: 'Standup',
  start: DateTime(2026, 12, 26, 10),
  end: DateTime(2026, 12, 26, 10, 30),
);

Recording _recording({bool byItself = false, CallApp? call = _zoom}) =>
    Recording(
      call: call,
      startedAt: clock.now(),
      hearing: MeetingHearing.callAndRoom,
      byItself: byItself,
    );

void main() {
  late MemoryLocalStore store;
  late MeetingPrefs prefs;
  late List<String> copied;

  setUp(() {
    store = MemoryLocalStore();
    prefs = MeetingPrefs(store);
    copied = [];
  });

  Future<void> copy(String text) async => copied.add(text);

  test('what a Record that couldn\'t start says goes by itself', () {
    fakeAsync((time) {
      final recorder = _Refusing();
      final control = MeetingControl(
        recorder: recorder,
        prefs: prefs,
        copy: copy,
      );
      recorder.value = const Asked(_zoom);
      unawaited(control.record().catchError((_) {}));
      time.flushMicrotasks();
      expect(control.face, isA<ControlFailed>());
      time.elapse(MeetingControl.failedFor - const Duration(milliseconds: 1));
      expect(control.face, isA<ControlFailed>());
      time.elapse(const Duration(milliseconds: 1));
      expect(control.face, isA<ControlHidden>());
      control.dispose();
      recorder.dispose();
    });
  });

  test('a Record that starts after one that couldn\'t is not undone', () {
    fakeAsync((time) {
      final recorder = _RefusingOnce();
      final control = MeetingControl(
        recorder: recorder,
        prefs: prefs,
        copy: copy,
      );
      recorder.value = const Asked(_zoom);
      unawaited(control.record().catchError((_) {}));
      time.flushMicrotasks();
      expect(control.face, isA<ControlFailed>());
      unawaited(control.record());
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 2));
      recorder.value = const Ended(EndReason.stopped, null);
      time.flushMicrotasks();
      expect(control.face, isNot(isA<ControlFailed>()));
      recorder.value = const NotRecording();
      time.flushMicrotasks();
      expect(control.face, isA<ControlHidden>());
      control.dispose();
      recorder.dispose();
    });
  });

  for (final stillRefused in [true, false]) {
    test(
      'a new call checks the microphone again: '
      '${stillRefused ? 'still refused keeps Settings' : 'allowed asks'}',
      () {
        fakeAsync((time) {
          final recorder = _Refusing();
          var checks = 0;
          final control = MeetingControl(
            recorder: recorder,
            prefs: prefs,
            copy: copy,
            microphoneSettings: true,
            microphoneRefused: () async {
              checks++;
              return stillRefused;
            },
          );
          recorder.value = const Asked(_zoom);
          time.flushMicrotasks();
          unawaited(control.record().catchError((_) {}));
          time.flushMicrotasks();
          expect(control.face, isA<ControlFailed>());
          final before = checks;
          recorder.value = const Asked(_meet);
          time.flushMicrotasks();
          expect(checks, before + 1);
          if (stillRefused) {
            expect(control.face, isA<ControlFailed>());
            time.elapse(MeetingControl.failedFor * 2);
            expect(control.face, isA<ControlFailed>());
          } else {
            expect(control.face, isA<ControlAsking>());
            expect((control.face as ControlAsking).call, _meet);
          }
          control.dispose();
          recorder.dispose();
        });
      },
    );
  }

  test('an answer that comes after a newer failure leaves it be', () {
    fakeAsync((time) {
      final recorder = _Refusing();
      final answer = Completer<bool>();
      final control = MeetingControl(
        recorder: recorder,
        prefs: prefs,
        copy: copy,
        microphoneSettings: true,
        microphoneRefused: () => answer.future,
      );
      recorder.value = const Asked(_zoom);
      unawaited(control.record().catchError((_) {}));
      time.flushMicrotasks();
      recorder.value = const Asked(_meet);
      time.flushMicrotasks();
      unawaited(control.record().catchError((_) {}));
      time.flushMicrotasks();
      answer.complete(false);
      time.flushMicrotasks();
      expect(control.face, isA<ControlFailed>());
      control.dispose();
      recorder.dispose();
    });
  });

  test('a refused microphone with Settings to offer stays until closed', () {
    fakeAsync((time) {
      final recorder = _Refusing();
      final control = MeetingControl(
        recorder: recorder,
        prefs: prefs,
        copy: copy,
        microphoneSettings: true,
      );
      recorder.value = const Asked(_zoom);
      unawaited(control.record().catchError((_) {}));
      time.flushMicrotasks();
      expect(control.offersSettings, isTrue);
      time.elapse(MeetingControl.failedFor * 3);
      expect(control.face, isA<ControlFailed>());
      control.dismiss();
      expect(control.face, isA<ControlHidden>());
      control.dispose();
      recorder.dispose();
    });
  });

  test('pointing at what a failed Record says keeps it there', () {
    fakeAsync((time) {
      final recorder = _Refusing();
      final control = MeetingControl(
        recorder: recorder,
        prefs: prefs,
        copy: copy,
      );
      recorder.value = const Asked(_zoom);
      unawaited(control.record().catchError((_) {}));
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 4));
      control.hover(true);
      time.elapse(MeetingControl.failedFor * 2);
      expect(control.face, isA<ControlFailed>());
      control.hover(false);
      time.elapse(MeetingControl.failedFor - const Duration(milliseconds: 1));
      expect(control.face, isA<ControlFailed>());
      time.elapse(const Duration(milliseconds: 1));
      expect(control.face, isA<ControlHidden>());
      control.dispose();
      recorder.dispose();
    });
  });

  test('a failure pointed at as the call ends still goes', () {
    fakeAsync((time) {
      final recorder = _Refusing();
      final control = MeetingControl(
        recorder: recorder,
        prefs: prefs,
        copy: copy,
      );
      recorder.value = const Asked(_zoom);
      unawaited(control.record().catchError((_) {}));
      time.flushMicrotasks();
      control.hover(true);
      recorder.value = const Asked(_zoom);
      time.flushMicrotasks();
      recorder.value = const NotRecording();
      time.flushMicrotasks();
      expect(control.face, isA<ControlFailed>());
      time.elapse(MeetingControl.failedFor);
      expect(control.face, isA<ControlHidden>());
      control.dispose();
      recorder.dispose();
    });
  });

  group('over the recorder\'s states', () {
    late MeetingRecorder recorder;
    late MeetingControl control;

    void make({
      Future<CalendarEvent?> Function()? meetingNow,
      Future<MeetingLanguageGap?> Function()? languageGap,
      Future<bool> Function()? writesNothing,
    }) {
      recorder = MeetingRecorder(
        audio: FakeMeetingAudio(),
        folders: () => throw StateError('never records here'),
      );
      control = MeetingControl(
        recorder: recorder,
        prefs: prefs,
        copy: copy,
        meetingNow: meetingNow,
        languageGap: languageGap,
        writesNothing: writesNothing,
      );
    }

    tearDown(() {
      control.dispose();
      recorder.dispose();
    });

    test('shows nothing until a call is asked about', () {
      fakeAsync((time) {
        make(meetingNow: () async => _standup);
        expect(control.face, isA<ControlHidden>());
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        final face = control.face as ControlAsking;
        expect(face.call, _zoom);
        expect(face.meeting, _standup);
      });
    });

    test('a call in a browser has one more choice, behind More: not to be '
        'asked about that browser again', () {
      fakeAsync((time) {
        make();
        const chrome = CallApp(
          pid: 777,
          bundleId: 'com.google.Chrome',
          name: 'Google Chrome',
        );
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        expect((control.face as ControlAsking).inBrowser, isFalse);
        control.neverInThisBrowser();
        expect(recorder.value, isA<Asked>(), reason: 'only for browsers');
        expect(prefs.app(_zoom.bundleId), isNull);

        recorder.value = const Asked(chrome);
        time.flushMicrotasks();
        expect((control.face as ControlAsking).inBrowser, isTrue);
        control.toggleMenu();
        expect((control.face as ControlAsking).menu, isTrue);
        control.neverInThisBrowser();
        time.flushMicrotasks();
        expect(recorder.value, isA<NotRecording>());
        expect(prefs.app(chrome.bundleId)?.on, isFalse);
        expect(control.face, isA<ControlHidden>());

        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        expect((control.face as ControlAsking).menu, isFalse);
      });
    });

    test('Not now leaves a browser on', () {
      fakeAsync((time) {
        make();
        const safari = CallApp(
          pid: 778,
          bundleId: 'com.apple.Safari',
          name: 'Safari',
        );
        prefs.sawApp(safari.bundleId, safari.name, DateTime(2026, 12, 28));
        recorder.value = const Asked(safari);
        time.flushMicrotasks();
        control.notNow();
        expect(recorder.value, isA<NotRecording>());
        expect(prefs.app(safari.bundleId)?.on, isTrue);
      });
    });

    test('a calendar that fails leaves the question without a meeting', () {
      fakeAsync((time) {
        make(meetingNow: () async => throw const SocketException('offline'));
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        expect((control.face as ControlAsking).meeting, isNull);
      });
    });

    test('with no room for its note, Record says so and records nothing', () {
      fakeAsync((time) {
        make();
        var said = 0;
        control
          ..hasRoom = (() async => false)
          ..noRoom = () => said++;
        recorder.value = const Asked(_zoom);
        unawaited(control.record());
        time.flushMicrotasks();
        expect(said, 1);
        expect(
          control.face,
          isA<ControlAsking>(),
          reason: 'the question stays',
        );
        expect(recorder.value, isA<Asked>());

        control.hasRoom = () async => true;
        Object? tried;
        unawaited(control.record().catchError((Object error) => tried = error));
        time.flushMicrotasks();
        expect(said, 1);
        expect(tried, isA<StateError>(), reason: 'it went on to record');
      });
    });

    test('after a long quiet it asks Still in the call?, and an answer '
        'takes it back to the recording', () {
      fakeAsync((time) {
        make();
        recorder.value = _recording();
        time.elapse(MeetingControl.startedFor);
        expect(control.face, isA<ControlLive>());
        time.elapse(const Duration(seconds: 3));
        recorder.value = (recorder.value as Recording).copyWith(
          stillThere: true,
        );
        final asked = control.face as ControlStillThere;
        expect(
          asked.recorded,
          MeetingControl.startedFor + Duration(seconds: 3),
        );
        expect(asked.inCall, isTrue);
        final stops = asked.stopsAt;
        expect(stops, clock.now().add(recorder.stillThereFor));
        time.elapse(const Duration(seconds: 30));
        expect(
          (control.face as ControlStillThere).stopsAt,
          stops,
          reason: 'a time, not a countdown',
        );
        control.keepRecording();
        expect(control.face, isA<ControlLive>());
        expect((recorder.value as Recording).stillThere, isFalse);
      });
    });

    test('a recording opens with the line copied, then shrinks', () {
      fakeAsync((time) {
        prefs.offerChatLine = true;
        make();
        recorder.value = _recording();
        final started = control.face as ControlStarted;
        expect(started.byItself, isFalse);
        expect(started.line, prefs.chatLine);
        expect(copied, [prefs.chatLine]);

        time.elapse(MeetingControl.startedFor - const Duration(seconds: 1));
        expect(control.face, isA<ControlStarted>());
        time.elapse(const Duration(seconds: 1));
        final live = control.face as ControlLive;
        expect(live.open, isFalse);
        expect(live.offTheRecord, isFalse);
        expect(live.time, MeetingControl.startedFor);
      });
    });

    test('by default no line is offered, and nothing is copied', () {
      fakeAsync((time) {
        make();
        recorder.value = _recording();
        expect((control.face as ControlStarted).line, isNull);
        expect(copied, isEmpty);
      });
    });

    test('with no line offered nothing is copied', () {
      fakeAsync((time) {
        prefs.offerChatLine = false;
        make();
        recorder.value = _recording();
        expect((control.face as ControlStarted).line, isNull);
        expect(copied, isEmpty);
      });
    });

    test('a recording that started by itself says so', () {
      fakeAsync((time) {
        make();
        recorder.value = _recording(byItself: true);
        expect((control.face as ControlStarted).byItself, isTrue);
      });
    });

    test('pointed at, it stays open past its time and shrinks on leaving', () {
      fakeAsync((time) {
        make();
        recorder.value = _recording();
        control.hover(true);
        time.elapse(MeetingControl.startedFor * 2);
        expect(control.face, isA<ControlStarted>());
        control.hover(false);
        expect(control.face, isA<ControlLive>());
        expect((control.face as ControlLive).open, isFalse);
        control.hover(true);
        expect((control.face as ControlLive).open, isTrue);
      });
    });

    test('the pointer over it as it goes away does not hold the next one '
        'open', () {
      fakeAsync((time) {
        make();
        for (final away in <void Function()>[
          // Stop, clicked on the control itself: the panel goes, and no
          // pointer leaving is ever reported.
          () => recorder.value = const Ended(EndReason.stopped, null),
          // Not now on the question, the same.
          () {
            recorder.value = const Asked(_zoom);
            control.hover(true);
            control.notNow();
          },
        ]) {
          recorder.value = _recording();
          time.elapse(MeetingControl.startedFor);
          control.hover(true);
          away();
          expect(control.face, isA<ControlHidden>());

          recorder.value = _recording();
          expect(control.face, isA<ControlStarted>());
          time.elapse(MeetingControl.startedFor);
          final live = control.face as ControlLive;
          expect(live.open, isFalse);
          recorder.value = const Ended(EndReason.stopped, null);
        }
      });
    });

    test('a click opens it and More closes with the pointer', () {
      fakeAsync((time) {
        make();
        recorder.value = _recording();
        time.elapse(MeetingControl.startedFor);
        control.toggleOpen();
        expect((control.face as ControlLive).open, isTrue);
        control.toggleMenu();
        expect((control.face as ControlLive).menu, isTrue);
        control.hover(true);
        control.hover(false);
        expect((control.face as ControlLive).menu, isFalse);
        expect((control.face as ControlLive).open, isTrue);
        control.toggleMenu();
        control.toggleOpen();
        final live = control.face as ControlLive;
        expect(live.open, isFalse);
        expect(live.menu, isFalse);
      });
    });

    test('off the record counts its own time, and none of it is recorded', () {
      fakeAsync((time) {
        make();
        recorder.value = _recording();
        time.elapse(const Duration(seconds: 65));
        expect((control.face as ControlLive).time, const Duration(seconds: 65));

        recorder.value = (recorder.value as Recording).offTheRecord;
        expect((control.face as ControlLive).offTheRecord, isTrue);
        expect((control.face as ControlLive).time, Duration.zero);
        time.elapse(const Duration(seconds: 30));
        expect((control.face as ControlLive).time, const Duration(seconds: 30));

        recorder.value = (recorder.value as OffTheRecord).onTheRecord;
        time.elapse(const Duration(seconds: 5));
        final live = control.face as ControlLive;
        expect(live.offTheRecord, isFalse);
        expect(live.time, const Duration(seconds: 70));
      });
    });

    test('the time moves on its own each second', () {
      fakeAsync((time) {
        make();
        recorder.value = _recording();
        time.elapse(MeetingControl.startedFor);
        var changes = 0;
        control.addListener(() => changes++);
        time.elapse(const Duration(seconds: 3));
        expect(changes, greaterThanOrEqualTo(3));
      });
    });

    test('only the room, or a silent call, shows on the open control', () {
      fakeAsync((time) {
        make();
        recorder.value = Recording(
          call: _zoom,
          startedAt: clock.now(),
          hearing: MeetingHearing.roomOnly,
          roomOnly: RoomOnlyReason.olderSystem,
        );
        time.elapse(MeetingControl.startedFor);
        expect((control.face as ControlLive).roomOnly, isTrue);
        recorder.value = _recording().copyWith(callSilent: true);
        final live = control.face as ControlLive;
        expect(live.roomOnly, isFalse);
        expect(live.callSilent, isTrue);
      });
    });

    // KAP-1009: a meeting in a language this computer can't write down
    // ended with no words, and nothing said so until it was over.
    test('a language this computer can\'t write down is said on the '
        'question, as the recording starts and on the open control, and '
        'goes once the setting changes; the recording goes on', () {
      fakeAsync((time) {
        MeetingLanguageGap? gap = (chosen: 'hi', instead: 'en');
        var asked = 0;
        make(
          languageGap: () async {
            asked++;
            return gap;
          },
        );
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        expect((control.face as ControlAsking).unwritten, 'hi');
        recorder.value = _recording();
        time.flushMicrotasks();
        expect((control.face as ControlStarted).unwritten, 'hi');
        time.elapse(MeetingControl.startedFor);
        control.toggleOpen();
        expect((control.face as ControlLive).unwritten, 'hi');
        expect(recorder.value, isA<Recording>());
        expect(asked, 2, reason: 'once for the call, once as it records');

        gap = null;
        control.recheckLanguage();
        time.flushMicrotasks();
        expect((control.face as ControlLive).unwritten, isNull);
        expect(recorder.value, isA<Recording>());
      });
    });

    test('with the language there, nothing is said', () {
      fakeAsync((time) {
        make(languageGap: () async => null);
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        expect((control.face as ControlAsking).unwritten, isNull);
        expect((control.face as ControlAsking).recordedOnly, isFalse);
      });
    });

    // KAPY-292: a Mac with no recogniser at all asked whether to have the
    // call written down, and wrote nothing.
    test('a computer that can write nothing down says on the question that '
        'the call is recorded, with no language to blame, until that '
        'changes', () {
      fakeAsync((time) {
        var nothing = true;
        make(languageGap: () async => null, writesNothing: () async => nothing);
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        final asking = control.face as ControlAsking;
        expect(asking.recordedOnly, isTrue);
        expect(asking.unwritten, isNull);

        nothing = false;
        control.recheckLanguage();
        time.flushMicrotasks();
        expect((control.face as ControlAsking).recordedOnly, isFalse);
      });
    });

    test('a lookup that fails counts as one that can write', () {
      fakeAsync((time) {
        make(writesNothing: () async => throw Exception('no answer'));
        recorder.value = const Asked(_zoom);
        time.flushMicrotasks();
        expect((control.face as ControlAsking).recordedOnly, isFalse);
      });
    });

    test('More › Copy a line copies it and says so for a moment', () {
      fakeAsync((time) {
        prefs.offerChatLine = false;
        make();
        recorder.value = _recording();
        time.elapse(MeetingControl.startedFor);
        control.toggleMenu();
        unawaited(control.copyLine());
        time.flushMicrotasks();
        expect(copied, [prefs.chatLine]);
        var live = control.face as ControlLive;
        expect(live.lineCopied, isTrue);
        expect(live.menu, isFalse);
        time.elapse(MeetingControl.copiedFor);
        live = control.face as ControlLive;
        expect(live.lineCopied, isFalse);
      });
    });

    test('a deleted recording says Deleted, then goes', () {
      fakeAsync((time) {
        make();
        recorder.value = _recording();
        recorder.value = const Ended(EndReason.deleted, null);
        expect(control.face, isA<ControlDeleted>());
        time.elapse(
          MeetingControl.deletedFor - const Duration(milliseconds: 1),
        );
        expect(control.face, isA<ControlDeleted>());
        time.elapse(const Duration(milliseconds: 1));
        expect(control.face, isA<ControlHidden>());
      });
    });

    test('a recording that heard nothing says so, then goes', () {
      fakeAsync((time) {
        make();
        recorder.value = _recording();
        recorder.value = const Ended(EndReason.silent, null);
        final face = control.face as ControlDeleted;
        expect(face.nothingHeard, isTrue);
        expect(face.onlyMicrophone, isFalse);
        time.elapse(MeetingControl.deletedFor);
        expect(control.face, isA<ControlDeleted>(), reason: 'time to read');
        time.elapse(
          MeetingControl.nothingHeardShownFor - MeetingControl.deletedFor,
        );
        expect(control.face, isA<ControlHidden>());
      });
    });

    test('one that heard only the microphone says only that', () {
      fakeAsync((time) {
        make();
        recorder.value = Recording(
          call: null,
          startedAt: clock.now(),
          hearing: MeetingHearing.roomOnly,
        );
        recorder.value = const Ended(EndReason.silent, null);
        expect((control.face as ControlDeleted).onlyMicrophone, isTrue);
      });
    });

    test('hearing nothing yet opens the control to say so', () {
      fakeAsync((time) {
        make();
        recorder.value = _recording();
        time.elapse(MeetingControl.startedFor);
        expect((control.face as ControlLive).open, isFalse);
        recorder.value = _recording().copyWith(nothingHeard: true);
        final live = control.face as ControlLive;
        expect(live.nothingHeard, isTrue);
        expect(live.open, isTrue);
      });
    });

    test('a call that asks during Deleted is asked about at once', () {
      fakeAsync((time) {
        make();
        recorder.value = _recording();
        recorder.value = const Ended(EndReason.deleted, null);
        recorder.value = const Asked(_zoom);
        expect(control.face, isA<ControlDeleted>());
        time.elapse(MeetingControl.deletedFor);
        expect(control.face, isA<ControlAsking>());
      });
    });

    for (final reason in [EndReason.stopped, EndReason.callEnded]) {
      test(
        'a recording that ends (${reason.name}) leaves nothing on screen',
        () {
          fakeAsync((time) {
            make();
            recorder.value = _recording();
            time.elapse(MeetingControl.startedFor);
            control.toggleOpen();
            recorder.value = Ended(reason, null);
            expect(control.face, isA<ControlHidden>());
            recorder.value = _recording();
            time.elapse(MeetingControl.startedFor);
            expect((control.face as ControlLive).open, isFalse);
          });
        },
      );
    }

    test('nothing moves after it is disposed', () {
      fakeAsync((time) {
        final found = Completer<CalendarEvent?>();
        make(meetingNow: () => found.future);
        recorder.value = const Asked(_zoom);
        control.dispose();
        found.complete(_standup);
        time.elapse(const Duration(seconds: 10));
        control = MeetingControl(recorder: recorder, prefs: prefs, copy: copy);
      });
    });
  });

  group('with a recorder', () {
    late Directory root;
    late FakeMeetingAudio audio;
    late MeetingRecorder recorder;
    late MeetingControl control;
    late List<ControlFace> faces;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('meeting-control');
      audio = FakeMeetingAudio();
      recorder = MeetingRecorder(
        audio: audio,
        folders: () async => root,
        callEndGrace: const Duration(milliseconds: 60),
        sense: CallSense(hold: Duration.zero),
      );
      await recorder.init();
      control = MeetingControl(recorder: recorder, prefs: prefs, copy: copy);
      faces = [];
      control.addListener(() => faces.add(control.face));
    });

    tearDown(() async {
      control.dispose();
      recorder.dispose();
      for (var tries = 0; await root.exists(); tries++) {
        try {
          await root.delete(recursive: true);
        } on FileSystemException {
          if (tries >= 20) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }
    });

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 5));

    Future<void> asked() async {
      audio.startCall(_zoom);
      await settle();
      expect(control.face, isA<ControlAsking>());
    }

    test('Record records the call at once, the first time too', () async {
      await asked();
      await control.record();
      expect((recorder.value as Recording).call, _zoom);
      expect(faces.whereType<ControlStarted>(), isNotEmpty);
      expect(copied, isEmpty);
    });

    test(
      'with the line on, Record copies it as the recording starts',
      () async {
        prefs.offerChatLine = true;
        await asked();
        await control.record();
        expect(recorder.value, isA<Recording>());
        expect(copied, [prefs.chatLine]);
        expect((control.face as ControlStarted).line, prefs.chatLine);
      },
    );

    test('a recorder that cannot start keeps nothing', () async {
      await asked();
      audio.startError = const MeetingAudioException(
        MeetingAudioError.microphoneRefused,
      );
      await expectLater(
        control.record(),
        throwsA(isA<MeetingAudioException>()),
      );
      expect(recorder.value, isA<NotRecording>());
      expect(root.listSync(), isEmpty);
    });

    test('a Record from a meeting\'s note that cannot start forgets that '
        'meeting, so a later call is not filed under it', () async {
      audio.startError = const MeetingAudioException(
        MeetingAudioError.microphoneRefused,
      );
      await expectLater(
        control.record(meeting: _standup),
        throwsA(isA<MeetingAudioException>()),
      );
      expect(recorder.value, isA<NotRecording>());
      expect(control.meeting, isNull);
    });

    test('Don\'t record throws the recording away and says Deleted', () async {
      await recorder.record(call: _zoom, byItself: true);
      audio.play(const Duration(seconds: 2));
      await control.dontRecord();
      expect((recorder.value as Ended).reason, EndReason.deleted);
      expect(control.face, isA<ControlDeleted>());
      expect(root.listSync(), isEmpty);
    });

    test('Stop and delete keeps nothing', () async {
      await recorder.record(call: _zoom);
      audio.play(const Duration(seconds: 2));
      control.toggleMenu();
      await control.stopAndDelete();
      expect(control.face, isA<ControlDeleted>());
      expect(root.listSync(), isEmpty);
    });

    test('Stop keeps the recording', () async {
      await recorder.record(call: _zoom);
      audio.play(const Duration(seconds: 2));
      await control.stop();
      final ended = recorder.value as Ended;
      expect(ended.reason, EndReason.stopped);
      expect(ended.tracks, isNotNull);
      expect(control.face, isA<ControlHidden>());
    });

    test(
      'Split here keeps the first part and goes on recording the call',
      () async {
        prefs.offerChatLine = true;
        final ends = <Ended>[];
        recorder.addListener(() {
          if (recorder.value case final Ended ended) ends.add(ended);
        });
        await recorder.record(call: _zoom);
        audio.play(const Duration(seconds: 3));
        faces.clear();
        await control.split();

        expect(ends, hasLength(1));
        expect(ends.single.reason, EndReason.split);
        expect(ends.single.tracks, isNotNull);
        final now = recorder.value as Recording;
        expect(now.call, _zoom);
        expect(now.byItself, isFalse);
        expect(faces.whereType<ControlHidden>(), isEmpty);
        expect(faces.whereType<ControlDeleted>(), isEmpty);
        final time = switch (control.face) {
          ControlStarted(:final recorded) => recorded,
          ControlLive(:final time) => time,
          final face => fail('$face'),
        };
        expect(time, lessThan(const Duration(seconds: 1)));
        expect(copied, hasLength(1));
        expect(root.listSync().whereType<Directory>(), hasLength(2));

        audio.play(const Duration(seconds: 2));
        await control.stop();
        expect((recorder.value as Ended).tracks, isNotNull);
      },
    );

    test(
      'Split here keeps the first part when the next cannot start',
      () async {
        await recorder.record(call: _zoom);
        audio.play(const Duration(seconds: 3));
        audio.startError = const MeetingAudioException(
          MeetingAudioError.microphoneRefused,
        );
        await expectLater(
          control.split(),
          throwsA(isA<MeetingAudioException>()),
        );
        expect(recorder.value, isA<NotRecording>());
        expect(root.listSync().whereType<Directory>(), hasLength(1));
        final face = control.face as ControlFailed;
        expect(face.error, MeetingAudioError.microphoneRefused);
        expect(face.splitKept, isTrue);
        expect(faces.whereType<ControlHidden>(), isEmpty);
      },
    );

    test('a Record that can\'t start says why, until closed', () async {
      await asked();
      audio.startError = const MeetingAudioException(MeetingAudioError.noSpace);
      await expectLater(
        control.record(),
        throwsA(isA<MeetingAudioException>()),
      );
      final face = control.face as ControlFailed;
      expect(face.error, MeetingAudioError.noSpace);
      expect(face.splitKept, isFalse);
      control.dismiss();
      expect(control.face, isA<ControlHidden>());
    });

    test('Split here keeps the meeting it was of', () async {
      control.dispose();
      control = MeetingControl(
        recorder: recorder,
        prefs: prefs,
        copy: copy,
        meetingNow: () async => _standup,
      );
      await recorder.record(call: _zoom);
      await settle();
      audio.play(const Duration(seconds: 3));
      await control.split();
      final meeting = switch (control.face) {
        ControlStarted(:final meeting) => meeting,
        ControlLive(:final meeting) => meeting,
        final face => fail('$face'),
      };
      expect(meeting, _standup);
      await control.stop();
    });

    test('Split here off the record goes on, on the record', () async {
      await recorder.record(call: _zoom);
      audio.play(const Duration(seconds: 3));
      await recorder.pause();
      await control.split();
      expect((recorder.value as Recording).call, _zoom);
      expect(root.listSync().whereType<Directory>(), hasLength(2));
      await control.stop();
    });

    test('unseen, a question is let be', () async {
      await asked();
      await control.unseen();
      expect(recorder.value, isA<NotRecording>());
      expect(audio.calledLog, isNot(contains('start')));
    });

    test('unseen, a recording that started by itself is thrown away', () async {
      await recorder.record(call: _zoom, byItself: true);
      audio.play(const Duration(seconds: 2));
      await control.unseen();
      expect((recorder.value as Ended).reason, EndReason.deleted);
      expect(root.listSync(), isEmpty);
    });

    test('unseen, a recording the person started goes on', () async {
      await recorder.record(call: _zoom);
      await control.unseen();
      expect(recorder.value, isA<Recording>());
      await control.stop();
    });

    test('split with nothing recording does nothing', () async {
      await recorder.split();
      expect(recorder.value, isA<NotRecording>());
      expect(audio.calledLog, isNot(contains('start')));
    });

    test('the level follows the sound while on the record only', () async {
      await recorder.record(call: _zoom);
      audio.soundLevel(0.1);
      await settle();
      expect(recorder.level.value, closeTo(0.75, 0.01));
      await recorder.pause();
      expect(recorder.level.value, 0);
      audio.soundLevel(0.1);
      await settle();
      expect(recorder.level.value, 0);
      await recorder.resume();
      await recorder.stop();
      expect(recorder.level.value, 0);
    });
  });

  test('the level is heard the way people hear it', () {
    expect(soundLevel(0), 0);
    expect(soundLevel(0.001), 0);
    expect(soundLevel(0.00316), closeTo(0, 0.01));
    expect(soundLevel(0.0316), closeTo(0.5, 0.01));
    expect(soundLevel(0.316), closeTo(1, 0.01));
    expect(soundLevel(1), 1);
  });

  group('after the call', () {
    const ready = NotesReady(
      noteId: 'n1',
      title: 'Standup',
      length: Duration(minutes: 12),
      todos: 2,
      holds: NotesHold.notes,
    );

    late MeetingRecorder recorder;
    late MeetingControl control;

    void make() {
      recorder = MeetingRecorder(
        audio: FakeMeetingAudio(),
        folders: () => throw StateError('never records here'),
      );
      control = MeetingControl(recorder: recorder, prefs: prefs, copy: copy);
      recorder.value = const Ended(EndReason.callEnded, null);
    }

    void dispose() {
      control.dispose();
      recorder.dispose();
    }

    test('Writing stays while it should take less than its time', () {
      fakeAsync((time) {
        make();
        control.writing('Standup', const Duration(seconds: 20));
        expect(control.face, isA<ControlWriting>());
        time.elapse(const Duration(seconds: 25));
        expect((control.face as ControlWriting).left, isNull);
        control.ready(ready);
        expect(control.face, isA<ControlReady>());
        dispose();
      });
    });

    test('a short Writing that overstays goes in the end', () {
      fakeAsync((time) {
        make();
        control.writing('Standup', const Duration(seconds: 20));
        time.elapse(const Duration(seconds: 49));
        expect(control.face, isA<ControlWriting>());
        time.elapse(const Duration(seconds: 2));
        expect(control.face, isA<ControlHidden>());
        dispose();
      });
    });

    test('a long Writing, or one nobody can time, goes after its time, but '
        'not while pointed at', () {
      fakeAsync((time) {
        make();
        control.writing('Standup', const Duration(minutes: 9));
        time.elapse(MeetingControl.writingFor);
        expect(control.face, isA<ControlHidden>());

        control.writing('Standup', null);
        control.hover(true);
        expect((control.face as ControlWriting).open, isTrue);
        time.elapse(MeetingControl.writingFor * 2);
        expect(control.face, isA<ControlWriting>());
        control.hover(false);
        expect(control.face, isA<ControlHidden>());

        control.ready(ready);
        expect(control.face, isA<ControlReady>(), reason: 'it comes anyway');
        dispose();
      });
    });

    test('Notes are ready goes by itself, later while pointed at', () {
      fakeAsync((time) {
        make();
        control.ready(ready);
        time.elapse(MeetingControl.readyFor ~/ 2);
        control.hover(true);
        time.elapse(MeetingControl.readyFor * 2);
        expect(control.face, isA<ControlReady>());
        control.hover(false);
        time.elapse(MeetingControl.readyFor - const Duration(milliseconds: 1));
        expect(control.face, isA<ControlReady>());
        time.elapse(const Duration(milliseconds: 1));
        expect(control.face, isA<ControlHidden>());
        dispose();
      });
    });

    test(
      'a new call\'s question replaces either, and they don\'t come back',
      () {
        fakeAsync((time) {
          make();
          control.ready(ready);
          recorder.value = const Asked(_zoom);
          expect(control.face, isA<ControlAsking>());
          control.notNow();
          expect(control.face, isA<ControlHidden>());

          recorder.value = const Ended(EndReason.callEnded, null);
          control.writing('Standup', const Duration(seconds: 10));
          recorder.value = const Asked(_zoom);
          expect(control.face, isA<ControlAsking>());
          dispose();
        });
      },
    );

    test('the later of two finished calls shows, never both', () {
      fakeAsync((time) {
        make();
        control.ready(ready);
        control.writing('Retro', const Duration(seconds: 30));
        expect((control.face as ControlWriting).title, 'Retro');
        control.ready(
          const NotesReady(
            noteId: 'n2',
            title: 'Retro',
            length: Duration(minutes: 30),
            todos: 0,
            holds: NotesHold.words,
          ),
        );
        expect((control.face as ControlReady).notes.noteId, 'n2');
        control.closeReady();
        expect(control.face, isA<ControlHidden>());
        dispose();
      });
    });

    test('the part before a Split here says nothing while recording goes '
        'on', () {
      fakeAsync((time) {
        make();
        recorder.value = _recording();
        control.writing('Standup', const Duration(seconds: 30));
        control.ready(ready);
        expect(control.face, isA<ControlStarted>());
        time.elapse(MeetingControl.startedFor);
        expect(control.face, isA<ControlLive>());
        recorder.value = const Ended(EndReason.stopped, null);
        expect(control.face, isA<ControlHidden>());
        dispose();
      });
    });

    test('a recording that starts puts either away for good', () {
      fakeAsync((time) {
        make();
        control.ready(ready);
        recorder.value = _recording();
        time.elapse(MeetingControl.startedFor);
        recorder.value = const Ended(EndReason.stopped, null);
        expect(control.face, isA<ControlHidden>());

        control.writing('Standup', null);
        recorder.value = _recording();
        time.elapse(MeetingControl.startedFor);
        recorder.value = const Ended(EndReason.stopped, null);
        expect(control.face, isA<ControlHidden>());
        dispose();
      });
    });

    test('Writing asked for while recording goes on says nothing after', () {
      fakeAsync((time) {
        make();
        recorder.value = _recording();
        control.writing('Standup', const Duration(seconds: 30));
        time.elapse(MeetingControl.startedFor);
        recorder.value = const Ended(EndReason.stopped, null);
        expect(control.face, isA<ControlHidden>());
        dispose();
      });
    });

    test('an opened Writing stays past its time until it is closed', () {
      fakeAsync((time) {
        make();
        control.writing('Standup', null);
        control.toggleOpen();
        time.elapse(MeetingControl.writingFor * 2);
        expect((control.face as ControlWriting).open, isTrue);
        control.toggleOpen();
        expect(control.face, isA<ControlHidden>());
        dispose();
      });
    });

    test('a note already in front ends Writing and shows nothing', () {
      fakeAsync((time) {
        make();
        control.writing('Standup', const Duration(seconds: 30));
        control.ready(null);
        expect(control.face, isA<ControlHidden>());
        dispose();
      });
    });
  });
}

/// A recorder whose every start is refused.
class _RefusingOnce extends _Refusing {
  var _refused = false;

  @override
  Future<void> record({CallApp? call, bool byItself = false}) async {
    if (_refused) {
      value = _recording(call: call);
      return;
    }
    _refused = true;
    return super.record(call: call, byItself: byItself);
  }
}

class _Refusing extends MeetingRecorder {
  _Refusing()
    : super(
        audio: FakeMeetingAudio(),
        folders: () => throw StateError('never records here'),
      );

  @override
  Future<void> record({CallApp? call, bool byItself = false}) async {
    value = const NotRecording();
    throw const MeetingAudioException(MeetingAudioError.microphoneRefused);
  }
}
