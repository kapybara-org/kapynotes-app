import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_attach.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

KapyAttachment _file(
  String name, {
  KapyAttachmentKind kind = KapyAttachmentKind.file,
  String fill = 'a',
}) => KapyAttachment(
  kind: kind,
  hash: fill * 64,
  name: name,
  mime: 'application/octet-stream',
  bytes: 10,
);

final _lease = _file('Lease.pdf');
final _card = _file('Card.jpg', kind: KapyAttachmentKind.picture, fill: 'b');

const _attach = ValueKey('kapy-ai-attach');
const _send = ValueKey('kapy-ai-send');
const _field = ValueKey('kapy-ai-field');

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);

Future<(FakeKapyAi, KapyAiPanelController)> _pump(
  WidgetTester tester, {
  KapyChat? chat,
  double width = 380,
}) async {
  AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
  addTearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    debugKapyAttachPicker = null;
    debugKapyAttachClipboard = null;
  });
  addTearDown(tester.view.reset);
  tester.view.physicalSize = const Size(1000, 800);
  tester.view.devicePixelRatio = 1;
  final ai = FakeKapyAi(
    pro: true,
    usage: CloudUsage(remaining: 412, limit: 500, resetsAt: DateTime(2026, 12)),
  )..set(model: KapyModel.cloud);
  if (chat != null) ai.set(chats: [chat], current: chat);
  final controller = KapyAiPanelController()..open();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.light(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomRight,
          child: SizedBox(
            width: width,
            height: 700,
            child: KapyAiPanel(
              kapyAi: ai,
              controller: controller,
              noteOf: (id) => (title: 'Note $id', archived: false),
              onOpenNote: (_) {},
              onManageAccounts: () {},
              onClose: controller.close,
              now: () => DateTime(2026, 12, 5, 12),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return (ai, controller);
}

KapyChat _asked(List<KapyAttachment> files, {String text = ''}) {
  final at = DateTime(2026, 12, 5, 11);
  return KapyChat(
    id: 'c1',
    title: 'Lease.pdf',
    createdAt: at,
    updatedAt: at,
    model: KapyModel.cloud,
    messages: [
      KapyMessage(
        id: 'q1',
        role: KapyRole.user,
        text: text,
        at: at,
        attached: files,
      ),
      KapyMessage(
        id: 'a1',
        role: KapyRole.assistant,
        text: 'A lease for the flat.',
        at: at,
      ),
    ],
  );
}

void main() {
  setUpAll(loadTestFonts);

  testWidgets('the paperclip attaches what the file dialog picks, and the '
      'question carries it, words or none', (tester) async {
    final (ai, controller) = await _pump(tester);
    final sources = <KapyAttachSource>[];
    debugKapyAttachPicker = (context, source) async {
      sources.add(source);
      return [XFile('/tmp/Lease.pdf')];
    };
    ai.attachBatches.add(KapyAttachBatch(attached: [_lease]));
    await tester.tap(find.byKey(_attach));
    await tester.pumpAndSettle();
    expect(sources, [KapyAttachSource.files]);
    expect(ai.calls, contains('attachFiles:Lease.pdf:8'));
    expect(find.text('Lease.pdf'), findsOneWidget);

    await tester.tap(find.byKey(_send));
    await tester.pump();
    expect(ai.askedAttached.single, [_lease]);
    expect(controller.attachments.files, isEmpty);
    expect(
      find.byKey(ValueKey('kapy-ai-attached-${_lease.hash}')),
      findsNothing,
    );
  }, variant: _mac);

  testWidgets('a chip\'s ✕ takes the file out and lets it go', (tester) async {
    final (ai, controller) = await _pump(tester);
    debugKapyAttachPicker = (context, source) async => [XFile('/tmp/a')];
    ai.attachBatches.add(KapyAttachBatch(attached: [_lease, _card]));
    await tester.tap(find.byKey(_attach));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey('kapy-ai-attached-${_lease.hash}-remove')),
    );
    await tester.pump();
    expect(controller.attachments.files, [_card]);
    expect(ai.letGoOf, [_lease]);
    await tester.enterText(find.byKey(_field), 'Who is this?');
    await tester.tap(find.byKey(_send));
    await tester.pump();
    expect(ai.askedAttached.single, [_card]);
    expect(ai.calls.last, 'ask:Who is this?:');
  }, variant: _mac);

  testWidgets('what isn\'t attached is said, and a full composer takes no '
      'more', (tester) async {
    final (ai, controller) = await _pump(tester);
    debugKapyAttachPicker = (context, source) async => [XFile('/tmp/a')];
    ai.attachBatches.add(
      KapyAttachBatch(
        attached: [
          for (var i = 0; i < KapyAttachment.perQuestion; i++)
            _file('$i.txt', fill: '$i'),
        ],
        refused: 'A question takes up to 8 files, so 1 was left out.',
      ),
    );
    await tester.tap(find.byKey(_attach));
    await tester.pump();
    await tester.pump();
    expect(
      find.text('A question takes up to 8 files, so 1 was left out.'),
      findsOneWidget,
    );
    expect(controller.attachments.room, 0);
    final button = tester.widget<Tooltip>(
      find.descendant(of: find.byKey(_attach), matching: find.byType(Tooltip)),
    );
    expect(button.message, 'A question takes up to 8 files');
    await tester.pumpAndSettle(const Duration(seconds: 5));
  }, variant: _mac);

  testWidgets('files that arrive together still fill one question at most, '
      'and those left over are let go', (tester) async {
    final (ai, controller) = await _pump(tester);
    final firstDrop = [
      for (var i = 0; i < 5; i++) _file('a$i.txt', fill: '$i'),
    ];
    final secondDrop = [
      for (var i = 5; i < 10; i++) _file('b$i.txt', fill: '$i'),
    ];
    ai.attachBatches
      ..add(KapyAttachBatch(attached: firstDrop))
      ..add(KapyAttachBatch(attached: secondDrop));
    final context = tester.element(find.byKey(_field));
    final draft = controller.attachments;
    await Future.wait([
      kapyAttachFiles(context, ai, draft, [XFile('/tmp/a')]),
      kapyAttachFiles(context, ai, draft, [XFile('/tmp/b')]),
    ]);
    await tester.pump();
    expect(draft.files, [...firstDrop, ...secondDrop.take(3)]);
    expect(draft.room, 0);
    expect(ai.letGoOf, secondDrop.skip(3).toList());
    expect(
      find.text('A question takes up to 8 files, so 2 were left out.'),
      findsOneWidget,
    );
    await tester.pumpAndSettle(const Duration(seconds: 5));
  }, variant: _mac);

  testWidgets('a paste attaches the clipboard\'s files or picture, and its '
      'words paste as words', (tester) async {
    final (ai, controller) = await _pump(tester);
    await tester.tap(find.byKey(_field));
    await tester.pump();

    debugKapyAttachClipboard = () async =>
        (files: ['/tmp/Lease.pdf'], picture: null);
    ai.attachBatches.add(KapyAttachBatch(attached: [_lease]));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(ai.calls, contains('attachFiles:Lease.pdf:8'));

    debugKapyAttachClipboard = () async =>
        (files: const <String>[], picture: Uint8List.fromList([1, 2, 3]));
    ai.attachBatches.add(KapyAttachBatch(attached: [_card]));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(ai.calls, contains('attachPicture:3'));
    expect(controller.attachments.files, [_lease, _card]);

    debugKapyAttachClipboard = () async =>
        (files: const <String>[], picture: null);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? {'text': 'the deposit'} : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byKey(_field)).controller!.text,
      'the deposit',
    );
    expect(controller.attachments.files, hasLength(2));
  }, variant: _mac);

  testWidgets('a question\'s files show under it, with no empty bubble, and '
      '↑ puts them back to ask again', (tester) async {
    final (ai, controller) = await _pump(tester, chat: _asked([_lease]));
    expect(
      find.byKey(ValueKey('kapy-ai-asked-file-${_lease.hash}')),
      findsOneWidget,
    );
    expect(find.text('Lease.pdf'), findsWidgets);
    await tester.tap(find.byKey(_field));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(controller.attachments.files, [_lease]);
    expect(
      find.byKey(ValueKey('kapy-ai-attached-${_lease.hash}')),
      findsOneWidget,
    );
    expect(ai.letGoOf, isEmpty);
    expect(ai.heldAgain, [_lease]);
  }, variant: _mac);

  testWidgets('a file from another device says where it is', (tester) async {
    await _pump(tester, chat: _asked([_lease], text: 'What?'));
    await tester.tap(find.byKey(ValueKey('kapy-ai-asked-file-${_lease.hash}')));
    await tester.pump();
    await tester.pump();
    expect(
      find.text('This file is only on the device it was attached on.'),
      findsOneWidget,
    );
    await tester.pumpAndSettle(const Duration(seconds: 5));
  }, variant: _mac);

  testWidgets('on a phone the paperclip offers Camera, Photos and File', (
    tester,
  ) async {
    final (ai, controller) = await _pump(tester);
    final sources = <KapyAttachSource>[];
    debugKapyAttachPicker = (context, source) async {
      sources.add(source);
      return [XFile('/tmp/IMG_1.jpg')];
    };
    ai.attachBatches.add(KapyAttachBatch(attached: [_card]));
    await tester.tap(find.byKey(_attach));
    await tester.pumpAndSettle();
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('File'), findsOneWidget);
    expect(find.text('Voice'), findsNothing);
    await tester.tap(find.text('Photos'));
    await tester.pumpAndSettle();
    expect(sources, [KapyAttachSource.photos]);
    expect(controller.attachments.files, [_card]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('beside the paperclip, the cost shows whole or not at all, and '
      'the credits stay', (tester) async {
    await _pump(tester);
    final cost = find.byKey(const ValueKey('kapy-ai-credits'));
    final ring = find.byKey(const ValueKey('kapy-ai-credits-ring'));
    expect(tester.widget<Text>(cost).data, 'From 1 credit');
    expect(tester.getSize(cost).width, greaterThan(40));
    expect(ring, findsOneWidget);

    await _pump(tester, width: 320);
    expect(cost, findsNothing);
    expect(ring, findsOneWidget);
    expect(find.byKey(_attach), findsOneWidget);
  }, variant: _mac);
}
