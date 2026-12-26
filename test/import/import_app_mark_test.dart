import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/ui/import/import_parts.dart';
import 'package:material_ui/material_ui.dart';

import '../kapy_icon_finder.dart';

Widget _harness(Widget child) => MaterialApp(
  theme: KapyTheme.light(),
  home: Material(child: Center(child: child)),
);

void main() {
  testWidgets('a folder of files from another app draws a folder, not a '
      'notebook', (tester) async {
    await tester.pumpWidget(
      _harness(const ImportAppMark(app: ImportApp.other, size: 24)),
    );
    expect(findKapyIcon(KapyIcons.diskFolderOutlined), findsOneWidget);
    expect(findKapyIcon(KapyIcons.folderOutlined), findsNothing);
  });

  test('the disk folder glyph is its own icon', () {
    expect(
      KapyIcons.diskFolderOutlined.codePoint,
      isNot(KapyIcons.folderOutlined.codePoint),
    );
    expect(
      identical(
        KapyIcons.diskFolderOutlined.paths,
        KapyIcons.folderOutlined.paths,
      ),
      isFalse,
    );
  });
}
