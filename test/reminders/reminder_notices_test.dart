import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/reminders/reminder_notices.dart';
import 'package:material_ui/material_ui.dart';

import '../kapy_icon_finder.dart';

Future<void> pumpIn(WidgetTester tester, Widget child, {bool dark = true}) =>
    tester.pumpWidget(
      MaterialApp(
        theme: dark ? KapyTheme.dark() : KapyTheme.light(),
        home: Scaffold(
          body: Center(child: SizedBox(width: 352, child: child)),
        ),
      ),
    );

CalcPalette paletteAt(WidgetTester tester, Finder finder) =>
    Theme.of(tester.element(finder)).extension<CalcPalette>()!;

void main() {
  group('the can’t-remind line', () {
    CantRemindLine line(
      ReminderDevice device, {
      bool hasAsked = true,
      bool syncOn = true,
      List<String>? calls,
    }) => CantRemindLine(
      device: device,
      hasAsked: hasAsked,
      syncOn: syncOn,
      onAskPermission: () => calls?.add('ask'),
      onOpenSettings: () => calls?.add('settings'),
    );

    testWidgets('a phone says so, and mentions other devices only with sync', (
      tester,
    ) async {
      await pumpIn(tester, line(ReminderDevice.phone));
      expect(
        find.text(
          'Notifications are off for Kapy Notes, so this phone won’t show the '
          'reminder. Your other devices still\u00A0will.',
        ),
        findsOneWidget,
      );
      expect(find.text('Turn on in Settings'), findsOneWidget);
      expect(findKapyIcon(ReminderIcons.bellOff), findsOneWidget);
      await pumpIn(tester, line(ReminderDevice.phone, syncOn: false));
      expect(
        find.text(
          'Notifications are off for Kapy Notes, so this phone won’t show the '
          'reminder.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a Mac and a PC name their own settings', (tester) async {
      await pumpIn(tester, line(ReminderDevice.mac));
      expect(
        find.text(
          'Notifications are off for Kapy Notes on this Mac, so it won’t show '
          'this reminder. Your other devices still\u00A0will.',
        ),
        findsOneWidget,
      );
      expect(find.text('Open System Settings'), findsOneWidget);
      await pumpIn(tester, line(ReminderDevice.pc));
      expect(
        find.text(
          'Notifications are off for Kapy Notes on this PC, so it won’t show '
          'this reminder. Your other devices still\u00A0will.',
        ),
        findsOneWidget,
      );
      expect(find.text('Open Windows Settings'), findsOneWidget);
    });

    for (final device in [
      ReminderDevice.phone,
      ReminderDevice.mac,
      ReminderDevice.pc,
    ]) {
      testWidgets('before the first ask, ${device.words} asks for the OK', (
        tester,
      ) async {
        final calls = <String>[];
        await pumpIn(tester, line(device, hasAsked: false, calls: calls));
        expect(
          find.text(
            'Kapy Notes needs your OK to show reminders on ${device.words}.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Notifications are off'), findsNothing);
        expect(find.textContaining('Settings'), findsNothing);
        await tester.tap(find.text('Allow notifications'));
        expect(calls, ['ask']);
      });
    }

    testWidgets('after a no, the link opens settings and never asks', (
      tester,
    ) async {
      final calls = <String>[];
      await pumpIn(tester, line(ReminderDevice.phone, calls: calls));
      await tester.tap(find.text('Turn on in Settings'));
      await pumpIn(tester, line(ReminderDevice.mac, calls: calls));
      await tester.tap(find.text('Open System Settings'));
      await pumpIn(tester, line(ReminderDevice.pc, calls: calls));
      await tester.tap(find.text('Open Windows Settings'));
      expect(calls, ['settings', 'settings', 'settings']);
    });

    testWidgets('Linux says the app has to be running, as its bell does, '
        'and Keep running… opens Settings at that row', (tester) async {
      for (final asked in [false, true]) {
        final calls = <String>[];
        await pumpIn(
          tester,
          line(ReminderDevice.linux, hasAsked: asked, calls: calls),
        );
        expect(
          find.text(
            'Kapy Notes needs to be running on this computer to remind you. '
            'Your other devices still\u00A0will.',
          ),
          findsOneWidget,
        );
        expect(findKapyIcon(ReminderIcons.bellOff), findsOneWidget);
        expect(
          find.widgetWithText(TextButton, 'Keep running\u2026'),
          findsOneWidget,
        );
        await tester.tap(find.text('Keep running\u2026'));
        expect(calls, ['settings']);
      }
    });

    testWidgets('with nowhere to open, the line has no link', (tester) async {
      await pumpIn(
        tester,
        const CantRemindLine(
          device: ReminderDevice.linux,
          hasAsked: true,
          syncOn: false,
          onAskPermission: _nothing,
          onOpenSettings: null,
        ),
      );
      expect(
        find.text(
          'Kapy Notes needs to be running on this computer to remind you.',
        ),
        findsOneWidget,
      );
      expect(find.byType(TextButton), findsNothing);
    });

    for (final dark in [true, false]) {
      testWidgets('it sits on the fill with the link in accent words '
          '(${dark ? 'dark' : 'light'})', (tester) async {
        await pumpIn(tester, line(ReminderDevice.phone), dark: dark);
        final palette = paletteAt(tester, find.byType(CantRemindLine));
        final box = tester.widget<Container>(
          find
              .descendant(
                of: find.byType(ReminderNotice),
                matching: find.byType(Container),
              )
              .first,
        );
        expect(
          (box.decoration! as BoxDecoration).color,
          palette.controlBackground,
        );
        expect(
          tester.widget<Text>(find.text('Turn on in Settings')).style?.color,
          palette.accentText,
        );
      });
    }
  });

  testWidgets('late reminders on Android offer on-time ones', (tester) async {
    var allowed = 0;
    await pumpIn(tester, MayComeLateLine(onAllow: () => allowed++));
    expect(find.text('Reminders may come late on this phone.'), findsOneWidget);
    expect(findKapyIcon(ReminderIcons.bell), findsOneWidget);
    await tester.tap(find.text('Allow on-time reminders'));
    expect(allowed, 1);
  });

  for (final (platform, screen, words) in [
    (TargetPlatform.iOS, const Size(1179, 2556), 'this phone'),
    (TargetPlatform.iOS, const Size(2048, 2732), 'this iPad'),
    (TargetPlatform.android, const Size(1080, 2400), 'this phone'),
    (TargetPlatform.android, const Size(2560, 1600), 'this tablet'),
  ]) {
    testWidgets('on ${platform.name} with a ${screen.shortestSide ~/ 2} pt '
        'screen, the lines say "$words" (KAP-981)', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.display.size = screen;
      tester.view.display.devicePixelRatio = 2;
      addTearDown(tester.view.display.reset);
      await pumpIn(
        tester,
        Column(
          children: [
            MayComeLateLine(onAllow: () {}),
            CantRemindLine(
              device: ReminderDevice.phone,
              hasAsked: true,
              syncOn: false,
              onAskPermission: () {},
              onOpenSettings: () {},
            ),
          ],
        ),
      );
      expect(find.text('Reminders may come late on $words.'), findsOneWidget);
      expect(
        find.text(
          'Notifications are off for Kapy Notes, so $words won’t show the '
          'reminder.',
        ),
        findsOneWidget,
      );
    });
  }

  group('the bell in the info line', () {
    for (final dark in [true, false]) {
      testWidgets('rings in accent until this device cannot remind '
          '(${dark ? 'dark' : 'light'})', (tester) async {
        var tapped = 0;
        await pumpIn(
          tester,
          Row(
            children: [
              ReminderMark(
                key: const ValueKey('on'),
                time: '10:00',
                phone: false,
                onTap: () => tapped++,
              ),
              ReminderMark(
                key: const ValueKey('off'),
                time: '10:30',
                phone: false,
                off: true,
                device: ReminderDevice.mac,
                onTap: () => tapped++,
              ),
            ],
          ),
          dark: dark,
        );
        final palette = paletteAt(tester, find.byKey(const ValueKey('on')));
        final scheme = Theme.of(
          tester.element(find.byKey(const ValueKey('on'))),
        ).colorScheme;
        Color? fill(String key) =>
            (tester
                        .widget<Container>(
                          find.descendant(
                            of: find.byKey(ValueKey(key)),
                            matching: find.byType(Container),
                          ),
                        )
                        .decoration!
                    as BoxDecoration)
                .color;
        KapyIcon icon(String key) => tester.widget<KapyIcon>(
          find.descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(KapyIcon),
          ),
        );
        expect(fill('on'), scheme.primaryContainer);
        expect(icon('on').icon, ReminderIcons.bell);
        expect(icon('on').color, palette.accent);
        expect(
          tester.widget<Text>(find.text('10:00')).style?.color,
          palette.textPrimary,
        );
        expect(fill('off'), palette.controlBackground);
        expect(icon('off').icon, ReminderIcons.bellOff);
        expect(icon('off').color, palette.textTertiary);
        expect(
          find.byTooltip('Notifications are off on this Mac.'),
          findsOneWidget,
        );
        await tester.tap(find.text('10:00'));
        await tester.tap(find.text('10:30'));
        expect(tapped, 2);
      });
    }

    testWidgets('on Linux the crossed bell says the app must be running', (
      tester,
    ) async {
      await pumpIn(
        tester,
        ReminderMark(
          time: '10:00',
          phone: false,
          off: true,
          device: ReminderDevice.linux,
          onTap: () {},
        ),
      );
      expect(
        find.byTooltip('Kapy Notes needs to be running to remind you.'),
        findsOneWidget,
      );
      expect(findKapyIcon(ReminderIcons.bellOff), findsOneWidget);
    });

    testWidgets('a phone shows the bell and time in accent, no chip', (
      tester,
    ) async {
      await pumpIn(
        tester,
        Row(
          children: [
            ReminderMark(time: '10:00', phone: true, onTap: () {}),
            ReminderMark(time: '10:30', phone: true, off: true, onTap: () {}),
          ],
        ),
      );
      final palette = paletteAt(tester, find.byType(Row).first);
      expect(
        tester.widget<Text>(find.text('10:00')).style?.color,
        palette.accentText,
      );
      expect(
        tester.widget<Text>(find.text('10:30')).style?.color,
        palette.textTertiary,
      );
      expect(
        find.byTooltip('Notifications are off on this phone.'),
        findsOneWidget,
      );
    });
  });
}

void _nothing() {}
