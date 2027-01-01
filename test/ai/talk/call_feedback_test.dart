import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/talk/call_feedback.dart';
import 'package:kapy_notes/sync/sync_api.dart' show appHeader;
import 'package:kapy_notes/ai/talk/talk_hearing.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/store_updates.dart';
import 'package:kapy_notes/ui/floating_glass.dart';
import 'package:kapy_notes/ui/kapy_ai/call_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../ai_fakes.dart';
import '../../support/store_updates.dart';

void main() {
  late MemoryStore store;
  late CallFeedback feedback;
  late List<Uri> visits;
  CallReport? answer;

  setUp(() {
    store = MemoryStore();
    feedback = CallFeedback(store, userId: () => 'owner', token: () => null);
    visits = [];
    answer = null;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
  });
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  Future<BuildContext> page(
    WidgetTester tester, {
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(theme: KapyTheme.light(), home: const Scaffold()),
    );
    return tester.element(find.byType(Scaffold));
  }

  for (final (platform, size) in [
    (TargetPlatform.iOS, const Size(390, 844)),
    (TargetPlatform.android, const Size(360, 800)),
    (TargetPlatform.iOS, const Size(1024, 768)),
    (TargetPlatform.macOS, const Size(1280, 800)),
    (TargetPlatform.windows, const Size(1280, 800)),
    (TargetPlatform.linux, const Size(1280, 800)),
  ]) {
    testWidgets('the rating stays centred as it grows on $platform at $size', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      final context = await page(tester, size: size);
      showCallFeedback(
        context,
        feedback: feedback,
        openReview: () async => true,
      );
      await tester.pumpAndSettle();
      final surface = find.byType(FloatingGlass);
      final first = tester.getRect(surface);
      expect(first.center, size.center(Offset.zero));
      expect(first.width, AppPlatform.isMobile ? lessThanOrEqualTo(340) : 420);
      await tester.tap(find.byKey(const ValueKey('call-star-2')));
      await tester.pumpAndSettle();
      final expanded = tester.getRect(surface);
      expect(expanded.center, first.center);
      expect(expanded.height, greaterThan(first.height));
      expect(find.text('What went wrong?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets(
    'at large text on a small phone the keyboard leaves the field and Send reachable',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final context = await page(tester, size: const Size(320, 568));
      showCallFeedback(
        context,
        feedback: feedback,
        openReview: () async => true,
      ).then((value) => answer = value);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('call-star-3')));
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      await tester.ensureVisible(field);
      await tester.enterText(field, 'Missed a word');
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      expect(field.hitTestable(), findsOneWidget);
      final send = find.text('Send feedback');
      await tester.ensureVisible(send);
      await tester.pumpAndSettle();
      expect(tester.getBottomRight(send).dy, lessThan(288));
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(answer?.comment, 'Missed a word');
      expect(answer?.stars, 3);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  Future<void> open(WidgetTester tester, int stars) async {
    final context = await page(tester);
    final updates = fakeStoreUpdates(
      store,
      launch: (url) async {
        visits.add(url);
        return true;
      },
    );
    showCallFeedback(
      context,
      feedback: feedback,
      openReview: updates.openReviewPage,
    ).then((value) => answer = value);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('call-star-$stars')));
    await tester.pumpAndSettle();
  }

  testWidgets('the picker marks the default and returns the chosen step', (
    tester,
  ) async {
    final context = await page(tester);
    final choice = pickCallSensitivity(context, TalkSensitivity.normal);
    await tester.pumpAndSettle();
    for (final value in TalkSensitivity.values) {
      expect(find.text(value.label), findsOneWidget);
    }
    await tester.tap(find.text('Less'));
    await tester.pumpAndSettle();
    expect(await choice, TalkSensitivity.low);
  });

  testWidgets(
    'under five: several problems, optional text and no store handoff',
    (tester) async {
      await open(tester, 4);
      for (final problem in CallProblem.values) {
        expect(find.text(problem.label), findsOneWidget);
      }
      await tester.tap(find.text('It was slow'));
      await tester.tap(find.text('Background noise'));
      await tester.pump();
      await tester.enterText(
        find.byType(TextField),
        'The first word went missing.',
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pumpAndSettle();
      final send = find.text('Send feedback');
      await tester.ensureVisible(send);
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(answer?.stars, 4);
      expect(answer?.comment, 'The first word went missing.');
      expect(answer?.problems, {CallProblem.noise, CallProblem.slow});
      expect(visits, isEmpty);
    },
  );

  for (final ios in [true, false]) {
    final name = ios ? 'the App Store' : 'Google Play';
    testWidgets('a low score keeps the quiet $name link and the draft', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = ios
          ? TargetPlatform.iOS
          : TargetPlatform.android;
      await open(tester, 2);
      expect(find.widgetWithText(Dialog, 'How was your call?'), findsOneWidget);
      expect(find.text('Would you rate us on $name?'), findsNothing);
      expect(find.text('Rate Kapy Notes'), findsNothing);
      await tester.enterText(find.byType(TextField), 'First word missing');
      final link = find.widgetWithText(TextButton, 'Rate Kapy Notes on $name');
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(visits, [
        ios ? StoreUpdates.appStoreReview : StoreUpdates.playApp,
      ]);
      expect(find.text('First word missing'), findsOneWidget);
      expect(find.text('Send feedback'), findsOneWidget);
      expect(answer, isNull);
    });

    testWidgets('five stars: only a tap opens $name, with no private report', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = ios
          ? TargetPlatform.iOS
          : TargetPlatform.android;
      await open(tester, 5);
      expect(find.text('How was your call?'), findsNothing);
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text('Would you rate us on $name?'), findsOneWidget);
      expect(find.text('What went wrong?'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(visits, isEmpty);
      final button = find.ancestor(
        of: find.text('Rate Kapy Notes'),
        matching: find.bySubtype<FilledButton>(),
      );
      final mark = tester.widget<KapyIcon>(
        find.descendant(of: button, matching: find.byType(KapyIcon)),
      );
      expect(mark.icon, ios ? KapyIcons.appStore : KapyIcons.playStore);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(visits, [
        ios ? StoreUpdates.appStoreReview : StoreUpdates.playApp,
      ]);
      expect(answer, isNull);
      expect(find.text('How was your call?'), findsNothing);
    });
  }

  testWidgets('Not now hides the link for seven days, not private feedback', (
    tester,
  ) async {
    await open(tester, 5);
    final start = clock.now();
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    feedback = CallFeedback(store, userId: () => 'owner', token: () => null);
    await open(tester, 2);
    expect(find.textContaining('Rate Kapy Notes'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('call-star-5')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Dialog, 'How was your call?'), findsOneWidget);
    expect(find.textContaining('Would you rate us'), findsNothing);
    expect(find.text('Rate Kapy Notes'), findsNothing);
    expect(find.text('Done'), findsOneWidget);
    expect(visits, isEmpty);
    for (final days in [6, 7]) {
      withClock(Clock.fixed(start.add(Duration(days: days))), () {
        expect(feedback.offerReview, days == 7);
      });
    }
  });

  test(
    'offline answers survive a restart and an undeployed route, scoped to the caller',
    () async {
      PackageInfo.setMockInitialValues(
        appName: 'Kapy Notes',
        packageName: 'test',
        version: '1.43.0',
        buildNumber: '121',
        buildSignature: '',
      );
      final sent = <http.Request>[];
      var owner = 'owner';
      CallFeedback restart() => CallFeedback(
        store,
        userId: () => owner,
        token: () => 'session',
        client: MockClient((request) async {
          sent.add(request);
          if (sent.length == 1) throw http.ClientException('offline');
          return http.Response('', sent.length == 2 ? 404 : 204);
        }),
      );
      await restart().save(owner, (stars: 5, problems: {}, comment: ''));
      expect(sent, isEmpty);
      await restart().save(owner, (
        stars: 3,
        problems: {CallProblem.noise},
        comment: ' A hum ',
      ));
      expect(sent, hasLength(1));
      owner = 'someone else';
      await restart().retry();
      expect(sent, hasLength(1));
      owner = 'owner';
      await restart().retry();
      await restart().retry();
      await restart().retry();
      expect(sent, hasLength(3));
      expect(sent.map((r) => r.body).toSet(), hasLength(1));
      expect(sent.first.url.path, '/voice/feedback');
      expect(
        sent.map((r) => r.headers[appHeader]),
        everyElement('1.43.0+121'),
      );
      final body = jsonDecode(sent.first.body) as Map;
      expect(body.remove('id'), isA<String>());
      expect(body, {
        'stars': 3,
        'problems': ['noise'],
        'comment': 'A hum',
        'version': '1.43.0+121',
        'system': 'iOS',
      });
    },
  );

  for (final (platform, system) in [
    (TargetPlatform.macOS, 'macOS'),
    (TargetPlatform.windows, 'Windows'),
    (TargetPlatform.linux, 'Linux'),
  ]) {
    test(
      '$system reports wait and retry, and five stars are not stored',
      () async {
        AppPlatform.debugTargetPlatformOverride = platform;
        PackageInfo.setMockInitialValues(
          appName: 'Kapy Notes',
          packageName: 'test',
          version: '1.44.0',
          buildNumber: '1',
          buildSignature: '',
        );
        final sent = <http.Request>[];
        final local = MemoryStore();
        final reports = CallFeedback(
          local,
          userId: () => 'owner',
          token: () => 'session',
          client: MockClient((request) async {
            sent.add(request);
            return http.Response('', sent.length == 1 ? 500 : 204);
          }),
        );
        await reports.save('owner', (stars: 5, problems: {}, comment: 'great'));
        expect(sent, isEmpty);
        await reports.save('owner', (
          stars: 2,
          problems: {CallProblem.slow},
          comment: ' late ',
        ));
        expect(sent, hasLength(1));
        expect(jsonDecode(sent.single.body)['system'], system);
        await reports.retry();
        expect(jsonDecode(sent.last.body), {
          'id': isA<String>(),
          'stars': 2,
          'problems': ['slow'],
          'comment': 'late',
          'version': '1.44.0+1',
          'system': system,
        });
      },
    );

    testWidgets('on $system five stars thanks and closes, with no store page', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      final context = await page(tester, size: const Size(1280, 800));
      showCallFeedback(
        context,
        feedback: feedback,
        openReview: () async {
          visits.add(Uri.parse('https://store.example/review'));
          return true;
        },
      ).then((value) => answer = value);
      await tester.pumpAndSettle();
      expect(find.text('How was your call?'), findsOneWidget);
      expect(find.textContaining('Rate Kapy Notes'), findsNothing);
      expect(find.textContaining('Would you rate us'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('How was your call?'), findsNothing);

      showCallFeedback(
        context,
        feedback: feedback,
        openReview: () async => true,
      ).then((value) => answer = value);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('call-star-3')));
      await tester.pumpAndSettle();
      expect(find.text('What went wrong?'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.textContaining('Rate Kapy Notes'), findsNothing);
      await tester.tap(find.text('It was slow'));
      await tester.enterText(find.byType(TextField), 'A little late');
      await tester.tap(find.text('Send feedback'));
      await tester.pumpAndSettle();
      expect(answer?.stars, 3);
      expect(answer?.comment, 'A little late');
      expect(answer?.problems, {CallProblem.slow});
      expect(visits, isEmpty);

      answer = null;
      showCallFeedback(
        context,
        feedback: feedback,
        openReview: () async => true,
      ).then((value) => answer = value);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('call-star-5')));
      await tester.pump();
      expect(find.text('Thank you.'), findsOneWidget);
      expect(find.text('How was your call?'), findsOneWidget);
      expect(find.text('Done'), findsNothing);
      expect(find.textContaining('Rate Kapy Notes'), findsNothing);
      expect(find.textContaining('Would you rate us'), findsNothing);
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(answer, isNull);
      expect(visits, isEmpty);
    }, variant: TargetPlatformVariant.only(platform));

    testWidgets(
      'on $system Tab and Enter reach the stars, the problems and Send',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        final context = await page(tester, size: const Size(1280, 800));
        showCallFeedback(
          context,
          feedback: feedback,
          openReview: () async => true,
        ).then((value) => answer = value);
        await tester.pumpAndSettle();

        Future<void> tab() async {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }

        String? focusedKey() {
          String? value;
          FocusManager.instance.primaryFocus?.context?.visitAncestorElements((
            element,
          ) {
            final key = element.widget.key;
            if (key is ValueKey<String>) {
              value = key.value;
              return false;
            }
            return true;
          });
          return value;
        }

        for (var n = 1; n <= 5; n++) {
          await tab();
          expect(focusedKey(), 'call-star-$n');
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        showCallFeedback(
          context,
          feedback: feedback,
          openReview: () async => true,
        ).then((value) => answer = value);
        await tester.pumpAndSettle();
        for (var n = 0; n < 2; n++) {
          await tab();
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('What went wrong?'), findsOneWidget);
        String? landed;
        for (
          var n = 0;
          n < 8 && landed?.startsWith('call-problem-') != true;
          n++
        ) {
          await tab();
          landed = focusedKey();
        }
        expect(landed, 'call-problem-noise');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(
          tester
              .widgetList<KapyIcon>(find.byType(KapyIcon))
              .where((icon) => icon.icon == KapyIcons.checkCircleRounded),
          isNotEmpty,
        );
        bool fieldFocused() =>
            FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<EditableText>() !=
            null;
        for (var n = 0; n < 8 && !fieldFocused(); n++) {
          await tab();
        }
        expect(fieldFocused(), isTrue);
        await tester.enterText(find.byType(TextField), 'Quiet at the start');
        String? afterField;
        for (var n = 0; n < 4 && afterField != 'call-send'; n++) {
          await tab();
          afterField = focusedKey();
        }
        expect(afterField, 'call-send');
        tester.testTextInput.hide();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(answer?.stars, 2);
        expect(answer?.comment, 'Quiet at the start');
        expect(answer?.problems, {CallProblem.noise});
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }
}
