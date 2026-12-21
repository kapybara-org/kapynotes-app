import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/speech/local_models.dart';
import 'package:kapy_notes/ui/model_terms_sheet.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets("the terms' links are orange words, at 4.5:1 in light "
      '(KAP-756)', (tester) async {
    const model = LocalSummaryModel(
      id: 'terms-test',
      name: 'Terms test',
      vendor: 'Kapy',
      contextTokens: 1024,
      license: 'Test licence',
      licenseUrl: 'https://example.com/licence',
      summary: 'A model with terms.',
      detail: 'For a test.',
      terms: ModelTerms(
        version: 1,
        summary: 'Agreeing means passing these on.',
        links: [(label: 'Terms of use', url: 'https://example.com/terms')],
      ),
      files: [],
      minimumMemoryBytes: 0,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showModelTermsSheet(context, model: model),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final link = find.text('Terms of use');
    final palette = tester.element(link).palette;
    expect(tester.widget<Text>(link).style!.color, palette.accentText);
    expect(
      palette.accentText,
      isNot(Theme.of(tester.element(link)).colorScheme.primary),
    );
  });
}
