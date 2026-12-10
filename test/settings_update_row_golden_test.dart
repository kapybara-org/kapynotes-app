import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/update_checker.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_update_installer.dart';
import 'support/update_row.dart';
import 'test_fonts.dart';

/// The updates row in each of its states, for a person to read: what it says
/// and what it offers have to agree. The same states are checked in words in
/// settings_update_row_test.dart.
void main() {
  setUpAll(loadTestFonts);

  Future<void> shoot(WidgetTester tester, String name) => expectLater(
    find.byType(SettingsDialog),
    matchesGoldenFile('goldens/update_row_$name.png'),
  );

  const size = Size(760, 420);

  Future<void> state(
    WidgetTester tester, {
    required String name,
    required Brightness brightness,
    TargetPlatform platform = TargetPlatform.macOS,
    bool download = false,
    FakeUpdateInstaller? installer,
    bool onDisk = false,
    bool found = true,
    bool checked = true,
    bool auto = true,
    Future<void> Function(UpdateChecker updates)? then,
  }) async {
    final store = UpdateRowStore();
    if (!auto) store.put('updates.autoDownload.v1', false);
    if (checked) store.seedCheck(version: found ? '1.0.1' : null);
    final fake = installer ?? FakeUpdateInstaller(progress: null);
    if (onDisk) fake.onDisk = const StagedUpdate(version: '1.0.1', build: 2);
    AppPlatform.debugTargetPlatformOverride = platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final updates = updateRowChecker(store, installer: fake);
    if (download) await updates.checkIfDue();
    await pumpUpdateRow(
      tester,
      store,
      updates,
      platform: platform,
      brightness: brightness,
      size: size,
    );
    if (then != null) await then(updates);
    await tester.pump();
    await shoot(tester, name);
    // A restart that never happens leaves its watchdog timer running.
    await tester.pumpWidget(const SizedBox.shrink());
    updates.dispose();
  }

  for (final (mode, brightness) in [
    ('dark', Brightness.dark),
    ('light', Brightness.light),
  ]) {
    testWidgets('never checked, $mode', (tester) async {
      await state(
        tester,
        name: 'never_checked_$mode',
        brightness: brightness,
        checked: false,
      );
    });

    testWidgets('up to date, $mode', (tester) async {
      await state(
        tester,
        name: 'up_to_date_$mode',
        brightness: brightness,
        found: false,
      );
    });

    testWidgets('available with automatic downloads off, $mode', (
      tester,
    ) async {
      await state(
        tester,
        name: 'available_$mode',
        brightness: brightness,
        auto: false,
      );
    });

    testWidgets('downloading on a Mac, $mode', (tester) async {
      await state(
        tester,
        name: 'downloading_mac_$mode',
        brightness: brightness,
        download: true,
      );
    });

    testWidgets('downloading on Windows, $mode', (tester) async {
      await state(
        tester,
        name: 'downloading_windows_$mode',
        brightness: brightness,
        platform: TargetPlatform.windows,
        download: true,
        installer: FakeUpdateInstaller(),
      );
    });

    testWidgets('ready, $mode', (tester) async {
      await state(
        tester,
        name: 'ready_$mode',
        brightness: brightness,
        download: true,
        onDisk: true,
      );
    });

    testWidgets('restarting, $mode', (tester) async {
      await state(
        tester,
        name: 'restarting_$mode',
        brightness: brightness,
        download: true,
        onDisk: true,
        installer: FakeUpdateInstaller(quitsTheApp: true, progress: null),
        then: (updates) async {
          await updates.installAndRestart();
        },
      );
    });

    testWidgets('a download that failed, $mode', (tester) async {
      final installer = FakeUpdateInstaller(progress: null);
      await state(
        tester,
        name: 'failed_$mode',
        brightness: brightness,
        auto: false,
        installer: installer,
        then: (updates) async {
          final attempt = updates.download();
          installer.fail('The download was interrupted');
          await attempt;
        },
      );
    });

    testWidgets('a release on Linux, $mode', (tester) async {
      await state(
        tester,
        name: 'linux_$mode',
        brightness: brightness,
        platform: TargetPlatform.linux,
      );
    });
  }
}
