import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/sync/spaces.dart';
import 'package:kapy_notes/ui/member_avatars.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  SpaceMember member(String id, String name) => SpaceMember(
    userId: id,
    email: '$id@example.com',
    name: name,
    role: SpaceRole.member,
    joinedAt: DateTime(2026),
    hasKey: true,
  );

  Future<void> pump(WidgetTester tester, List<SpaceMember> members) =>
      tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Center(
              child: MemberAvatars(
                members: members,
                currentUserId: 'me',
                onPressed: () {},
              ),
            ),
          ),
        ),
      );

  testWidgets('a shared note shows who else has it, not your own face', (
    tester,
  ) async {
    await pump(tester, [
      member('me', 'Sanjay'),
      member('priya', 'Priya'),
      member('pankaj', 'Pankaj'),
    ]);

    expect(find.byKey(const ValueKey('member-avatar-me')), findsNothing);
    expect(find.byKey(const ValueKey('member-avatar-priya')), findsOneWidget);
    expect(find.byKey(const ValueKey('member-avatar-pankaj')), findsOneWidget);
    expect(find.bySemanticsLabel('Shared with Priya, Pankaj'), findsOneWidget);
  });

  testWidgets('a note only you are left in draws no row', (tester) async {
    await pump(tester, [member('me', 'Sanjay')]);

    expect(find.byKey(const ValueKey('toolbar-members')), findsNothing);
  });
}
