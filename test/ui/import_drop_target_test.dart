import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/ui/editor/image_drop_target.dart';
import 'package:kapy_notes/ui/import/import_drop_target.dart';
import 'package:material_ui/material_ui.dart';

const _codec = StandardMethodCodec();

Future<void> _drop(WidgetTester tester, Offset at, List<String> paths) async {
  Future<void> send(String method, Object arguments) =>
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'desktop_drop',
        _codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );
  await send('entered', [at.dx, at.dy]);
  await send('updated', [at.dx, at.dy]);
  await tester.pump();
  await send('performOperation', paths);
  await tester.pump();
}

void main() {
  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets(
      'on ${platform.name}, an export dropped beside the note imports',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await tester.binding.setSurfaceSize(const Size(1600, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final imported = <List<String>>[];
        final attached = <List<XFile>>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: ImportDropTarget(
              onFiles: (inputs) =>
                  imported.add([for (final input in inputs) input.path]),
              child: Row(
                children: [
                  const Expanded(child: SizedBox.expand()),
                  Expanded(
                    child: ImageDropTarget(
                      onFiles: attached.add,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        const enex = 'test/fixtures/import/evernote/Travel.enex';
        await _drop(tester, const Offset(200, 300), [enex]);
        expect(imported, [
          [enex],
        ]);

        await _drop(tester, const Offset(1200, 300), [enex]);
        expect(
          imported,
          hasLength(1),
          reason: 'the note’s page keeps the drop',
        );
        expect(attached, hasLength(1));

        await _drop(tester, const Offset(200, 300), ['/tmp/photo.png']);
        expect(
          imported,
          hasLength(1),
          reason: 'Import leaves files it can’t read',
        );
      },
    );
  }

  testWidgets('a drop on an open dialog over a note goes to the dialog '
      'alone', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final behind = <List<String>>[];
    final inDialog = <List<String>>[];
    final attached = <List<XFile>>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: ImportDropTarget(
          onFiles: (inputs) => behind.add([for (final i in inputs) i.path]),
          child: ImageDropTarget(
            onFiles: attached.add,
            child: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => Center(
                      child: ImportDropTarget(
                        onFiles: (inputs) =>
                            inDialog.add([for (final i in inputs) i.path]),
                        child: const SizedBox(width: 600, height: 400),
                      ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    const enex = 'test/fixtures/import/evernote/Travel.enex';
    await _drop(tester, const Offset(600, 400), [enex]);
    expect(inDialog, [
      [enex],
    ]);
    expect(behind, isEmpty);
    expect(attached, isEmpty, reason: 'the note under the dialog takes none');

    Navigator.of(tester.element(find.text('open'))).pop();
    await tester.pumpAndSettle();
    await _drop(tester, const Offset(600, 400), [enex]);
    expect(attached, hasLength(1), reason: 'with it closed, the note does');
  });

  test('takes only what an importer reads', () {
    expect(
      ImportDropTarget.takes([
        const ImportInput('test/fixtures/import/evernote/Travel.enex'),
      ]),
      isTrue,
    );
    expect(ImportDropTarget.takes([const ImportInput('/tmp/a.png')]), isFalse);
  });
}
