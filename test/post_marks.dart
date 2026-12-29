import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/posts.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_post.dart';
import 'package:material_ui/material_ui.dart';

/// Decodes the networks' bitmap marks, which a widget test's fake clock
/// never gets round to, so a picture shows them as the app does.
Future<void> loadPostMarks(WidgetTester tester, Finder within) async {
  final context = tester.element(within);
  await tester.runAsync(() async {
    for (final network in PostNetwork.values) {
      for (final dark in [false, true]) {
        final path = PostMark.asset(network, dark: dark);
        if (path != null && path.endsWith('.png')) {
          await precacheImage(AssetImage(path), context);
        }
      }
    }
  });
  await tester.pumpAndSettle();
}
