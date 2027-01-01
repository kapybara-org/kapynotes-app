import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/sync/contact.dart';
import 'package:kapy_notes/ui/contact_form.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// The store [showContactForm] uses when the caller does not pass one.
const _drafts = FileContactDrafts();

class _FakePaths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _FakePaths(this.root);

  final Directory root;

  @override
  Future<String?> getApplicationSupportPath() async => root.path;
}

class _Held {
  int calls = 0;
}

const _ada = ContactPerson(
  email: 'ada@example.com',
  name: 'Ada',
  token: 'ada-token',
);

const _ben = ContactPerson(
  email: 'ben@example.com',
  name: 'Ben',
  token: 'ben-token',
);

var _opens = 0;

Future<void> _open(
  WidgetTester tester, {
  required _Held held,
  ContactPerson? person,
}) async {
  AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
  tester.view.physicalSize = const Size(800, 720);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: ContactForm(
          key: ValueKey('contact-open-${++_opens}'),
          asSheet: false,
          person: person,
          version: '1.0.0',
          drafts: _drafts,
          readVersion: () async => '1.0.0',
          send: (_) async {
            held.calls += 1;
            return ContactOutcome.sent;
          },
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _type(WidgetTester tester, String key, String text) {
  return tester.enterText(
    find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(TextField),
    ),
    text,
  );
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a letter saved for one account is not shown to the next', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('contact-draft-');
    addTearDown(() async {
      AppPlatform.debugTargetPlatformOverride = null;
      tester.view.reset();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    PathProviderPlatform.instance = _FakePaths(root);
    final held = _Held();
    const letter = 'Please close the account. The card ends 4242.';

    await _open(tester, held: held, person: _ada);
    await _type(tester, 'contact-message', letter);
    await _close(tester);

    final saved = File('${root.path}/${FileContactDrafts.fileName}');
    expect(saved.existsSync(), isTrue, reason: 'the letter was kept');
    expect(saved.readAsStringSync(), contains(letter));

    await _open(tester, held: held, person: _ada);
    expect(
      find.text(letter),
      findsOneWidget,
      reason: 'Ada still has her letter',
    );
    await _close(tester);

    await _open(tester, held: held, person: _ben);
    expect(find.text(letter), findsNothing);
    expect(find.text(contactFromLine(_ben)), findsOneWidget);
  });

  testWidgets(
    'a letter typed while signed out is not shown to the next account',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('contact-draft-');
      addTearDown(() async {
        AppPlatform.debugTargetPlatformOverride = null;
        tester.view.reset();
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      PathProviderPlatform.instance = _FakePaths(root);
      final held = _Held();
      const letter = 'Write me at the old address.';

      await _open(tester, held: held);
      await _type(tester, 'contact-email', 'ada@example.com');
      await _type(tester, 'contact-name', 'Ada Lovelace');
      await _type(tester, 'contact-message', letter);
      await _close(tester);

      await _open(tester, held: held, person: _ben);
      expect(find.text(letter), findsNothing);
      expect(find.text('Ada Lovelace'), findsNothing);
      expect(find.text('ada@example.com'), findsNothing);
    },
  );
}
