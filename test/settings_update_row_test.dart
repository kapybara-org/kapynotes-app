import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/core/app_image.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/appimage_update_installer.dart';
import 'package:kapy_notes/data/update_checker.dart';
import 'package:kapy_notes/data/update_installer.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_update_installer.dart';
import 'update_test_fixtures.dart';
import 'support/update_row.dart';
import 'test_fonts.dart';

/// What the updates row says, in the order a person reads it: its title, the
/// quiet line beside the button, and the button, each null when absent.
void expectRow(
  WidgetTester tester, {
  required String title,
  String? status,
  String? button,
}) {
  expect(find.text(title), findsOneWidget, reason: 'title');
  final line = find.byKey(const ValueKey('update-status'));
  if (status == null) {
    expect(line, findsNothing, reason: 'status');
  } else {
    expect(tester.widget<Text>(line).data, status, reason: 'status');
  }
  final action = find.byKey(const ValueKey('update-action'));
  if (button == null) {
    expect(action, findsNothing, reason: 'button');
    expect(find.widgetWithText(TextButton, 'Download'), findsNothing);
  } else {
    final label = tester.widget<Text>(
      find.descendant(of: action, matching: find.byType(Text)),
    );
    expect(label.data, button, reason: 'button');
    expect(
      tester.widget<TextButton>(find.byType(TextButton).last).onPressed,
      isNotNull,
      reason: 'a button that shows is a button that works',
    );
  }
}

List<Object?> mockLaunches() {
  final launched = <Object?>[];
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'launch') launched.add(call.arguments);
        return true;
      });
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  return launched;
}

void main() {
  setUpAll(loadTestFonts);

  Finder action() => find.byKey(const ValueKey('update-action'));

  group('on macOS', () {
    testWidgets('an app that has never checked offers the check', (
      tester,
    ) async {
      final store = UpdateRowStore();
      await pumpUpdateRow(tester, store, updateRowChecker(store));

      expectRow(
        tester,
        title: 'Check for updates',
        status: 'Checks once a day',
        button: 'Check',
      );
    });

    testWidgets('a check in progress says so and offers nothing', (
      tester,
    ) async {
      final store = UpdateRowStore();
      final answer = Completer<http.Response>();
      final updates = updateRowChecker(
        store,
        client: MockClient((_) => answer.future),
      );
      await pumpUpdateRow(tester, store, updates);

      await tester.tap(action());
      await tester.pump();
      expectRow(tester, title: 'Checking for updates');

      answer.complete(
        http.Response('{"version": "1.0.0", "build": 1, "notesUrl": ""}', 200),
      );
      await tester.pumpAndSettle();
      expectRow(
        tester,
        title: 'Up to date',
        status: 'Checked today',
        button: 'Check',
      );
    });

    testWidgets('an app that is current says when it last checked', (
      tester,
    ) async {
      final store = UpdateRowStore()..seedCheck(version: null);
      await pumpUpdateRow(tester, store, updateRowChecker(store));

      expectRow(
        tester,
        title: 'Up to date',
        status: 'Checked today',
        button: 'Check',
      );
    });

    testWidgets('with automatic downloads off, a release waits for Download', (
      tester,
    ) async {
      final store = UpdateRowStore()
        ..put('updates.autoDownload.v1', false)
        ..seedCheck();
      final installer = FakeUpdateInstaller();
      await pumpUpdateRow(
        tester,
        store,
        updateRowChecker(store, installer: installer),
      );

      expectRow(
        tester,
        title: 'Version 1.0.1 available',
        status: 'Current 1.0.0',
        button: 'Download',
      );
      expect(installer.downloads, isEmpty);
    });

    testWidgets('a background download says so and offers no Download', (
      tester,
    ) async {
      final store = UpdateRowStore()..seedCheck();
      final installer = FakeUpdateInstaller(progress: null);
      final updates = updateRowChecker(store, installer: installer);
      await updates.checkIfDue();
      await pumpUpdateRow(tester, store, updates);

      expect(updates.isDownloading, isTrue);
      expectRow(
        tester,
        title: 'Downloading version 1.0.1',
        status: 'In the background · Current 1.0.0',
      );
      expect(installer.downloads, hasLength(1));
    });

    testWidgets('a download that reports progress shows it, still with no '
        'button', (tester) async {
      final store = UpdateRowStore()..seedCheck();
      final installer = FakeUpdateInstaller();
      final updates = updateRowChecker(store, installer: installer);
      await updates.checkIfDue();
      await pumpUpdateRow(tester, store, updates);

      expectRow(
        tester,
        title: 'Downloading version 1.0.1',
        status: '50% · Current 1.0.0',
      );
    });

    testWidgets('Download starts one download and takes itself away', (
      tester,
    ) async {
      final store = UpdateRowStore()
        ..put('updates.autoDownload.v1', false)
        ..seedCheck();
      final installer = FakeUpdateInstaller();
      final updates = updateRowChecker(store, installer: installer);
      await pumpUpdateRow(tester, store, updates);

      await tester.tap(action());
      await tester.pump();

      expectRow(
        tester,
        title: 'Downloading version 1.0.1',
        status: '50% · Current 1.0.0',
      );
      expect(installer.downloads, hasLength(1));
      expect(await updates.download(), isFalse);
      expect(installer.downloads, hasLength(1));

      installer.finish();
      await tester.pumpAndSettle();
      expectRow(
        tester,
        title: 'Version 1.0.1 is ready',
        button: 'Update and restart',
      );
      expect(installer.downloads, hasLength(1));
    });

    testWidgets('a download that fails says why and offers Download again', (
      tester,
    ) async {
      final store = UpdateRowStore()
        ..put('updates.autoDownload.v1', false)
        ..seedCheck();
      final installer = FakeUpdateInstaller();
      await pumpUpdateRow(
        tester,
        store,
        updateRowChecker(store, installer: installer),
      );

      await tester.tap(action());
      await tester.pump();
      installer.fail('The download was interrupted');
      await tester.pumpAndSettle();
      expectRow(
        tester,
        title: 'Version 1.0.1 available',
        status: 'The download was interrupted',
        button: 'Download',
      );

      await tester.tap(action());
      await tester.pump();
      expectRow(
        tester,
        title: 'Downloading version 1.0.1',
        status: '50% · Current 1.0.0',
      );
      expect(installer.downloads, hasLength(2));
    });

    testWidgets('a release on disk offers the restart and nothing else', (
      tester,
    ) async {
      final store = UpdateRowStore()..seedCheck();
      final installer = FakeUpdateInstaller()
        ..onDisk = const StagedUpdate(version: '1.0.1', build: 2);
      final updates = updateRowChecker(store, installer: installer);
      await updates.checkIfDue();
      await pumpUpdateRow(tester, store, updates);

      expectRow(
        tester,
        title: 'Version 1.0.1 is ready',
        button: 'Update and restart',
      );
      expect(installer.downloads, isEmpty);
    });

    testWidgets('a check over a release on disk keeps the restart', (
      tester,
    ) async {
      final store = UpdateRowStore()..seedCheck();
      final installer = FakeUpdateInstaller()
        ..onDisk = const StagedUpdate(version: '1.0.1', build: 2);
      final answer = Completer<http.Response>();
      final updates = updateRowChecker(
        store,
        installer: installer,
        client: MockClient((_) => answer.future),
      );
      await updates.checkIfDue();
      await pumpUpdateRow(tester, store, updates);

      unawaited(updates.check());
      await tester.pump();
      expect(updates.isChecking, isTrue);
      expectRow(
        tester,
        title: 'Version 1.0.1 is ready',
        button: 'Update and restart',
      );

      answer.complete(http.Response('', 500));
      await tester.pumpAndSettle();
      expectRow(
        tester,
        title: 'Version 1.0.1 is ready',
        button: 'Update and restart',
      );
    });

    testWidgets('a newer release downloading beats the older one on disk', (
      tester,
    ) async {
      final store = UpdateRowStore()..seedCheck(version: '1.0.2');
      final installer = FakeUpdateInstaller(progress: null)
        ..onDisk = const StagedUpdate(version: '1.0.1', build: 2);
      final updates = updateRowChecker(store, installer: installer);
      await updates.checkIfDue();
      await pumpUpdateRow(tester, store, updates);

      expectRow(
        tester,
        title: 'Downloading version 1.0.2',
        status: 'In the background · Current 1.0.0',
      );
    });

    testWidgets('an install that fails says why and keeps the restart', (
      tester,
    ) async {
      final store = UpdateRowStore()..seedCheck();
      final installer = FakeUpdateInstaller(quitsTheApp: true)
        ..onDisk = const StagedUpdate(version: '1.0.1', build: 2)
        ..installError = const UpdateInstallerException(
          'The installer is gone',
        );
      final updates = updateRowChecker(store, installer: installer);
      await updates.checkIfDue();
      await pumpUpdateRow(tester, store, updates);

      await tester.tap(action());
      await tester.pumpAndSettle();
      expectRow(
        tester,
        title: 'Version 1.0.1 is ready',
        status: 'The installer is gone',
        button: 'Update and restart',
      );
    });

    testWidgets('restarting says so, offers nothing, and comes back if the '
        'app never quits', (tester) async {
      final store = UpdateRowStore()..seedCheck();
      final installer = FakeUpdateInstaller(quitsTheApp: true)
        ..onDisk = const StagedUpdate(version: '1.0.1', build: 2);
      final updates = updateRowChecker(store, installer: installer);
      await updates.checkIfDue();
      await pumpUpdateRow(tester, store, updates);

      await tester.tap(action());
      await tester.pump();
      expectRow(tester, title: 'Restarting to update');
      expect(installer.installs, 1);

      await tester.pump(UpdateChecker.restartTimeout);
      expectRow(
        tester,
        title: 'Version 1.0.1 is ready',
        status: 'Kapy Notes did not restart',
        button: 'Update and restart',
      );
    });
  });

  group('on Windows', () {
    testWidgets('a download in progress shows its percentage and no button', (
      tester,
    ) async {
      final store = UpdateRowStore()..seedCheck();
      final installer = FakeUpdateInstaller();
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final updates = updateRowChecker(store, installer: installer);
      await updates.checkIfDue();
      await pumpUpdateRow(
        tester,
        store,
        updates,
        platform: TargetPlatform.windows,
      );

      expectRow(
        tester,
        title: 'Downloading version 1.0.1',
        status: '50% · Current 1.0.0',
      );
      expect(installer.downloads, hasLength(1));
    });

    testWidgets('a downloaded release restarts through the installer', (
      tester,
    ) async {
      final store = UpdateRowStore()..seedCheck();
      final installer = FakeUpdateInstaller()
        ..onDisk = const StagedUpdate(version: '1.0.1', build: null);
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final updates = updateRowChecker(store, installer: installer);
      await updates.checkIfDue();
      await pumpUpdateRow(
        tester,
        store,
        updates,
        platform: TargetPlatform.windows,
      );

      expectRow(
        tester,
        title: 'Version 1.0.1 is ready',
        button: 'Update and restart',
      );
      await tester.tap(action());
      await tester.pump();
      expect(installer.installs, 1);
      expectRow(tester, title: 'Restarting to update');
    });
  });

  group('on Linux', () {
    testWidgets('a release is a Download that opens the page, with no '
        'automatic downloads to switch', (tester) async {
      final store = UpdateRowStore()..seedCheck(linux: true);
      final launched = mockLaunches();
      await pumpUpdateRow(
        tester,
        store,
        updateRowChecker(store),
        platform: TargetPlatform.linux,
      );

      expectRow(
        tester,
        title: 'Version 1.0.1 available',
        status: 'Current 1.0.0',
        button: 'Download',
      );
      expect(find.byKey(const ValueKey('update-auto-download')), findsNothing);
      expect(
        find.textContaining('Download opens the new version in your browser'),
        findsOneWidget,
      );

      await tester.tap(action());
      await tester.pumpAndSettle();
      expect(
        launched.single,
        containsPair('url', 'https://example.test/linux'),
      );
      expectRow(
        tester,
        title: 'Version 1.0.1 available',
        status: 'Current 1.0.0',
        button: 'Download',
      );
    });

    testWidgets('a check in progress says so and offers nothing', (
      tester,
    ) async {
      final store = UpdateRowStore();
      final answer = Completer<http.Response>();
      await pumpUpdateRow(
        tester,
        store,
        updateRowChecker(store, client: MockClient((_) => answer.future)),
        platform: TargetPlatform.linux,
      );

      await tester.tap(action());
      await tester.pump();
      expectRow(tester, title: 'Checking for updates');

      answer.complete(
        http.Response('{"version": "1.0.0", "build": 1, "notesUrl": ""}', 200),
      );
      await tester.pumpAndSettle();
      expectRow(
        tester,
        title: 'Up to date',
        status: 'Checked today',
        button: 'Check',
      );
    });

    group('from an AppImage it can replace', () {
      setUp(() => AppPlatform.debugIsReplaceableAppImageOverride = true);
      tearDown(() => AppPlatform.debugIsReplaceableAppImageOverride = null);

      testWidgets('downloads in the background and restarts into the '
          'release, with the same words and switch as Windows', (tester) async {
        final store = UpdateRowStore()..seedCheck(linux: true, appImage: true);
        final launched = mockLaunches();
        final installer = FakeUpdateInstaller();
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final updates = updateRowChecker(store, installer: installer);
        await updates.checkIfDue();
        await pumpUpdateRow(
          tester,
          store,
          updates,
          platform: TargetPlatform.linux,
        );

        expectRow(
          tester,
          title: 'Downloading version 1.0.1',
          status: '50% · Current 1.0.0',
        );
        expect(find.byKey(const ValueKey('update-auto-download')), findsOne);
        expect(
          find.text(
            'Checks for updates daily and downloads them in the background. '
            'A downloaded update installs when you choose Update and restart.',
          ),
          findsOne,
        );

        installer.finish();
        await tester.pumpAndSettle();
        expectRow(
          tester,
          title: 'Version 1.0.1 is ready',
          button: 'Update and restart',
        );
        await tester.tap(action());
        await tester.pump();
        expect(installer.installs, 1);
        expectRow(tester, title: 'Restarting to update');
        expect(launched, isEmpty, reason: 'no browser');
      });

      // The real installer on a real AppImage, so the feed alone decides
      // whether this computer has a package. Nothing is downloaded.
      UpdateChecker withFeed(UpdateRowStore store, Object? appImage) {
        final folder = Directory.systemTemp.createTempSync('kn-row');
        addTearDown(() => folder.deleteSync(recursive: true));
        final file = File('${folder.path}/Kapy Notes.AppImage')
          ..writeAsBytesSync(testAppImage(testX64));
        const LinuxFiles().setPermissions(file.path, 0x1ED);
        final running = RunningAppImage.detect(
          environment: {'APPIMAGE': file.path, 'APPDIR': '/tmp/.mount_KapyNo1'},
          executable: '/tmp/.mount_KapyNo1/usr/lib/kapynotes/kapynotes',
          architecture: 'x86_64',
        )!;
        return updateRowChecker(
          store,
          installer: AppImageUpdateInstaller(
            appImage: running,
            client: MockClient((_) async => fail('nothing downloads')),
          ),
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'version': '1.0.1',
                'build': 2,
                'notesUrl': 'https://example.test/notes',
                'downloadUrl': 'https://example.test/linux',
                'appImage': ?appImage,
              }),
              200,
            ),
          ),
        );
      }

      for (final (feed, appImage) in [
        ('with no AppImages', null),
        (
          'with no AppImage for this processor',
          {
            'aarch64': {
              'url': 'https://example.test/KapyNotes-aarch64.AppImage',
              'length': 1024,
              'dsaSignature': 'c2lnbmF0dXJl',
            },
          },
        ),
      ]) {
        testWidgets('a release $feed says so, and Download opens its page', (
          tester,
        ) async {
          final store = UpdateRowStore();
          final launched = mockLaunches();
          AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
          addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
          final updates = withFeed(store, appImage);
          await updates.checkIfDue();
          await pumpUpdateRow(
            tester,
            store,
            updates,
            platform: TargetPlatform.linux,
          );

          expectRow(
            tester,
            title: 'Version 1.0.1 available',
            status: 'Current 1.0.0',
            button: 'Download',
          );
          expect(
            find.text(
              "This AppImage can't update itself to the new version. "
              'Download opens it in your browser, to use in place of this one.',
            ),
            findsOne,
          );

          await tester.tap(action());
          await tester.pumpAndSettle();
          expect(
            launched.single,
            containsPair('url', 'https://example.test/linux'),
          );
          expectRow(
            tester,
            title: 'Version 1.0.1 available',
            status: 'Current 1.0.0',
            button: 'Download',
          );
          updates.dispose();
        });
      }

      testWidgets('with automatic downloads off, Download fetches it in the '
          'app rather than opening the page', (tester) async {
        final store = UpdateRowStore()
          ..put('updates.autoDownload.v1', false)
          ..seedCheck(linux: true, appImage: true);
        final launched = mockLaunches();
        final installer = FakeUpdateInstaller();
        await pumpUpdateRow(
          tester,
          store,
          updateRowChecker(store, installer: installer),
          platform: TargetPlatform.linux,
        );

        expectRow(
          tester,
          title: 'Version 1.0.1 available',
          status: 'Current 1.0.0',
          button: 'Download',
        );
        expect(
          find.text(
            'Checks for updates daily. Nothing downloads until you choose '
            'Download.',
          ),
          findsOne,
        );

        await tester.tap(action());
        await tester.pump();
        expect(installer.downloads.single.appImages.keys, ['x86_64']);
        expect(launched, isEmpty);
        expectRow(
          tester,
          title: 'Downloading version 1.0.1',
          status: '50% · Current 1.0.0',
        );
      });
    });

    testWidgets('a Flatpak has no row, because Flatpak does the updating', (
      tester,
    ) async {
      AppPlatform.debugIsFlatpakOverride = true;
      addTearDown(() => AppPlatform.debugIsFlatpakOverride = null);
      final store = UpdateRowStore()..seedCheck(linux: true);
      await pumpUpdateRow(
        tester,
        store,
        updateRowChecker(store),
        platform: TargetPlatform.linux,
      );

      expect(action(), findsNothing);
      expect(find.byKey(const ValueKey('update-auto-download')), findsNothing);
      expect(
        find.textContaining('Flatpak keeps Kapy Notes up to date'),
        findsOne,
      );
    });

    testWidgets('a .deb with its apt source has no row and no Download, '
        "because the system's updates bring new versions", (tester) async {
      AppPlatform.debugIsUpdatedByAptOverride = true;
      addTearDown(() => AppPlatform.debugIsUpdatedByAptOverride = null);
      final store = UpdateRowStore()..seedCheck(linux: true);
      await pumpUpdateRow(
        tester,
        store,
        updateRowChecker(store),
        platform: TargetPlatform.linux,
      );

      expect(action(), findsNothing);
      expect(find.text('Version 1.0.1 available'), findsNothing);
      expect(find.byKey(const ValueKey('update-auto-download')), findsNothing);
      expect(
        find.text(
          "Your system's software updates keep Kapy Notes up to date, "
          'along with your other apps.',
        ),
        findsOne,
      );
    });

    testWidgets('a .deb whose source was taken out keeps Download', (
      tester,
    ) async {
      AppPlatform.debugIsUpdatedByAptOverride = false;
      addTearDown(() => AppPlatform.debugIsUpdatedByAptOverride = null);
      final store = UpdateRowStore()..seedCheck(linux: true);
      await pumpUpdateRow(
        tester,
        store,
        updateRowChecker(store),
        platform: TargetPlatform.linux,
      );

      expectRow(
        tester,
        title: 'Version 1.0.1 available',
        status: 'Current 1.0.0',
        button: 'Download',
      );
      expect(
        find.textContaining("Your system's software updates"),
        findsNothing,
      );
    });
  });

  group('in the Mac App Store', () {
    testWidgets('has no row and no download, because the Store updates it', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      AppPlatform.debugIsMacAppStoreOverride = true;
      addTearDown(() => AppPlatform.debugIsMacAppStoreOverride = null);
      // What a copy from our site beside it found, in the data both share.
      final store = UpdateRowStore()..seedCheck();
      final installer = FakeUpdateInstaller();
      final updates = updateRowChecker(store, installer: installer);
      await updates.checkIfDue();
      await pumpUpdateRow(tester, store, updates);

      expect(action(), findsNothing);
      expect(find.byKey(const ValueKey('update-auto-download')), findsNothing);
      expect(find.textContaining('1.0.1'), findsNothing);
      expect(find.text('The App Store keeps Kapy Notes up to date.'), findsOne);
      expect(installer.downloads, isEmpty);
    });

    testWidgets('the copy from our site still checks and downloads its own', (
      tester,
    ) async {
      AppPlatform.debugIsMacAppStoreOverride = false;
      addTearDown(() => AppPlatform.debugIsMacAppStoreOverride = null);
      final store = UpdateRowStore()..seedCheck();
      await pumpUpdateRow(
        tester,
        store,
        updateRowChecker(store, installer: FakeUpdateInstaller()),
      );

      expect(find.byKey(const ValueKey('update-auto-download')), findsOne);
      expect(find.textContaining('App Store'), findsNothing);
    });
  });

  group('in the Microsoft Store', () {
    testWidgets('has no row and no download, because the Store updates it', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      AppPlatform.debugIsMicrosoftStoreOverride = true;
      addTearDown(() => AppPlatform.debugIsMicrosoftStoreOverride = null);
      // What a setup.exe install beside it found, in the data both share.
      final store = UpdateRowStore()..seedCheck();
      final installer = FakeUpdateInstaller();
      final updates = updateRowChecker(store, installer: installer);
      await updates.checkIfDue();
      await pumpUpdateRow(
        tester,
        store,
        updates,
        platform: TargetPlatform.windows,
      );

      expect(action(), findsNothing);
      expect(find.byKey(const ValueKey('update-auto-download')), findsNothing);
      expect(find.textContaining('1.0.1'), findsNothing);
      expect(find.textContaining('Up to date'), findsNothing);
      expect(
        find.text('The Microsoft Store keeps Kapy Notes up to date.'),
        findsOne,
      );
      expect(installer.downloads, isEmpty);
    });

    testWidgets('a setup.exe install still checks and downloads its own', (
      tester,
    ) async {
      AppPlatform.debugIsMicrosoftStoreOverride = false;
      addTearDown(() => AppPlatform.debugIsMicrosoftStoreOverride = null);
      final store = UpdateRowStore()..seedCheck();
      await pumpUpdateRow(
        tester,
        store,
        updateRowChecker(store, installer: FakeUpdateInstaller()),
        platform: TargetPlatform.windows,
      );

      expect(find.byKey(const ValueKey('update-auto-download')), findsOne);
      expect(find.textContaining('Microsoft Store'), findsNothing);
    });
  });
}
