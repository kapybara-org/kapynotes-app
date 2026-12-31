import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/sync/contact.dart';
import 'package:kapy_notes/ui/contact_form.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/settings_search.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'contact-form-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

class _Held {
  ContactWrite? write;
  ContactOutcome outcome = ContactOutcome.sent;
  int calls = 0;
}

/// A draft store whose first read waits, so a close before it finishes
/// cannot write an empty letter over the one already saved.
class _SlowDrafts extends ContactDrafts {
  _SlowDrafts(this.current);
  ContactDraft? current;
  final gate = Completer<void>();
  var saves = 0;

  @override
  Future<ContactDraft?> load(String? account) {
    final saved = current;
    return gate.future.then((_) => saved);
  }

  @override
  Future<void> save(String? account, ContactDraft draft) async {
    saves += 1;
    current = draft;
  }

  @override
  Future<void> clear(String? account) async {
    current = null;
  }
}

var _formOpens = 0;

Finder get _downScroll => find
    .byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    )
    .last;

Future<void> _pump(
  WidgetTester tester, {
  required _Held held,
  ContactPerson? person,
  ContactDrafts? drafts,
  String? version,
  TargetPlatform platform = TargetPlatform.linux,
  Size size = const Size(800, 720),
  Future<String> Function()? readVersion,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final phone =
      platform == TargetPlatform.iOS || platform == TargetPlatform.android;
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('contact-shot'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: KapyTheme.dark(),
        home: Scaffold(
          backgroundColor: const Color(0xFF000000),
          body: Align(
            alignment: phone ? Alignment.bottomCenter : Alignment.center,
            child: ContactForm(
              key: ValueKey('contact-open-${++_formOpens}'),
              asSheet: phone,
              person: person,
              version: version,
              drafts: drafts ?? MemoryContactDrafts(),
              readVersion: readVersion ?? () async => '9.9.9',
              send: (write) async {
                held.calls += 1;
                held.write = write;
                return held.outcome;
              },
            ),
          ),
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

String _status(WidgetTester tester) {
  final text = tester.widget<Text>(
    find.descendant(
      of: find.byKey(const ValueKey('contact-status')),
      matching: find.byType(Text),
    ),
  );
  return text.data ?? '';
}

const _ada = ContactPerson(
  email: 'ada@example.com',
  name: 'Ada',
  token: 'session-token',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (Platform.environment['CONTACT_SHOTS'] == '1') await loadTestFonts();
  });

  test(
    'a dropped connection is offline, and a missing route names the address',
    () async {
      const write = ContactWrite(
        topic: 'bug',
        message: 'The list jumps.',
        system: 'linux',
        version: '1.0.0',
        name: 'Ada',
        email: 'ada@example.com',
      );
      expect(
        await sendContact(
          write,
          client: MockClient((_) async => throw const SocketException('down')),
        ),
        ContactOutcome.offline,
      );
      expect(
        await sendContact(
          write,
          client: MockClient((_) async => http.Response('missing', 404)),
        ),
        ContactOutcome.missing,
      );
      expect(
        await sendContact(
          write,
          client: MockClient((_) async => http.Response('slow', 429)),
        ),
        ContactOutcome.slow,
      );
      final sent = ContactWrite(
        topic: 'bug',
        message: 'line\r\nbreak\rtoo',
        system: 'linux',
        version: '1.0.0',
      );
      expect(sent.toJson().containsKey('name'), isFalse);
      expect(sent.toJson().containsKey('email'), isFalse);
      expect(sent.toJson()['message'], 'line\nbreak\ntoo');
      expect(
        await sendContact(
          write,
          client: MockClient((_) async => http.Response('no', 401)),
        ),
        ContactOutcome.signedOut,
      );
      expect(
        await sendContact(
          write,
          client: MockClient((_) async => http.Response('no', 400)),
        ),
        ContactOutcome.rejected,
      );
      expect(
        contactFromLine(_ada),
        "From Ada. We’ll reply to ada@example.com.",
      );
      expect(
        contactFromLine(
          const ContactPerson(email: 'ada@example.com', token: 't'),
        ),
        "We’ll reply to ada@example.com.",
      );
      expect(
        contactFromLine(
          const ContactPerson(
            email: 'a1b2c3d4e5@privaterelay.appleid.com',
            name: 'Ada',
            token: 't',
          ),
        ),
        "From Ada. We’ll reply to a1b2c3d4e5@privaterelay.appleid.com.",
      );
    },
  );

  testWidgets(
    'a signed-out letter asks for email, then name, then the message',
    (tester) async {
      final held = _Held();
      await _pump(tester, held: held);
      expect(find.byKey(const ValueKey('contact-form')), findsOneWidget);
      expect(find.byKey(const ValueKey('contact-email')), findsOneWidget);
      expect(find.byKey(const ValueKey('contact-name')), findsOneWidget);
      expect(find.text('Bug report'), findsOneWidget);
      expect(
        find.text(
          "We’ll also get your app version and what kind of device you use.",
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('contact-send')));
      await tester.pump();
      expect(_status(tester), "That email doesn’t look right.");
      expect(held.calls, 0);

      await _type(tester, 'contact-email', 'not-an-email');
      await tester.tap(find.byKey(const ValueKey('contact-send')));
      await tester.pump();
      expect(_status(tester), "That email doesn’t look right.");

      await _type(tester, 'contact-email', 'ada@example.com');
      await tester.tap(find.byKey(const ValueKey('contact-send')));
      await tester.pump();
      expect(_status(tester), 'Add your name.');

      await _type(tester, 'contact-name', 'Ada');
      await tester.tap(find.byKey(const ValueKey('contact-send')));
      await tester.pump();
      expect(_status(tester), 'Write your message.');

      await _type(tester, 'contact-message', 'The list\u0001jumps.');
      await tester.tap(find.byKey(const ValueKey('contact-send')));
      await tester.pump();
      expect(
        _status(tester),
        "That doesn’t look right. Your message is still here.",
      );
      expect(held.calls, 0);
      expect(find.text('The list\u0001jumps.'), findsOneWidget);
    },
  );

  testWidgets('a signed-out name that is the email asks for a name', (
    tester,
  ) async {
    final held = _Held();
    await _pump(tester, held: held);
    await _type(tester, 'contact-email', 'ada@example.com');
    await _type(tester, 'contact-name', '  Ada@Example.com  ');
    await _type(tester, 'contact-message', 'The list jumps.');
    await tester.tap(find.byKey(const ValueKey('contact-send')));
    await tester.pump();
    expect(_status(tester), 'Add your name.');
    expect(held.calls, 0);

    await _type(tester, 'contact-name', 'Ada');
    await tester.tap(find.byKey(const ValueKey('contact-send')));
    await tester.pump();
    expect(held.calls, 1);
    expect(held.write!.name, 'Ada');
  });

  testWidgets('a failure keeps the letter, and a send clears it', (
    tester,
  ) async {
    final held = _Held()..outcome = ContactOutcome.offline;
    final drafts = MemoryContactDrafts();
    await _pump(tester, held: held, drafts: drafts, version: '1.2.3');
    await _type(tester, 'contact-email', 'ada@example.com');
    await _type(tester, 'contact-name', 'Ada');
    await _type(tester, 'contact-message', 'The list jumps.');
    await tester.tap(find.byKey(const ValueKey('contact-send')));
    await tester.pump();
    expect(_status(tester), "You’re offline. Your message is still here.");
    expect(find.text('The list jumps.'), findsOneWidget);
    expect(held.write!.version, '1.2.3');
    expect(held.write!.email, 'ada@example.com');
    expect(held.write!.token, isNull);

    held.outcome = ContactOutcome.missing;
    await tester.tap(find.byKey(const ValueKey('contact-send')));
    await tester.pump();
    expect(_status(tester), contains(contactAddress));
    expect(find.text('The list jumps.'), findsOneWidget);

    held.outcome = ContactOutcome.slow;
    await tester.tap(find.byKey(const ValueKey('contact-send')));
    await tester.pump();
    expect(
      _status(tester),
      "That’s a lot of messages. Try again in a while. Your message is still here.",
    );

    held.outcome = ContactOutcome.sent;
    await tester.tap(find.byKey(const ValueKey('contact-send')));
    await tester.pump();
    expect(_status(tester), "Sent. We’ll write back.");
    expect(find.text('The list jumps.'), findsNothing);
    expect(drafts.current, isNull);
  });

  testWidgets(
    'signed in, the letter is from the account and sends neither name nor email',
    (tester) async {
      final held = _Held();
      await _pump(
        tester,
        held: held,
        person: _ada,
        version: '!!!',
        readVersion: () async => throw StateError('no package'),
      );
      expect(find.byKey(const ValueKey('contact-email')), findsNothing);
      expect(find.byKey(const ValueKey('contact-name')), findsNothing);
      expect(find.byKey(const ValueKey('contact-from')), findsOneWidget);
      expect(
        find.text("From Ada. We’ll reply to ada@example.com."),
        findsOneWidget,
      );

      await _type(tester, 'contact-message', 'The total is wrong.');
      await tester.tap(find.byKey(const ValueKey('contact-send')));
      await tester.pump();
      expect(held.write!.token, 'session-token');
      expect(held.write!.name, isNull);
      expect(held.write!.email, isNull);
      expect(held.write!.version, 'unknown');
      expect(held.write!.toJson().containsKey('name'), isFalse);
    },
  );

  testWidgets(
    'an ended sign-in asks for a name and email and keeps the message',
    (tester) async {
      final held = _Held()..outcome = ContactOutcome.signedOut;
      await _pump(tester, held: held, person: _ada);
      await _type(tester, 'contact-message', 'The list jumps.');
      await tester.tap(find.byKey(const ValueKey('contact-send')));
      await tester.pump();

      expect(find.byKey(const ValueKey('contact-email')), findsOneWidget);
      expect(find.byKey(const ValueKey('contact-name')), findsOneWidget);
      expect(find.text('The list jumps.'), findsOneWidget);
      expect(
        _status(tester),
        'Your sign-in has ended. Add your name and email. Your message is still here.',
      );
      expect(_status(tester), isNot(contains('doesn’t look right')));
      expect(held.write!.token, 'session-token');
      expect(held.write!.name, isNull);

      await _type(tester, 'contact-email', 'ada@example.com');
      await _type(tester, 'contact-name', 'Ada');
      held.outcome = ContactOutcome.sent;
      await tester.tap(find.byKey(const ValueKey('contact-send')));
      await tester.pump();
      expect(held.write!.token, isNull);
      expect(held.write!.email, 'ada@example.com');
      expect(held.write!.name, 'Ada');
      expect(held.write!.message, 'The list jumps.');
    },
  );

  testWidgets('a hidden Apple address is the address we reply to', (
    tester,
  ) async {
    const apple = ContactPerson(
      email: 'a1b2c3d4e5@privaterelay.appleid.com',
      name: 'Ada',
      token: 'apple-token',
    );
    await _pump(tester, held: _Held(), person: apple);
    expect(
      find.text(
        'From Ada. We’ll reply to a1b2c3d4e5@privaterelay.appleid.com.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('the topic, email, name and message share one inset', (
    tester,
  ) async {
    Future<void> expectInset({
      required TargetPlatform platform,
      required Size size,
    }) async {
      await _pump(tester, held: _Held(), platform: platform, size: size);
      await _type(tester, 'contact-email', 'ada@example.com');
      await _type(tester, 'contact-name', 'Ada');
      await _type(tester, 'contact-message', 'The list jumps.');
      await tester.pump();

      Offset insetOf(String text, Key box) {
        return tester.getTopLeft(find.text(text)) -
            tester.getTopLeft(find.byKey(box));
      }

      final topic = insetOf('Bug report', const ValueKey('contact-topic'));
      for (final field in [
        insetOf('ada@example.com', const ValueKey('contact-email')),
        insetOf('Ada', const ValueKey('contact-name')),
        insetOf('The list jumps.', const ValueKey('contact-message')),
      ]) {
        expect(field.dx, closeTo(topic.dx, 1));
        expect(field.dy, closeTo(topic.dy, 1));
      }
    }

    await expectInset(
      platform: TargetPlatform.linux,
      size: const Size(800, 720),
    );
    await expectInset(platform: TargetPlatform.iOS, size: const Size(390, 844));
  });

  testWidgets(
    'closing keeps what was typed, and an early close keeps the saved letter',
    (tester) async {
      final held = _Held();
      final drafts = MemoryContactDrafts();
      await _pump(tester, held: held, drafts: drafts);
      await _type(tester, 'contact-message', 'Still here.');
      await tester.pumpWidget(const SizedBox.shrink());
      expect(drafts.current?.message, 'Still here.');

      await _pump(tester, held: held, drafts: drafts);
      expect(find.text('Still here.'), findsOneWidget);

      final slow = _SlowDrafts(
        const ContactDraft(
          topic: 'idea',
          name: 'Ada',
          email: 'ada@example.com',
          message: 'Keep this.',
        ),
      );
      await _pump(tester, held: held, drafts: slow);
      await tester.pumpWidget(const SizedBox.shrink());
      slow.gate.complete();
      await tester.pump();
      expect(slow.current?.message, 'Keep this.');
      expect(slow.saves, 0);
    },
  );

  testWidgets(
    'Settings has Contact us, signed out, and search opens the letter',
    (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = _Store();
      final notes = NotesStore(store);
      await notes.load();
      final prefs = LayoutPrefs(store)..load();
      final shortcuts = ShortcutPrefs(store)..load();

      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSettings(
                  context,
                  layoutPrefs: prefs,
                  shortcuts: shortcuts,
                  rates: RatesRepository(store),
                  notes: notes,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('settings-contact-us'));
      await tester.scrollUntilVisible(row, 80, scrollable: _downScroll);
      expect(row, findsOneWidget);
      expect(find.text('Contact us'), findsWidgets);
      final version = find.byKey(const ValueKey('settings-sheet-version'));
      if (version.evaluate().isNotEmpty) {
        expect(
          tester.getTopLeft(row).dy,
          lessThan(tester.getTopLeft(version).dy),
        );
      }
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('contact-form')), findsOneWidget);
      expect(find.byKey(const ValueKey('contact-email')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('contact-close')));
      await tester.pumpAndSettle();
      // A new MaterialApp reuses the navigator, so the phone sheet would
      // still be up and the next tap would hit its barrier.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      tester.view.physicalSize = const Size(1100, 800);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSettings(
                  context,
                  layoutPrefs: prefs,
                  shortcuts: shortcuts,
                  rates: RatesRepository(store),
                  notes: notes,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings-contact-us')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('settings-search')),
        'contact',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-search-result-contact-us')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('settings-search-result-contact-us')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('contact-form')), findsOneWidget);
      expect(find.byKey(const ValueKey('contact-us')), findsNothing);
    },
  );

  testWidgets('writes the dark pictures', (tester) async {
    final dir = Directory(
      '${Platform.environment['HOME']}/.capy/drive/captain-kapynotes/renders/KAPY-432',
    );
    dir.createSync(recursive: true);
    Future<void> shot(String name) async {
      // A blinking caret never settles, and the first boundary is behind
      // the sheet, so this waits a frame and photographs the wrapped app.
      await tester.pump(const Duration(milliseconds: 300));
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('contact-shot')),
      );
      final image = await tester.runAsync(
        () => boundary.toImage(pixelRatio: 2),
      );
      final bytes = await tester.runAsync(
        () => image!.toByteData(format: ui.ImageByteFormat.png),
      );
      File(
        '${dir.path}/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
    }

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = _Store();
    final notes = NotesStore(store);
    await notes.load();
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('contact-shot'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSettings(
                  context,
                  layoutPrefs: LayoutPrefs(store)..load(),
                  shortcuts: ShortcutPrefs(store)..load(),
                  rates: RatesRepository(store),
                  notes: notes,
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
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('settings-contact-us')),
      120,
      scrollable: _downScroll,
    );
    await shot('contact-row-phone');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    final held = _Held();
    await _pump(
      tester,
      held: held,
      platform: TargetPlatform.iOS,
      size: const Size(390, 844),
      person: _ada,
    );
    await _type(
      tester,
      'contact-message',
      'The list jumps when I open a note.',
    );
    await shot('contact-form-phone-signed-in');

    await _pump(
      tester,
      held: held,
      platform: TargetPlatform.iOS,
      size: const Size(390, 844),
    );
    await _type(tester, 'contact-email', 'ada@example.com');
    await _type(tester, 'contact-name', 'Ada');
    await _type(
      tester,
      'contact-message',
      'The list jumps when I open a note.',
    );
    await shot('contact-form-phone-signed-out');

    await _pump(tester, held: held, person: _ada, size: const Size(900, 700));
    await _type(
      tester,
      'contact-message',
      'The list jumps when I open a note.',
    );
    await shot('contact-form-desktop');
  }, skip: Platform.environment['CONTACT_SHOTS'] != '1');
}
