import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/file_export.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/export/note_export.dart';
import 'package:kapy_notes/ui/note_export_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pdf/pdf.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../export/note_export_fixture.dart';

class _FakePaths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _FakePaths(this.root);

  final Directory root;

  @override
  Future<String?> getTemporaryPath() async =>
      (await Directory('${root.path}/cache').create(recursive: true)).path;

  @override
  Future<String?> getApplicationDocumentsPath() async =>
      (await Directory('${root.path}/docs').create(recursive: true)).path;
}

/// The phones' save and share sheets, as the platform channel sees them.
class _Sheets {
  _Sheets({this.answer = 'Field trip.pdf', this.fails = false});

  final String? answer;
  final bool fails;
  final calls = <(String, Map<Object?, Object?>, bool)>[];

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(FileExport.channel, (call) async {
      final arguments = (call.arguments as Map).cast<Object?, Object?>();
      calls.add((
        call.method,
        arguments,
        File(arguments['path']! as String).existsSync(),
      ));
      if (fails) throw PlatformException(code: 'share-failed');
      return answer;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(FileExport.channel, null),
    );
  }
}

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('kapy-note-export');
    PathProviderPlatform.instance = _FakePaths(root);
  });

  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    root.deleteSync(recursive: true);
  });

  void on(TargetPlatform platform) {
    AppPlatform.debugTargetPlatformOverride = platform;
  }

  Future<NoteExportChoice?>? chosen;
  NoteExporter? using;
  late BuildContext page;

  Future<void> open(
    WidgetTester tester, {
    NoteExporter? exporter,
    bool dark = false,
  }) async {
    chosen = null;
    using = exporter;
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? KapyTheme.dark() : KapyTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              page = context;
              return Center(
                child: TextButton(
                  onPressed: () => chosen = showNoteExportChooser(context),
                  child: const Text('go'),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
  }

  /// Takes what the chooser answered on to the export, as the note's menu
  /// does, and lets the toast that follows come up.
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpAndSettle();
    final choice = await chosen;
    if (choice != null) {
      await tester.runAsync(
        () => runNoteExport(
          page,
          choice,
          exportFixtureRequest(),
          exporter: using,
        ),
      );
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> settleToast(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  }

  Finder row(NoteExportFormat format) =>
      find.byKey(ValueKey('note-export-${format.name}'));

  group('on a Mac or a PC', () {
    for (final dark in [false, true]) {
      testWidgets('the chooser names the four formats in plain words and '
          'nothing else (${dark ? 'dark' : 'light'})', (tester) async {
        on(TargetPlatform.macOS);
        await open(tester, dark: dark);
        expect(find.text('Export note'), findsOneWidget);
        final tops = [
          for (final label in [
            'PDF',
            'Word document',
            'Markdown',
            'Plain text',
          ])
            tester.getTopLeft(find.text(label)).dy,
        ];
        expect(tops, orderedEquals([...tops]..sort()));
        expect(find.byKey(const ValueKey('note-export-save')), findsNothing);
        expect(find.byKey(const ValueKey('note-export-share')), findsNothing);
        await tester.tap(find.text('Word document'));
        await tester.pumpAndSettle();
        expect((await chosen)!.format, NoteExportFormat.word);
      });
    }

    testWidgets('a format goes to the Save window under the note\'s title, '
        'and the file lands where it was told', (tester) async {
      on(TargetPlatform.linux);
      final asked = <(String, NoteExportFormat)>[];
      final path = '${root.path}/Field trip.docx';
      await open(
        tester,
        exporter: NoteExporter(
          paper: PdfPageFormat.a4,
          chooseLocation: (name, format) async {
            asked.add((name, format));
            return path;
          },
        ),
      );
      await tester.tap(row(NoteExportFormat.word));
      await tester.pump();
      await finish(tester);
      expect(asked, [('Field trip.docx', NoteExportFormat.word)]);
      final docx = ZipDecoder().decodeBytes(File(path).readAsBytesSync());
      expect(docx.findFile('word/document.xml'), isNotNull);
      await tester.pump();
      expect(find.text('Note exported'), findsOneWidget);
      await settleToast(tester);
    });

    testWidgets('Markdown with pictures and files suggests a zip', (
      tester,
    ) async {
      on(TargetPlatform.windows);
      final asked = <String>[];
      await open(
        tester,
        exporter: NoteExporter(
          chooseLocation: (name, _) async {
            asked.add(name);
            return '${root.path}/$name';
          },
        ),
      );
      await tester.tap(row(NoteExportFormat.markdown));
      await tester.pump();
      await finish(tester);
      expect(asked, ['Field trip.zip']);
      expect(File('${root.path}/Field trip.zip').existsSync(), isTrue);
      await settleToast(tester);
    });

    testWidgets('closing the Save window does nothing at all', (tester) async {
      on(TargetPlatform.macOS);
      await open(
        tester,
        exporter: NoteExporter(chooseLocation: (_, _) async => null),
      );
      await tester.tap(row(NoteExportFormat.plainText));
      await tester.pump();
      await finish(tester);
      await tester.pump();
      expect(find.text('Note exported'), findsNothing);
      expect(find.textContaining("couldn't"), findsNothing);
      expect(root.listSync(), isEmpty);
    });

    testWidgets('a file that can\'t be written says so in one sentence', (
      tester,
    ) async {
      on(TargetPlatform.linux);
      await open(
        tester,
        exporter: NoteExporter(
          chooseLocation: (_, _) async => '${root.path}/missing/dir/x.txt',
        ),
      );
      await tester.tap(row(NoteExportFormat.plainText));
      await tester.pump();
      await finish(tester);
      await tester.pump();
      expect(find.text("This note couldn't be exported."), findsOneWidget);
      await settleToast(tester);
    });
  });

  group('on a phone', () {
    for (final (platform, save) in [
      (TargetPlatform.iOS, 'Save to Files'),
      (TargetPlatform.android, 'Save to device'),
    ]) {
      for (final dark in [false, true]) {
        testWidgets('${platform.name} picks a format, then saves or shares '
            '(${dark ? 'dark' : 'light'})', (tester) async {
          on(platform);
          await open(tester, dark: dark);
          for (final label in [
            'PDF',
            'Word document',
            'Markdown',
            'Plain text',
          ]) {
            expect(find.text(label), findsOneWidget);
            expect(
              tester
                  .getSize(
                    find.ancestor(
                      of: find.text(label),
                      matching: find.byType(InkWell),
                    ),
                  )
                  .height,
              greaterThanOrEqualTo(44),
            );
          }
          expect(find.text(save), findsOneWidget);
          expect(find.text('Share'), findsOneWidget);
          await tester.tap(row(NoteExportFormat.markdown));
          await tester.pump();
          await tester.tap(find.text('Share'));
          await tester.pumpAndSettle();
          final choice = (await chosen)!;
          expect(choice.format, NoteExportFormat.markdown);
          expect(choice.share, isTrue);
        });
      }
    }

    testWidgets('Share hands the built file to the share sheet', (
      tester,
    ) async {
      on(TargetPlatform.android);
      final sheets = _Sheets(answer: 'Field trip.txt')..install();
      await open(tester, exporter: NoteExporter(paper: PdfPageFormat.a4));
      await tester.tap(row(NoteExportFormat.plainText));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('note-export-share')));
      await tester.pump();
      await finish(tester);
      final (method, arguments, existed) = sheets.calls.single;
      expect(method, 'share');
      expect(arguments['suggestedName'], 'Field trip.txt');
      expect(arguments['mimeType'], 'text/plain');
      expect(existed, isTrue);
      expect(
        File(arguments['path']! as String).readAsStringSync(),
        startsWith('Field trip\n'),
      );
      await tester.pump();
      expect(find.text('Note exported'), findsNothing);
      await settleToast(tester);
    });

    testWidgets('Save hands it to the save sheet and leaves no copy behind', (
      tester,
    ) async {
      on(TargetPlatform.iOS);
      final sheets = _Sheets(answer: 'Field trip.docx')..install();
      await open(tester, exporter: NoteExporter(paper: PdfPageFormat.a4));
      await tester.tap(row(NoteExportFormat.word));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('note-export-save')));
      await tester.pump();
      await finish(tester);
      final (method, arguments, existed) = sheets.calls.single;
      expect(method, 'save');
      expect(arguments['suggestedName'], 'Field trip.docx');
      expect(
        arguments['mimeType'],
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      );
      expect(existed, isTrue);
      expect(File(arguments['path']! as String).existsSync(), isFalse);
      await tester.pump();
      expect(find.text('Note exported'), findsOneWidget);
      await settleToast(tester);
    });

    testWidgets('closing the sheet says nothing; a failure says one sentence', (
      tester,
    ) async {
      on(TargetPlatform.android);
      final closed = _Sheets(answer: null)..install();
      await open(tester, exporter: NoteExporter(paper: PdfPageFormat.a4));
      await tester.tap(find.byKey(const ValueKey('note-export-save')));
      await tester.pump();
      await finish(tester);
      await tester.pump();
      expect(closed.calls.single.$1, 'save');
      expect(find.text('Note exported'), findsNothing);
      expect(find.textContaining("couldn't"), findsNothing);

      _Sheets(fails: true).install();
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await tester.tap(row(NoteExportFormat.plainText));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('note-export-share')));
      await tester.pump();
      await finish(tester);
      await tester.pump();
      expect(find.text("This note couldn't be exported."), findsOneWidget);
      await settleToast(tester);
    });
  });
}
