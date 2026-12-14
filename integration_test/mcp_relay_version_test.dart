import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/mcp/mcp_service.dart';

import '../test/mcp/mcp_test_helpers.dart';
import 'offline_binding.dart';

/// KAP-860: the server lets an app's relay in only once its hello names the
/// app's version, so the built app has to find its own.
void main() {
  offlineBinding();

  testWidgets('the relay says hello with the installed version', (_) async {
    final f = McpFixture();
    final web = FakeWebApi();
    final scratch = await Directory.systemTemp.createTemp('mcp-version');
    addTearDown(() async {
      if (await scratch.exists()) await scratch.delete(recursive: true);
    });
    final service = McpService(
      store: f.store,
      secrets: MemorySecrets(),
      library: f.library,
      web: () => web,
      scratch: () async => scratch,
    );
    addTearDown(service.dispose);
    await service.load();
    await service.setWebEnabled(true);
    await pumpEventQueue();
    final hello = web.socket.sent.firstWhere((frame) => frame['t'] == 'hello');
    expect(hello['app'], matches(RegExp(r'^\d+\.\d+\.\d+$')));
  });
}
