import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/meeting_control_panel.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_control.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/ui/meeting_control.dart';

import '../calendar/calendar_fakes.dart';
import '../test_fonts.dart';
import 'fake_meeting_audio.dart';

const _zoom = CallApp(pid: 501, bundleId: 'us.zoom.xos', name: 'zoom.us');
const _channel = MethodChannel('kapynotes/meeting_control');

void main() {
  setUpAll(loadTestFonts);

  late MeetingPrefs prefs;
  late MeetingRecorder recorder;
  late MeetingControl control;
  late MeetingControlPanel panel;
  late List<MethodCall> calls;
  late Map<String, Object? Function(MethodCall)> answers;

  void native(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      calls.add(call);
      return answers[call.method]?.call(call);
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _channel,
        null,
      ),
    );
  }

  void make() {
    prefs = MeetingPrefs(MemoryLocalStore());
    recorder = MeetingRecorder(
      audio: FakeMeetingAudio(),
      folders: () => throw StateError('never records here'),
    );
    control = MeetingControl(
      recorder: recorder,
      prefs: prefs,
      copy: (_) async {},
    );
    panel = MeetingControlPanel(control: control, prefs: prefs);
    addTearDown(() {
      panel.dispose();
      control.dispose();
      recorder.dispose();
    });
  }

  setUp(() {
    calls = [];
    answers = {};
  });

  List<String> methods() => [for (final call in calls) call.method];

  testWidgets('it can be shown only where the Mac says so', (tester) async {
    native(tester);
    answers['isSupported'] = (_) => true;
    expect(await MeetingControlPanel.supported(), isTrue);
    answers['isSupported'] = (_) => false;
    expect(await MeetingControlPanel.supported(), isFalse);
    answers['isSupported'] = (_) => throw PlatformException(code: 'gone');
    expect(await MeetingControlPanel.supported(), isFalse);
  });

  testWidgets('an engine that can’t hold it lets the question be', (
    tester,
  ) async {
    native(tester);
    answers['isSupported'] = (_) => false;
    make();
    recorder.value = const Asked(_zoom);
    await tester.pump();
    expect(methods(), ['isSupported']);
    expect(recorder.value, isA<NotRecording>());
  });

  testWidgets('a showing the Mac refuses lets the question be', (tester) async {
    native(tester);
    answers['isSupported'] = (_) => true;
    answers['screen'] = (_) => {'notchWidth': 186.0, 'notchHeight': 37.0};
    make();
    recorder.value = const Asked(_zoom);
    await tester.pump();
    expect(methods(), ['isSupported', 'screen', 'show']);
    expect(calls.last.arguments, {
      'width': 360.0,
      'height': 40.0,
      'place': 'topEdge',
    });
    expect(panel.screen.hasNotch, isTrue);
    expect(panel.aroundNotch, isTrue);
    expect(recorder.value, isA<NotRecording>());
  });

  testWidgets('a view that never arrives is given up and hidden', (
    tester,
  ) async {
    native(tester);
    answers['isSupported'] = (_) => true;
    answers['show'] = (_) => 99;
    make();
    recorder.value = const Asked(_zoom);
    await tester.pump();
    expect(recorder.value, isA<Asked>());
    await tester.pump(MeetingControlPanel.showTimeout);
    expect(methods().last, 'hide');
    expect(methods(), isNot(contains('reveal')));
    expect(recorder.value, isA<NotRecording>());
    expect(panel.isShown, isFalse);
  });

  testWidgets('a panel gone while it is still being shown does nothing more', (
    tester,
  ) async {
    native(tester);
    answers['isSupported'] = (_) => true;
    answers['show'] = (_) => 99;
    final recorder = MeetingRecorder(
      audio: FakeMeetingAudio(),
      folders: () => throw StateError('never records here'),
    );
    final prefs = MeetingPrefs(MemoryLocalStore());
    final control = MeetingControl(
      recorder: recorder,
      prefs: prefs,
      copy: (_) async {},
    );
    addTearDown(() {
      control.dispose();
      recorder.dispose();
    });
    final panel = MeetingControlPanel(control: control, prefs: prefs);
    recorder.value = const Asked(_zoom);
    await tester.pump();
    panel.dispose();
    await tester.pump(MeetingControlPanel.showTimeout);
    expect(tester.takeException(), isNull);
    expect(recorder.value, isA<Asked>());
  });

  testWidgets('a question answered while it is still being shown is hidden '
      'at once', (tester) async {
    native(tester);
    answers['isSupported'] = (_) => true;
    answers['show'] = (_) => 99;
    make();
    recorder.value = const Asked(_zoom);
    await tester.pump();
    control.notNow();
    await tester.pump();
    expect(methods().last, 'hide');
    expect(panel.isShown, isFalse);
    await tester.pump(MeetingControlPanel.showTimeout);
    expect(methods(), isNot(contains('reveal')));
  });

  testWidgets('the corner is asked for when chosen', (tester) async {
    native(tester);
    answers['isSupported'] = (_) => true;
    make();
    prefs.place = MeetingPlace.corner;
    recorder.value = const Asked(_zoom);
    await tester.pump();
    expect((calls.last.arguments as Map)['place'], 'corner');
    expect(panel.aroundNotch, isFalse);
  });

  testWidgets('the Mac says when the pointer is over it', (tester) async {
    native(tester);
    make();
    recorder.value = Recording(
      call: _zoom,
      startedAt: DateTime.now(),
      hearing: MeetingHearing.callAndRoom,
    );
    await tester.pump(MeetingControl.startedFor);
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(const MethodCall('hover', true)),
      (_) {},
    );
    expect((control.face as ControlLive).open, isTrue);
    recorder.value = const Ended(EndReason.stopped, null);
    await tester.pump();
  });

  testWidgets('the panel takes the size of each face it shows', (tester) async {
    native(tester);
    answers['isSupported'] = (_) => true;
    answers['screen'] = (_) => <String, Object>{};
    answers['show'] = (_) => tester.view.viewId;
    make();
    await tester.pumpWidget(
      wrapWithView: false,
      MeetingControlView(
        panel: panel,
        control: control,
        level: ValueNotifier(0),
        writtenOnDevice: () => true,
        onEditLine: () {},
        onOpenNotes: (_) {},
        onOpenNote: (_) {},
        onMicrophoneSettings: () {},
        increaseContrast: () => false,
        contrastChanges: const _NoChanges(),
      ),
    );
    recorder.value = const Asked(_zoom);
    await tester.pumpAndSettle();
    expect(methods(), containsAllInOrder(['show', 'place', 'reveal']));
    Size placed() {
      final last = calls.lastWhere((call) => call.method == 'place');
      final size = last.arguments as Map;
      return Size(size['width'] as double, size['height'] as double);
    }

    Size drawn() {
      final size = tester.getSize(find.byType(MeetingControlFace));
      return Size(size.width.ceilToDouble(), size.height.ceilToDouble());
    }

    final question = placed();
    expect(question, drawn());
    prefs.offerChatLine = true;
    recorder.value = Recording(
      call: _zoom,
      startedAt: DateTime.now(),
      hearing: MeetingHearing.callAndRoom,
    );
    await tester.pumpAndSettle();
    expect(control.face, isA<ControlStarted>());
    final started = placed();
    expect(started.height, greaterThan(question.height));
    expect(started, drawn());
    await tester.pump(MeetingControl.startedFor);
    recorder.value = const NotRecording();
    await tester.pumpAndSettle();
  });

  testWidgets('a face shown again after the control was hidden is never '
      'placed at no size', (tester) async {
    native(tester);
    answers['isSupported'] = (_) => true;
    answers['screen'] = (_) => <String, Object>{};
    answers['show'] = (_) => tester.view.viewId;
    make();
    await tester.pumpWidget(
      wrapWithView: false,
      MeetingControlView(
        panel: panel,
        control: control,
        level: ValueNotifier(0),
        writtenOnDevice: () => true,
        onEditLine: () {},
        onOpenNotes: (_) {},
        onOpenNote: (_) {},
        onMicrophoneSettings: () {},
        increaseContrast: () => false,
        contrastChanges: const _NoChanges(),
      ),
    );
    recorder.value = const Asked(_zoom);
    await tester.pumpAndSettle();
    control.notNow();
    await tester.pumpAndSettle();
    expect(methods().last, 'hide');
    calls.clear();
    recorder.value = const Asked(_zoom);
    await tester.pumpAndSettle();
    expect(methods(), containsAllInOrder(['show', 'reveal']));
    for (final call in calls) {
      if (call.method != 'show' && call.method != 'place') continue;
      final size = call.arguments as Map;
      expect(
        Size(size['width'] as double, size['height'] as double).isEmpty,
        isFalse,
        reason: '${call.method} at no size',
      );
    }
  });

  for (final notch in [false, true]) {
    testWidgets('Increase Contrast draws a clear outline round the control'
        '${notch ? ', open at the top around the notch' : ''}', (tester) async {
      native(tester);
      answers['isSupported'] = (_) => true;
      answers['screen'] = (_) => notch
          ? <String, Object>{'notchWidth': 186.0, 'notchHeight': 37.0}
          : <String, Object>{};
      answers['show'] = (_) => tester.view.viewId;
      make();
      final contrast = ValueNotifier(false);
      addTearDown(contrast.dispose);
      await tester.pumpWidget(
        wrapWithView: false,
        MeetingControlView(
          panel: panel,
          control: control,
          level: ValueNotifier(0),
          writtenOnDevice: () => true,
          onEditLine: () {},
          onOpenNotes: (_) {},
          onOpenNote: (_) {},
          onMicrophoneSettings: () {},
          increaseContrast: () => contrast.value,
          contrastChanges: contrast,
        ),
      );
      recorder.value = const Asked(_zoom);
      await tester.pumpAndSettle();
      expect(panel.aroundNotch, notch);
      Border? edge() {
        final shell = tester
            .widgetList<DecoratedBox>(
              find.descendant(
                of: find.byType(MeetingControlFace),
                matching: find.byType(DecoratedBox),
              ),
            )
            .map((box) => box.decoration)
            .whereType<BoxDecoration>()
            .firstWhere((look) => look.color == const Color(0xFF0B0B0C));
        return shell.border as Border?;
      }

      if (notch) {
        expect(edge(), isNull);
      } else {
        expect(edge()!.isUniform, isTrue);
        expect(edge()!.top.width, 0.5);
      }

      contrast.value = true;
      await tester.pumpAndSettle();
      final outline = edge()!;
      const side = BorderSide(color: Color(0xFFFAFAFA), width: 1.5);
      expect(outline.left, side);
      expect(outline.right, side);
      expect(outline.bottom, side);
      expect(outline.top, notch ? BorderSide.none : side);
      expect(tester.takeException(), isNull);

      control.notNow();
      await tester.pumpAndSettle();
    });
  }
}

class _NoChanges implements Listenable {
  const _NoChanges();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
