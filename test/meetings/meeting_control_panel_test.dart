import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/meeting_control_panel.dart';
import 'package:kapy_notes/core/platform.dart';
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

  void make({MeetingRecorder? using}) {
    prefs = MeetingPrefs(MemoryLocalStore());
    recorder =
        using ??
        MeetingRecorder(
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

  group('Kapy Notes in front', () {
    Future<void> shown(WidgetTester tester, {MeetingRecorder? using}) async {
      native(tester);
      answers['isSupported'] = (_) => true;
      answers['show'] = (_) => tester.view.viewId;
      make(using: using);
      await tester.pumpWidget(
        wrapWithView: false,
        MeetingControlView(
          panel: panel,
          control: control,
          level: ValueNotifier(0),
          onEditLine: () {},
          onOpenNotes: (_) {},
          onOpenNote: (_) {},
          onShareNote: (_) {},
          onMicrophoneSettings: () {},
          increaseContrast: () => false,
          contrastChanges: const _NoChanges(),
        ),
      );
    }

    Future<void> front(WidgetTester tester, bool front) async {
      answers['screen'] = (_) => {'front': front};
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(MethodCall('front', front)),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    Recording recording() => Recording(
      call: null,
      startedAt: DateTime.now(),
      hearing: MeetingHearing.callAndRoom,
    );

    testWidgets('on Linux a recording steps aside for the window’s own, never '
        'over its title or tabs, and is back with another app in front', (
      tester,
    ) async {
      await shown(tester);
      answers['screen'] = (_) => {'front': true};
      recorder.value = recording();
      await tester.pumpAndSettle();
      expect(control.face, isA<ControlStarted>());
      expect(methods(), isNot(contains('reveal')));
      expect(panel.isShown, isFalse);

      calls.clear();
      await front(tester, false);
      expect(methods(), containsAllInOrder(['show', 'reveal']));
      expect(panel.isShown, isTrue);

      await tester.pump(MeetingControl.startedFor);
      await tester.pumpAndSettle();
      expect(control.face, isA<ControlLive>());
      await front(tester, true);
      expect(methods().last, 'hide');
      expect(panel.isShown, isFalse);

      calls.clear();
      recorder.value = const Ended(EndReason.silent, null);
      await tester.pumpAndSettle();
      expect(control.face, isA<ControlDeleted>());
      expect(
        methods(),
        isNot(contains('show')),
        reason: 'the page says it, below the tabs, so the overlay stays down',
      );
      expect(panel.isShown, isFalse);

      calls.clear();
      await front(tester, false);
      expect(methods(), containsAllInOrder(['show', 'reveal']));
      expect(panel.isShown, isTrue);

      calls.clear();
      await front(tester, true);
      expect(methods().last, 'hide');
      expect(panel.isShown, isFalse);

      control.pageCovered.value = true;
      await tester.pumpAndSettle();
      expect(
        panel.isShown,
        isTrue,
        reason: 'a covered page can’t show the notice, so the overlay does',
      );
      await tester.pump(MeetingControl.nothingHeardShownFor);
      await tester.pumpAndSettle();
    });

    testWidgets('on a Mac the menu-bar control never steps aside', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await shown(tester);
      await front(tester, true);
      recorder.value = recording();
      await tester.pumpAndSettle();
      expect(panel.isShown, isTrue);
      recorder.value = const Ended(EndReason.silent, null);
      await tester.pumpAndSettle();
      expect(control.face, isA<ControlDeleted>());
      expect(panel.isShown, isTrue);
      await tester.pump(MeetingControl.nothingHeardShownFor);
      await tester.pumpAndSettle();
    });

    testWidgets('on Windows the app’s own lifecycle says when it is in front', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await shown(tester);
      recorder.value = recording();
      await tester.pumpAndSettle();
      expect(methods(), isNot(contains('show')));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(methods(), containsAllInOrder(['show', 'reveal']));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(methods().last, 'hide');
      await tester.pump(MeetingControl.startedFor);
      recorder.value = const NotRecording();
      await tester.pumpAndSettle();
    });

    testWidgets('on Linux the app’s lifecycle alone never moves it: only '
        'the window being in front does', (tester) async {
      await shown(tester);
      answers['screen'] = (_) => {'front': false};
      recorder.value = recording();
      await tester.pumpAndSettle();
      expect(panel.isShown, isTrue);

      calls.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(methods(), isNot(contains('hide')));
      expect(panel.isShown, isTrue);

      await front(tester, true);
      expect(panel.isShown, isFalse);
      calls.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(methods(), isNot(contains('show')));
      expect(panel.isShown, isFalse);
      await tester.pump(MeetingControl.startedFor);
      recorder.value = const NotRecording();
      await tester.pumpAndSettle();
    });

    testWidgets('while a split has no recording under way, the page has no '
        'Stop, so the control is there', (tester) async {
      final splitting = _SplitRecorder();
      await shown(tester, using: splitting);
      answers['screen'] = (_) => {'front': true};
      recorder.value = recording();
      await tester.pump(MeetingControl.startedFor);
      await tester.pumpAndSettle();
      expect(control.face, isA<ControlLive>());
      expect(panel.isShown, isFalse);

      calls.clear();
      final split = control.split();
      await tester.pump();
      expect(recorder.value, isA<Ended>());
      expect(control.face, isA<ControlLive>());
      await front(tester, true);
      expect(methods(), containsAllInOrder(['show', 'reveal']));
      expect(panel.isShown, isTrue);

      splitting.between.complete();
      await split;
      await tester.pumpAndSettle();
      expect(recorder.value, isA<Recording>());
      expect(panel.isShown, isFalse);
      await tester.pump(MeetingControl.startedFor);
      recorder.value = const NotRecording();
      await tester.pumpAndSettle();
    });

    testWidgets('in front as the screen is asked, it is never shown', (
      tester,
    ) async {
      await shown(tester);
      answers['screen'] = (_) => {'front': true};
      recorder.value = recording();
      await tester.pumpAndSettle();
      expect(methods(), contains('screen'));
      expect(methods(), isNot(contains('show')));
      expect(panel.isShown, isFalse);
      await tester.pump(MeetingControl.startedFor);
      recorder.value = const NotRecording();
      await tester.pumpAndSettle();
    });

    testWidgets('in front while it is being drawn, it is hidden, never '
        'revealed', (tester) async {
      await shown(tester);
      answers['screen'] = (_) => {'front': false};
      answers['show'] = (_) {
        answers['screen'] = (_) => {'front': true};
        scheduleMicrotask(
          () => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            _channel.name,
            _channel.codec.encodeMethodCall(const MethodCall('front', true)),
            (_) {},
          ),
        );
        return tester.view.viewId;
      };
      recorder.value = recording();
      await tester.pumpAndSettle();
      expect(methods(), contains('show'));
      expect(methods(), isNot(contains('reveal')));
      expect(methods().last, 'hide');
      expect(panel.isShown, isFalse);
      await tester.pump(MeetingControl.startedFor);
      recorder.value = const NotRecording();
      await tester.pumpAndSettle();
    });

    testWidgets('something covering the page keeps it on screen with Kapy '
        'Notes in front, and it steps aside again once that is gone', (
      tester,
    ) async {
      await shown(tester);
      answers['screen'] = (_) => {'front': true};
      recorder.value = recording();
      await tester.pumpAndSettle();
      expect(panel.isShown, isFalse);

      control.pageCovered.value = true;
      await tester.pumpAndSettle();
      expect(methods(), containsAllInOrder(['show', 'reveal']));
      expect(panel.isShown, isTrue);

      calls.clear();
      control.pageCovered.value = false;
      await tester.pumpAndSettle();
      expect(methods().last, 'hide');
      expect(panel.isShown, isFalse);
      await tester.pump(MeetingControl.startedFor);
      recorder.value = const NotRecording();
      await tester.pumpAndSettle();
    });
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
        onEditLine: () {},
        onOpenNotes: (_) {},
        onOpenNote: (_) {},
        onShareNote: (_) {},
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
        onEditLine: () {},
        onOpenNotes: (_) {},
        onOpenNote: (_) {},
        onShareNote: (_) {},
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

  group('flowing from one face to the next', () {
    var mark = 0;
    Future<void> showSmall(
      WidgetTester tester, {
      required MeetingPlace place,
      bool notch = false,
    }) async {
      native(tester);
      answers['isSupported'] = (_) => true;
      answers['screen'] = (_) => notch
          ? <String, Object>{'notchWidth': 186.0, 'notchHeight': 37.0}
          : <String, Object>{};
      answers['show'] = (_) => tester.view.viewId;
      make();
      prefs.place = place;
      await tester.pumpWidget(
        wrapWithView: false,
        MeetingControlView(
          panel: panel,
          control: control,
          level: ValueNotifier(0),
          onEditLine: () {},
          onOpenNotes: (_) {},
          onOpenNote: (_) {},
          onShareNote: (_) {},
          onMicrophoneSettings: () {},
          increaseContrast: () => false,
          contrastChanges: const _NoChanges(),
        ),
      );
      recorder.value = Recording(
        call: _zoom,
        startedAt: DateTime.now(),
        hearing: MeetingHearing.callAndRoom,
      );
      await tester.pumpAndSettle();
      await tester.pump(MeetingControl.startedFor);
      await tester.pumpAndSettle();
      expect(control.face, isA<ControlLive>());
      expect(panel.aroundNotch, notch && place == MeetingPlace.topEdge);
    }

    Size? window() {
      final last =
          calls.lastWhere((call) => call.method == 'place').arguments as Map;
      return Size(last['width'] as double, last['height'] as double);
    }

    List<Size> placed() => [
      for (final call
          in calls.skip(mark).where((call) => call.method == 'place'))
        Size(
          (call.arguments as Map)['width'] as double,
          (call.arguments as Map)['height'] as double,
        ),
    ];

    Size drawn(WidgetTester tester) {
      final size = tester.getSize(find.byType(MeetingControlFace));
      return Size(size.width.ceilToDouble(), size.height.ceilToDouble());
    }

    /// Runs [frames] frames of a flow, checking at each that the window
    /// holds the whole shape.
    Future<void> frames(WidgetTester tester, int frames) async {
      for (var frame = 0; frame < frames; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        final shape = drawn(tester);
        expect(window()!.width, greaterThanOrEqualTo(shape.width));
        expect(window()!.height, greaterThanOrEqualTo(shape.height));
      }
    }

    for (final (place, notch) in [
      (MeetingPlace.topEdge, false),
      (MeetingPlace.topEdge, true),
      (MeetingPlace.corner, false),
    ]) {
      testWidgets(
        'the window takes once the size that holds both faces, the '
        'shape flows inside it, and the window takes the new face\'s size '
        'when it is over (${place.name}${notch ? ', around the notch' : ''})',
        (tester) async {
          await showSmall(tester, place: place, notch: notch);
          final small = drawn(tester);
          expect(window(), small);

          mark = calls.length;
          control.toggleOpen();
          await frames(tester, 30);
          final open = drawn(tester);
          expect(open.height, greaterThan(small.height));
          expect(placed(), [open], reason: 'growing: once, at the start');

          mark = calls.length;
          control.toggleOpen();
          await frames(tester, 10);
          expect(placed(), isEmpty, reason: 'the larger window holds the flow');
          expect(drawn(tester).height, lessThan(open.height));
          await frames(tester, 20);
          expect(placed(), [
            small,
          ], reason: 'and takes the new size at the end');
          expect(drawn(tester), small);

          recorder.value = const Ended(EndReason.stopped, null);
          await tester.pumpAndSettle();
        },
      );
    }

    testWidgets('a second change of face before the first has ended keeps '
        'the window holding every shape', (tester) async {
      await showSmall(tester, place: MeetingPlace.corner);
      final small = drawn(tester);
      mark = calls.length;
      control.toggleOpen();
      await frames(tester, 6);
      control.toggleOpen();
      await frames(tester, 6);
      control.toggleOpen();
      await frames(tester, 40);
      final open = drawn(tester);
      expect(open.height, greaterThan(small.height));
      expect(placed(), [open], reason: 'never shrunk under a face coming back');

      mark = calls.length;
      control.toggleOpen();
      await frames(tester, 6);
      control.toggleMenu();
      await frames(tester, 6);
      control.toggleMenu();
      await frames(tester, 40);
      expect(window(), drawn(tester));
      expect(placed().length, lessThanOrEqualTo(2));

      recorder.value = const Ended(EndReason.stopped, null);
      await tester.pumpAndSettle();
    });

    testWidgets('with Reduce Motion the window takes each new face\'s size '
        'at once, and only that', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await showSmall(tester, place: MeetingPlace.corner);
      final small = drawn(tester);
      mark = calls.length;
      control.toggleOpen();
      await tester.pump();
      await tester.pump();
      final open = drawn(tester);
      expect(placed(), [open]);
      mark = calls.length;
      control.toggleOpen();
      await tester.pump();
      await tester.pump();
      expect(placed(), [small]);
      await frames(tester, 30);
      expect(placed(), [small]);

      recorder.value = const Ended(EndReason.stopped, null);
      await tester.pumpAndSettle();
    });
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
          onEditLine: () {},
          onOpenNotes: (_) {},
          onOpenNote: (_) {},
          onShareNote: (_) {},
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

/// Holds a split between the recording kept and the next one started.
class _SplitRecorder extends MeetingRecorder {
  _SplitRecorder()
    : super(
        audio: FakeMeetingAudio(),
        folders: () => throw StateError('never records here'),
      );

  final between = Completer<void>();

  @override
  Future<void> split() async {
    final call = (value as InProgress).call;
    value = const Ended(EndReason.split, null);
    await between.future;
    value = Recording(
      call: call,
      startedAt: DateTime.now(),
      hearing: MeetingHearing.callAndRoom,
    );
  }
}
