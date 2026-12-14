import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/mcp/mcp_clients.dart';
import 'package:kapy_notes/mcp/mcp_service.dart';
import 'package:kapy_notes/mcp/mcp_tools.dart';
import 'package:kapy_notes/sync/mcp_web_api.dart';
import 'package:kapy_notes/ui/mcp_pane.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';
import 'mcp_test_helpers.dart';

/// Settings › Connected apps on a Mac, with an app on this computer
/// that may change notes, one that may only read, two assistants on the
/// web, and what they changed.
void main() {
  setUpAll(loadTestFonts);

  for (final brightness in Brightness.values) {
    testWidgets('Connected apps, ${brightness.name}', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(860, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = McpFixture();
      final temp = Directory.systemTemp.createTempSync('mcp-golden');
      addTearDown(() => temp.deleteSync(recursive: true));
      final web = FakeWebApi()
        ..grants_ = [
          McpWebGrant(
            id: 'g1',
            client: 'ChatGPT',
            host: 'chatgpt.com',
            level: 'change',
            createdAt: DateTime.utc(2026, 12, 5),
            lastUsedAt: DateTime.now().subtract(const Duration(minutes: 5)),
          ),
          McpWebGrant(
            id: 'g2',
            client: 'Claude',
            host: 'claude.ai',
            level: 'read',
            createdAt: DateTime.utc(2026, 12, 4),
          ),
        ];
      final service = McpService(
        store: f.store,
        secrets: MemorySecrets(),
        library: f.library,
        web: () => web,
        scratch: () async => Directory('${temp.path}/kapy-mcpb'),
      );
      addTearDown(service.dispose);
      await tester.runAsync(() async {
        await service.load();
        await service.setEnabled(true);
        await service.connect(McpClientKind.claudeCode);
        await service.connect(McpClientKind.cursor);
        service.setLevel(McpClientKind.cursor, McpLevel.read);
        await service.setWebEnabled(true);
        web.socket.receive({'t': 'ready'});
        await pumpEventQueue();
      });
      final at = DateTime.now();
      final undo = (possible: () => true, run: () {});
      service
        ..record(
          client: McpService.webClient('g1'),
          app: 'ChatGPT',
          text: 'Moved “Old receipts” to Recently deleted',
          at: at,
          refused: false,
          undo: undo,
        )
        ..record(
          client: 'claudeCode',
          app: 'Claude Code',
          text: 'Tagged “Trip budget” with “Travel”',
          at: at,
          refused: false,
          undo: undo,
        )
        ..record(
          client: 'cursor',
          app: 'Cursor',
          text: 'Couldn’t add to a note: it can only read',
          at: at,
          refused: true,
        );
      await tester.pumpWidget(
        McpScope(
          service: service,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: brightness == Brightness.dark
                ? KapyTheme.dark()
                : KapyTheme.light(),
            home: const Scaffold(body: SizedBox.expand()),
          ),
        ),
      );
      unawaited(
        showSettings(
          tester.element(find.byType(Scaffold)),
          layoutPrefs: LayoutPrefs(f.store),
          shortcuts: ShortcutPrefs(f.store),
          rates: RatesRepository(f.store),
          notes: f.notes,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings-section-connectedApps')),
      );
      await tester.pumpAndSettle();
      for (final (target, shot) in const [
        ('mcp-enabled', ''),
        ('mcp-clear-activity', '_end'),
      ]) {
        await tester.ensureVisible(find.byKey(ValueKey(target)));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            '../goldens/desktop_${brightness.name}_settings_ai_apps$shot.png',
          ),
        );
      }
    });

    // Reading at any time: a connection reading two folders, and the sheet
    // that chooses them, on a Mac and on a phone.
    for (final phone in [false, true]) {
      testWidgets(
        'Reading at any time${phone ? ' on a phone' : ''}, ${brightness.name}',
        (tester) async {
          AppPlatform.debugTargetPlatformOverride = phone
              ? TargetPlatform.iOS
              : TargetPlatform.macOS;
          addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
          tester.view.physicalSize = phone
              ? const Size(393, 852)
              : const Size(860, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final f = McpFixture();
          final work = f.folders.create('Work')!.id;
          f.folders.create('Clients', parentId: work);
          final journal = f.folders.create('Journal')!.id;
          f.folders.create('Recipes');
          final temp = Directory.systemTemp.createTempSync('mcp-golden');
          addTearDown(() => temp.deleteSync(recursive: true));
          final web = FakeWebApi()
            ..readsOffered = true
            ..grants_ = [
              McpWebGrant(
                id: 'g1',
                client: 'ChatGPT',
                host: 'chatgpt.com',
                level: 'read',
                createdAt: DateTime.utc(2026, 12, 5),
                lastUsedAt: DateTime.now().subtract(const Duration(hours: 2)),
              ),
            ];
          final service = McpService(
            store: f.store,
            secrets: MemorySecrets(),
            library: f.library,
            web: () => web,
            scratch: () async => Directory('${temp.path}/kapy-mcpb'),
          );
          addTearDown(service.dispose);
          await tester.runAsync(() async {
            await web.unlock();
            await service.load();
            await service.setWebEnabled(true);
            web.socket.receive({'t': 'ready'});
            await pumpEventQueue();
            await service.allowReadAnytime('g1', {work, journal});
            await service.keepCopies();
          });
          await tester.pumpWidget(
            McpScope(
              service: service,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: brightness == Brightness.dark
                    ? KapyTheme.dark()
                    : KapyTheme.light(),
                home: const Scaffold(body: SizedBox.expand()),
              ),
            ),
          );
          unawaited(
            showSettings(
              tester.element(find.byType(Scaffold)),
              layoutPrefs: LayoutPrefs(f.store),
              shortcuts: ShortcutPrefs(f.store),
              rates: RatesRepository(f.store),
              notes: f.notes,
            ),
          );
          await tester.pumpAndSettle();
          final section = find.byKey(
            const ValueKey('settings-section-connectedApps'),
          );
          await tester.ensureVisible(section);
          await tester.pumpAndSettle();
          await tester.tap(section);
          await tester.pumpAndSettle();
          final row = find.byKey(const ValueKey('mcp-web-g1'));
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          final name = '${phone ? 'phone' : 'desktop'}_${brightness.name}';
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('../goldens/${name}_settings_read_anytime.png'),
          );
          await tester.tap(find.byKey(const ValueKey('mcp-level-web-g1')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Read when no device is open…'));
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              '../goldens/${name}_settings_read_anytime_sheet.png',
            ),
          );
        },
        variant: phone
            ? TargetPlatformVariant.only(TargetPlatform.iOS)
            : const DefaultTestVariant(),
      );
    }

    // A phone lists only the assistants on the web and what they changed,
    // one of them made when the phone opened after waiting for it.
    testWidgets('Connected apps on a phone, ${brightness.name}', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = McpFixture();
      final temp = Directory.systemTemp.createTempSync('mcp-golden');
      addTearDown(() => temp.deleteSync(recursive: true));
      final web = FakeWebApi()
        ..grants_ = [
          McpWebGrant(
            id: 'g1',
            client: 'ChatGPT',
            host: 'chatgpt.com',
            level: 'change',
            createdAt: DateTime.utc(2026, 12, 5),
            lastUsedAt: DateTime.now().subtract(const Duration(hours: 2)),
          ),
        ];
      final service = McpService(
        store: f.store,
        secrets: MemorySecrets(),
        library: f.library,
        web: () => web,
        scratch: () async => Directory('${temp.path}/kapy-mcpb'),
      );
      addTearDown(service.dispose);
      await tester.runAsync(() async {
        await service.load();
        await service.setWebEnabled(true);
        web.socket.receive({'t': 'ready'});
        await pumpEventQueue();
      });
      final at = DateTime.now();
      service
        ..record(
          client: McpService.webClient('g1'),
          app: 'ChatGPT',
          text: 'Created “Groceries”',
          at: at,
          refused: false,
          undo: (possible: () => true, run: () {}),
        )
        ..record(
          client: McpService.webClient('g1'),
          app: 'ChatGPT',
          text: 'Couldn’t make a change from 10 Nov: it waited too long',
          at: at,
          refused: true,
        );
      await tester.pumpWidget(
        McpScope(
          service: service,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: brightness == Brightness.dark
                ? KapyTheme.dark()
                : KapyTheme.light(),
            home: const Scaffold(body: SizedBox.expand()),
          ),
        ),
      );
      unawaited(
        showSettings(
          tester.element(find.byType(Scaffold)),
          layoutPrefs: LayoutPrefs(f.store),
          shortcuts: ShortcutPrefs(f.store),
          rates: RatesRepository(f.store),
          notes: f.notes,
        ),
      );
      await tester.pumpAndSettle();
      final section = find.byKey(
        const ValueKey('settings-section-connectedApps'),
      );
      await tester.ensureVisible(section);
      await tester.pumpAndSettle();
      await tester.tap(section);
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          '../goldens/phone_${brightness.name}_settings_ai_apps.png',
        ),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }
}
