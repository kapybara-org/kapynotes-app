import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/keyring.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/mcp/mcp_clients.dart';
import 'package:kapy_notes/mcp/mcp_service.dart';
import 'package:kapy_notes/mcp/mcp_tools.dart';
import 'package:kapy_notes/ui/mcp_pane.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'mcp_test_helpers.dart';

class _RealHttp extends HttpOverrides {}

void main() {
  late McpFixture f;
  late McpService service;
  late Directory scratch;
  String? clipboard;

  setUp(() async {
    f = McpFixture();
    scratch = Directory(
      '${Directory.systemTemp.createTempSync('mcp').path}/kapy-mcpb',
    );
    addTearDown(() => scratch.parent.deleteSync(recursive: true));
    service = McpService(
      store: f.store,
      secrets: MemorySecrets(),
      library: f.library,
      scratch: () async => scratch,
    );
    await service.load();
    clipboard = null;
  });

  Future<void> pumpPane(
    WidgetTester tester, {
    bool scoped = true,
    TargetPlatform platform = TargetPlatform.macOS,
  }) async {
    AppPlatform.debugTargetPlatformOverride = platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final pane = MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: const [McpPane()],
        ),
      ),
    );
    await tester.pumpWidget(
      scoped ? McpScope(service: service, child: pane) : pane,
    );
  }

  testWidgets('a phone lists only the assistants on the web and what they '
      'changed', (tester) async {
    final web = FakeWebApi()..grants_ = [webGrant('g1')];
    service.dispose();
    service = McpService(
      store: f.store,
      secrets: MemorySecrets(),
      library: f.library,
      web: () => web,
      appVersion: () async => '1.35.32',
      scratch: () async => scratch,
    );
    await tester.runAsync(service.load);
    service.record(
      client: McpService.webClient('g1'),
      app: 'ChatGPT',
      text: 'Added to “Trip budget”',
      at: DateTime.now(),
      refused: false,
    );
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      await pumpPane(tester, platform: platform);
      expect(find.byKey(const ValueKey('mcp-web-enabled')), findsOneWidget);
      expect(find.byKey(const ValueKey('mcp-changes')), findsOneWidget);
      expect(find.text('ChatGPT added to “Trip budget”'), findsOneWidget);
      expect(find.byKey(const ValueKey('mcp-enabled')), findsNothing);
      expect(find.byKey(const ValueKey('mcp-connect')), findsNothing);
      expect(
        mcpSearchEntries(service).map((entry) => entry.target),
        isNot(contains('mcp-enabled')),
      );
    }
  });

  testWidgets('assistants on the web: off until signed in, then the address '
      'to give them and each one let in', (tester) async {
    final web = FakeWebApi()..grants_ = [webGrant('g1')];
    var signedIn = false;
    service.dispose();
    service = McpService(
      store: f.store,
      secrets: MemorySecrets(),
      library: f.library,
      web: () => signedIn ? web : null,
      appVersion: () async => '1.35.31',
      scratch: () async => scratch,
    );
    await tester.runAsync(service.load);
    await pumpPane(tester);
    final toggle = find.byKey(const ValueKey('mcp-web-enabled'));
    await tester.ensureVisible(toggle);
    expect(find.text('Sign in to Kapy Notes first'), findsOneWidget);
    await tester.tap(toggle, warnIfMissed: false);
    await tester.pump();
    expect(service.webEnabled, isFalse);

    signedIn = true;
    service.accountChanged();
    await tester.pump();
    await tester.tap(toggle);
    await tester.runAsync(pumpEventQueue);
    await tester.pump();
    expect(service.webEnabled, isTrue);
    expect(find.text('Connecting…'), findsOneWidget);
    web.socket.drop();
    await tester.pump();
    expect(
      find.text('Couldn’t reach Kapy Notes. Trying again…'),
      findsOneWidget,
    );
    web.socket.receive({'t': 'ready'});
    await tester.pump();
    expect(find.text('Connecting…'), findsNothing);
    expect(find.text('Couldn’t reach Kapy Notes. Trying again…'), findsNothing);
    expect(
      find.textContaining('add a connector with this address'),
      findsOneWidget,
    );

    final copy = find.byKey(const ValueKey('mcp-web-copy'));
    await tester.ensureVisible(copy);
    await tester.pumpAndSettle();
    await tester.tap(copy);
    await tester.pump();
    expect(clipboard, 'https://api.kapynotes.com/mcp');
    expect(find.text('ChatGPT'), findsOneWidget);
    expect(find.text('chatgpt.com'), findsOneWidget);
    expect(find.text('Not used yet'), findsOneWidget);
    final level = find.byKey(const ValueKey('mcp-level-web-g1'));
    await tester.ensureVisible(level);
    await tester.pumpAndSettle();
    await tester.tap(level);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mcp-web-g1-read')));
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    expect(web.levels, {'g1': 'read'});
    await tester.tap(level);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mcp-web-g1-remove')));
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    expect(web.revoked, ['g1']);
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets('an assistant on the web reads chosen folders at any time, '
        'and stops, on ${platform.name}', (tester) async {
      final work = f.folders.create('Work')!.id;
      f.folders.create('Journal');
      final web = FakeWebApi()
        ..grants_ = [webGrant('g1')]
        ..readsOffered = true;
      service.dispose();
      service = McpService(
        store: f.store,
        secrets: MemorySecrets(),
        library: f.library,
        web: () => web,
        appVersion: () async => '1.35.40',
        scratch: () async => scratch,
      );
      await tester.runAsync(() async {
        await web.unlock();
        await service.load();
        await service.setWebEnabled(true);
        web.socket.receive({'t': 'ready'});
        await pumpEventQueue();
      });
      await pumpPane(tester, platform: platform);
      await tester.pumpAndSettle();
      Future<void> settle(bool Function() done) async {
        for (var i = 0; i < 50 && !done(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.pump(const Duration(milliseconds: 400));
      }

      final level = find.byKey(const ValueKey('mcp-level-web-g1'));
      await tester.ensureVisible(level);
      await tester.pumpAndSettle();
      await tester.tap(level);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mcp-web-g1-stop-reading')),
        findsNothing,
      );
      await tester.tap(find.text('Read when no device is open…'));
      await tester.pumpAndSettle();
      expect(
        find.text('Let ChatGPT read these notebooks at any time'),
        findsOneWidget,
      );
      expect(
        find.text(
          'We keep a locked copy of these notebooks on our server so ChatGPT '
          'can read them when Kapy Notes isn’t open. We can open it only '
          'while ChatGPT is asking. Hidden notes are never copied.',
        ),
        findsOneWidget,
      );
      final allow = find.byKey(const ValueKey('read-anytime-allow'));
      expect(
        tester.widget<ButtonStyleButton>(allow).onPressed,
        isNull,
        reason: 'nothing is chosen at first',
      );
      await tester.tap(find.byKey(ValueKey('read-anytime-folder-$work')));
      await tester.pump();
      await tester.tap(allow);
      await settle(() => web.reads.containsKey('g1'));
      expect(web.readLog.first, 'PUT g1');
      expect(service.readAnytimeFolders('g1'), {work});
      expect(find.textContaining('Reads 1 notebook anytime'), findsOneWidget);

      await tester.ensureVisible(level);
      await tester.pumpAndSettle();
      await tester.tap(level);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop reading when no device is open'));
      await settle(() => web.reads.isEmpty);
      expect(web.readLog.last, 'DELETE g1');
      expect(
        find.text('Copy deleted. ChatGPT reads only while Kapy Notes is open.'),
        findsOneWidget,
      );
      expect(find.textContaining('notebook anytime'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  }

  testWidgets('folders that grew too big to copy say so after the copy is '
      'deleted', (tester) async {
    final work = f.folders.create('Work')!.id;
    final web = FakeWebApi()
      ..grants_ = [webGrant('g1')]
      ..readsOffered = true;
    service.dispose();
    service = McpService(
      store: f.store,
      secrets: MemorySecrets(),
      library: f.library,
      web: () => web,
      appVersion: () async => '1.35.40',
      scratch: () async => scratch,
    );
    await tester.runAsync(() async {
      await web.unlock();
      await service.load();
      await service.setWebEnabled(true);
      web.socket.receive({'t': 'ready'});
      await pumpEventQueue();
      await service.allowReadAnytime('g1', {work});
      await service.keepCopies();
      await service.refreshWebGrants();
    });
    await pumpPane(tester, platform: TargetPlatform.macOS);
    await tester.pumpAndSettle();
    expect(find.textContaining('Reads 1 notebook anytime'), findsOneWidget);

    await tester.runAsync(() async {
      web.copyTooBig = true;
      expect(f.folders.file([f.plain], work), isNull);
      await pumpEventQueue();
      await service.keepCopies();
      await service.refreshWebGrants();
    });
    await tester.pumpAndSettle();
    expect(web.reads, isEmpty);
    expect(service.webGrants.single.readAnytime, isNull);
    expect(
      find.textContaining('Too much to copy. Choose fewer notebooks'),
      findsOneWidget,
    );
  });

  testWidgets('a server from before reading at any time offers none of it', (
    tester,
  ) async {
    final web = FakeWebApi()..grants_ = [webGrant('g1')];
    service.dispose();
    service = McpService(
      store: f.store,
      secrets: MemorySecrets(),
      library: f.library,
      web: () => web,
      appVersion: () async => '1.35.40',
      scratch: () async => scratch,
    );
    await tester.runAsync(() async {
      await service.load();
      await service.setWebEnabled(true);
      web.socket.receive({'t': 'ready'});
      await pumpEventQueue();
    });
    await pumpPane(tester);
    await tester.pumpAndSettle();
    final level = find.byKey(const ValueKey('mcp-level-web-g1'));
    await tester.ensureVisible(level);
    await tester.pumpAndSettle();
    await tester.tap(level);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mcp-web-g1-remove')), findsOneWidget);
    expect(find.text('Read when no device is open…'), findsNothing);
    expect(web.readLog, isEmpty);
  });

  testWidgets('a missing keyring is named before an app is connected', (
    tester,
  ) async {
    KeyringStatus.debugReset(available: false);
    addTearDown(KeyringStatus.debugReset);
    await pumpPane(tester);
    expect(find.text(KeyringNotice.connect), findsOneWidget);
  });

  testWidgets('is off until turned on, then shows its address', (tester) async {
    await pumpPane(tester);
    expect(
      find.textContaining('Off, so apps on this Mac can’t reach your notes.'),
      findsOneWidget,
    );
    final copy = find.byKey(const ValueKey('mcp-connect-claudeCode'));
    expect(
      tester
          .widget<TextButton>(
            find.descendant(of: copy, matching: find.byType(TextButton)),
          )
          .onPressed,
      isNull,
    );

    await tester.runAsync(() => service.setEnabled(true));
    await tester.pump();
    expect(find.textContaining('Off, so apps on this Mac'), findsNothing);
    expect(
      find.textContaining(
        'Kapy Notes needs to be open; it can stay in the menu bar.',
      ),
      findsOneWidget,
    );
    await tester.runAsync(() => service.setEnabled(false));
  });

  testWidgets('the Mac App Store copy offers neither Claude Code nor Codex', (
    tester,
  ) async {
    AppPlatform.debugIsMacAppStoreOverride = true;
    addTearDown(() => AppPlatform.debugIsMacAppStoreOverride = null);
    await pumpPane(tester);

    expect(find.byKey(const ValueKey('mcp-connect-claudeCode')), findsNothing);
    expect(find.byKey(const ValueKey('mcp-connect-codex')), findsNothing);
    expect(find.byKey(const ValueKey('mcp-connect-cursor')), findsOneWidget);
    expect(find.textContaining('Claude Code'), findsNothing);
    expect(find.textContaining('Codex'), findsNothing);
    final searched = [
      for (final entry in mcpSearchEntries(service)) ...[
        entry.title,
        ...entry.keywords,
      ],
    ].map((word) => word.toLowerCase());
    expect(searched, isNot(contains('claude code')));
    expect(searched, isNot(contains('codex')));
  });

  testWidgets('connecting Claude Code copies its command and masks the token', (
    tester,
  ) async {
    await tester.runAsync(() => service.setEnabled(true));
    await pumpPane(tester);
    await tester.tap(find.byKey(const ValueKey('mcp-connect-claudeCode')));
    await tester.pumpAndSettle();

    expect(
      clipboard,
      startsWith(
        'claude mcp add --transport http --scope user kapy-notes http://${service.address}/mcp',
      ),
    );
    final token = RegExp(r'kapy_[A-Za-z0-9_-]{43}').firstMatch(clipboard!)![0]!;
    expect(find.textContaining('kapy_'), findsOneWidget);
    expect(find.textContaining(token), findsNothing);
    expect(find.textContaining('••••'), findsOneWidget);
    expect(
      find.text(
        'Copied. Paste it in Terminal, then ask Claude about your notes',
      ),
      findsOneWidget,
    );
    await tester.runAsync(() => service.setEnabled(false));
  });

  testWidgets(
    'when Claude doesn’t open, its file is deleted and its token revoked',
    (tester) async {
      final opened = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/url_launcher'),
        (call) async {
          opened.add((call.arguments as Map)['url'] as String);
          return false;
        },
      );
      await tester.runAsync(() => service.setEnabled(true));
      await pumpPane(tester);
      final add = find.byKey(const ValueKey('mcp-connect-claudeDesktop'));
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(add);
        for (var i = 0; i < 100 && opened.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();

      expect(opened.single, endsWith('/Kapy%20Notes.mcpb'));
      final file = File(Uri.parse(opened.single).toFilePath());
      expect(file.path, startsWith(scratch.path));
      expect(file.existsSync(), isFalse);
      expect(file.parent.existsSync(), isFalse);
      expect(service.connections, isEmpty);
      expect(
        find.text('Claude didn’t open. Install Claude, then try again'),
        findsOneWidget,
      );
      await tester.runAsync(() => service.setEnabled(false));
    },
  );

  testWidgets('a connected app reads and changes until it is set to read '
      'only, and can be removed', (tester) async {
    await tester.runAsync(() => service.setEnabled(true));
    await tester.runAsync(() => service.connect(McpClientKind.cursor));
    await pumpPane(tester);
    expect(find.text('Waiting to connect'), findsOneWidget);
    final level = find.byKey(const ValueKey('mcp-level-cursor'));
    expect(
      find.descendant(of: level, matching: find.text('Read and change')),
      findsOneWidget,
    );
    await tester.tap(level);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mcp-cursor-read')));
    await tester.pumpAndSettle();
    expect(service.connections[McpClientKind.cursor]!.level, McpLevel.read);
    expect(
      find.descendant(of: level, matching: find.text('Read only')),
      findsOneWidget,
    );
    await tester.tap(level);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mcp-cursor-remove')));
    await tester.pumpAndSettle();
    expect(service.connections, isEmpty);
    expect(find.byKey(const ValueKey('mcp-connect-cursor')), findsOneWidget);
    await tester.runAsync(() => service.setEnabled(false));
  });

  testWidgets('shows what each app changed, by title, and clears', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await service.setEnabled(true);
      final token = await service.connect(McpClientKind.codex);
      await HttpOverrides.runWithHttpOverrides(() async {
        final client = HttpClient();
        final request = await client.postUrl(Uri.parse(service.url!));
        request.headers
          ..set('authorization', 'Bearer $token')
          ..contentType = ContentType.json;
        request.add(
          utf8.encode(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': 1,
              'method': 'tools/call',
              'params': {
                'name': 'update_note',
                'arguments': {'id': f.plain, 'pinned': true},
              },
            }),
          ),
        );
        await (await request.close()).drain<void>();
        client.close();
      }, _RealHttp());
    });
    await pumpPane(tester);
    expect(find.text('Recent changes'), findsOneWidget);
    expect(find.text('Codex pinned “Trip budget”'), findsOneWidget);
    expect(find.textContaining('Used '), findsOneWidget);
    final clear = find.byKey(const ValueKey('mcp-clear-activity'));
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pump();
    expect(find.text('Recent changes'), findsNothing);
    await tester.runAsync(() => service.setEnabled(false));
  });

  testWidgets('an assistant’s archive shows Undo, which brings the note back', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await service.setEnabled(true);
      final token = await service.connect(McpClientKind.codex);
      await HttpOverrides.runWithHttpOverrides(() async {
        final client = HttpClient();
        final request = await client.postUrl(Uri.parse(service.url!));
        request.headers
          ..set('authorization', 'Bearer $token')
          ..contentType = ContentType.json;
        request.add(
          utf8.encode(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': 1,
              'method': 'tools/call',
              'params': {
                'name': 'update_note',
                'arguments': {'id': f.plain, 'archived': true},
              },
            }),
          ),
        );
        await (await request.close()).drain<void>();
        client.close();
      }, _RealHttp());
    });
    await pumpPane(tester);
    expect(find.text('Codex archived “Trip budget”'), findsOneWidget);
    final undo = find.text('Undo');
    await tester.ensureVisible(undo);
    await tester.pumpAndSettle();
    await tester.tap(undo);
    await tester.pump();
    expect(f.notes.byId(f.plain)!.isArchived, isFalse);
    expect(find.text('Undo'), findsNothing);
    await tester.runAsync(() => service.setEnabled(false));
  });

  testWidgets('where the server can’t run, says where assistants connect', (
    tester,
  ) async {
    await pumpPane(tester, scoped: false);
    expect(
      find.text(
        'Assistants connect through Kapy Notes on your Mac, Windows PC or '
        'Linux computer.',
      ),
      findsOneWidget,
    );
    expect(
      mcpSearchEntries(null).single.description,
      'Assistants connect through Kapy Notes on your Mac, Windows PC or '
      'Linux computer',
    );
  });

  testWidgets('settings search finds it by the words people use', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      McpScope(
        service: service,
        child: MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSettings(
                  context,
                  layoutPrefs: LayoutPrefs(f.store),
                  shortcuts: ShortcutPrefs(f.store),
                  rates: RatesRepository(f.store),
                  notes: f.notes,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('settings-search'));
    for (final (query, target) in [
      ('assistants', 'mcp-enabled'),
      ('AI', 'mcp-enabled'),
      ('Claude', 'mcp-app-claudeCode'),
      ('Cursor', 'mcp-app-cursor'),
      ('Codex', 'mcp-app-codex'),
      ('Another app', 'mcp-app-other'),
      ('Connect an app', 'mcp-app-vsCode'),
      ('Let assistants use Kapy Notes', 'mcp-enabled'),
      ('Assistants on the web', 'mcp-web-enabled'),
      ('Revoke', 'mcp-app-codex'),
    ]) {
      await tester.enterText(field, query);
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('settings-search-result-$target')),
        findsOneWidget,
        reason: query,
      );
    }
  });
}
