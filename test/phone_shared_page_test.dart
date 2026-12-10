import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/sync/presence.dart';
import 'package:kapy_notes/sync/spaces.dart';
import 'package:kapy_notes/ui/collaborator_colors.dart';
import 'package:kapy_notes/ui/profile_avatar.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';

import 'kapy_icon_finder.dart';
import 'support/sharing_devices.dart' show Device;
import 'sync/fake_server.dart';
import 'test_fonts.dart';

/// A phone's Shared page, read like the Notes list: each person under a
/// heading in the list's heading style, with their faces, their name and a
/// quieter line saying which way the notes go and how many, over their notes
/// in one card, the rows the Notes list draws.
void main() {
  late FakeServer server;
  late Device sam;
  late Device priya;
  late Device wen;
  late Device kwame;
  late Device bart;
  const luca = 'luca@example.com';
  const nadia = 'nadia@example.com';
  const longName = 'Bartholomew Alexander Montgomery-Fairweather';
  const longTitle =
      'The meter has arrived at the house, but not the electrician';
  final now = DateTime(2026, 11, 23, 9, 41);
  late Map<String, DateTime> edited;
  late String callId;

  setUpAll(loadTestFonts);

  setUp(() {
    server = FakeServer();
    for (final (id, name) in [
      ('user-1', 'Sam Rivera'),
      ('user-2', 'Priya Nair'),
      ('user-3', 'Wen Zhou'),
      ('user-4', 'Kwame Mensah'),
      ('user-5', longName),
    ]) {
      server.user(id)
        ..name = name
        ..email = '${name.split(' ').first.toLowerCase()}@example.com';
    }
    sam = Device(server, userId: 'user-1', device: 'sam');
    priya = Device(server, userId: 'user-2', device: 'priya');
    wen = Device(server, userId: 'user-3', device: 'wen');
    kwame = Device(server, userId: 'user-4', device: 'kwame');
    bart = Device(server, userId: 'user-5', device: 'bart');
  });

  tearDown(() {
    for (final device in [sam, priya, wen, kwame, bart]) {
      device.dispose();
    }
  });

  String tokenFor(String email) =>
      server.outbox.lastWhere((sent) => sent.to == email).token;

  /// Sam shares Call with Arjun and Renewal notes with Priya, who joins, and
  /// luca, who hasn't yet, and Spare keys with nadia alone; Wen shares Book
  /// club picks with Sam, who can only view it. With [invitation], Kwame's
  /// invitation to Offsite plan waits for Sam's answer. With [long],
  /// Bartholomew, whose name is long, shares a note whose title is too.
  Future<void> shareAround(
    WidgetTester tester, {
    bool invitation = false,
    bool long = false,
  }) => tester.runAsync(() async {
    for (final device in [sam, priya, wen, kwame, bart]) {
      await device.boot();
    }
    final call = sam.notes.create(
      body: 'Call with Arjun\nPricing page by Friday\n☐ Send the deck',
    );
    final renewal = sam.notes.create(
      body:
          'Renewal notes\nFor the call with Acme on Friday.\n'
          '☐ Pull the numbers\n☐ Book the room',
    );
    final keys = sam.notes.create(body: 'Spare keys\nWith the neighbour at 4B');
    final book = wen.notes.create(
      body: 'Book club picks\nThe Overstory first, then Piranesi',
    );
    final meter = long
        ? bart.notes.create(
            body: '$longTitle\nThe panels go up on Thursday, weather allowing',
          )
        : null;
    callId = call.id;
    edited = {
      call.id: DateTime(2026, 11, 23, 8, 55),
      book.id: DateTime(2026, 11, 23, 7, 50),
      ?meter?.id: DateTime(2026, 11, 21, 18, 30),
      renewal.id: DateTime(2026, 11, 20, 16, 5),
      keys.id: DateTime(2026, 11, 18, 12),
    };
    await sam.sync.syncNow();
    await wen.sync.syncNow();
    await bart.sync.syncNow();
    for (final note in [call, renewal]) {
      final sent = server.outbox.length;
      await sam.sharing.shareNoteWithPeople(note.id, {
        priya.email: SpaceRole.member,
        luca: SpaceRole.member,
      });
      if (server.outbox.skip(sent).any((mail) => mail.to == priya.email)) {
        await priya.sharing.acceptInvite(tokenFor(priya.email));
        await priya.sync.syncNow();
      }
    }
    await sam.sharing.shareNoteWith(keys.id, email: nadia);
    await wen.sharing.shareNoteWith(
      book.id,
      email: sam.email,
      role: SpaceRole.viewer,
    );
    await sam.sharing.acceptInvite(tokenFor(sam.email));
    await wen.sync.syncNow();
    if (meter != null) {
      await bart.sharing.shareNoteWith(meter.id, email: sam.email);
      await sam.sharing.acceptInvite(tokenFor(sam.email));
      await bart.sync.syncNow();
    }
    if (invitation) {
      final offsite = kwame.notes.create(body: 'Offsite plan');
      await kwame.sync.syncNow();
      await kwame.sharing.shareNoteWith(offsite.id, email: sam.email);
    }
    await sam.sharing.refresh();
    await sam.sync.syncNow();
  });

  /// The page on [device], an iPhone 15 unless named, with Priya typing in
  /// Call with Arjun.
  Future<void> pumpPage(
    WidgetTester tester, {
    ValueChanged<String>? onOpenPerson,
    VoidCallback? onSearch,
    Brightness brightness = Brightness.dark,
    List<Note> unnamed = const [],
    double textScale = 1,
    _Phone device = _Phone.iphone,
  }) async {
    tester.view.physicalSize = device.size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    AppPlatform.debugTargetPlatformOverride = device.platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final notes = [
      for (final note in sam.notes.notes)
        if (sidebarTabLists(SidebarTab.shared, note, sam.sharing))
          note.copyWith(updatedAt: edited[note.id]),
      ...unnamed,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    await tester.pumpWidget(
      MaterialApp(
        theme:
            (brightness == Brightness.dark
                    ? KapyTheme.dark()
                    : KapyTheme.light())
                .copyWith(platform: device.platform),
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Sidebar(
            phone: true,
            notes: notes,
            selectedId: null,
            query: '',
            displayTime: (time) => time,
            now: () => now,
            onSearch: onSearch ?? () {},
            onSelect: (_) {},
            sharing: sam.sharing,
            tab: SidebarTab.shared,
            onTabChanged: (_) {},
            onOpenPerson: onOpenPerson,
            collaborators: {
              callId: const [
                Collaborator(
                  userId: 'user-2',
                  name: 'Priya',
                  fullName: 'Priya Nair',
                  typing: true,
                ),
              ],
            },
            searchPlaceholder: 'Search shared notes',
            windowBar: PhoneListTitle(
              title: 'Shared',
              count: notes.length,
              onBack: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder heading(String name) => find.ancestor(
    of: find.text(name),
    matching: find.byWidgetPredicate(
      (widget) => switch (widget.key) {
        ValueKey<String>(:final value) => value.startsWith('share-group-'),
        _ => false,
      },
    ),
  );

  Finder row(String title) => find.widgetWithText(NoteRow, title);

  /// Scrolls the list until [text] is on screen.
  Future<void> reveal(WidgetTester tester, String text) =>
      tester.scrollUntilVisible(
        find.text(text),
        80,
        scrollable: find
            .byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.axisDirection == AxisDirection.down,
            )
            .first,
      );

  for (final (name, line, people, opens) in [
    (
      'Wen Zhou',
      'Shared 1 note with you',
      ['wen@example.com'],
      'wen@example.com',
    ),
    (
      'Priya and luca',
      'You shared 2 notes · waiting for luca',
      ['priya@example.com', luca],
      'priya@example.com',
    ),
    ('nadia', 'You shared 1 note · not joined yet', [nadia], nadia),
  ]) {
    testWidgets('"$name" leads with their faces, is set as the Notes list '
        'heads a day, says "$line" under it, and opens that person from '
        'anywhere on it', (tester) async {
      await shareAround(tester);
      String? opened;
      await pumpPage(tester, onOpenPerson: (email) => opened = email);
      final palette = KapyTheme.darkPalette;
      final group = heading(name);
      expect(group, findsOne);

      final words = tester.widget<Text>(find.text(name));
      expect(words.style?.fontSize, 17);
      expect(words.style?.height, 22 / 17);
      expect(words.style?.color, palette.textPrimary);
      expect(words.maxLines, 1);
      final quiet = tester.widget<Text>(
        find.descendant(of: group, matching: find.text(line)),
      );
      expect(quiet.style?.fontSize, 13);
      expect(quiet.style?.color, palette.textTertiary);
      expect(quiet.maxLines, isNull, reason: 'it wraps rather than cut');
      expect(tester.getSize(find.text(line)).height, 16, reason: 'one line');
      final nameRect = tester.getRect(find.text(name));
      expect(
        tester.getRect(find.text(line)).top,
        greaterThanOrEqualTo(nameRect.bottom),
      );

      for (final email in people) {
        final face = find.descendant(
          of: group,
          matching: find.byKey(ValueKey('share-face-$email')),
        );
        expect(face, findsOne);
        expect(tester.getSize(face), const Size(32, 32));
        expect(tester.getRect(face).right, lessThan(nameRect.left));
      }

      final chevron = find.descendant(
        of: group,
        matching: findKapyIcon(KapyIcons.chevronRightRounded),
      );
      expect(chevron, findsOne);
      expect(tester.getSize(chevron), const Size(14, 14));
      expect(tester.widget<KapyIcon>(chevron).color, palette.textTertiary);
      expect(
        tester.getRect(chevron).right,
        393 - 20,
        reason: 'the › ends on the card’s edge, as View all does',
      );

      for (final target in [
        find.text(name),
        find.text(line),
        find.byKey(ValueKey('share-face-${people.first}')),
        chevron,
      ]) {
        opened = null;
        await tester.tap(target);
        expect(opened, opens);
      }
    });
  }

  testWidgets('a heading is at least a 44 pt target, sits in line with the '
      'words of the card under it, rings its faces in the page and whoever '
      'is in one of its notes in their colour', (tester) async {
    await shareAround(tester);
    String? opened;
    await pumpPage(tester, onOpenPerson: (email) => opened = email);
    final palette = KapyTheme.darkPalette;
    final group = heading('Priya and luca');
    final box = tester.getRect(group);
    expect(box.height, greaterThanOrEqualTo(44));
    final first = row('Call with Arjun');
    expect(
      tester
          .getRect(find.byKey(const ValueKey('share-face-priya@example.com')))
          .left,
      tester.getRect(find.text('Call with Arjun')).left,
      reason: 'the faces start where the titles under them do',
    );
    expect(tester.getRect(first).top - box.bottom, 12);
    for (final dy in [box.top + 1, box.bottom - 1]) {
      opened = null;
      await tester.tapAt(Offset(box.right - 30, dy));
      expect(opened, 'priya@example.com', reason: 'a tap at y = $dy');
    }

    ProfileAvatar face(String email) => tester.widget<ProfileAvatar>(
      find.descendant(
        of: find.byKey(ValueKey('share-face-$email')),
        matching: find.byType(ProfileAvatar),
      ),
    );
    expect(
      face('priya@example.com').ring,
      collaboratorColor('user-2', on: Brightness.dark),
      reason: 'Priya is in Call with Arjun',
    );
    expect(face(luca).ring, palette.sidebarColor);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('share-face-$luca')),
        matching: find.byType(Opacity),
      ),
      findsOne,
      reason: 'luca hasn’t joined, so his face is faded',
    );
  });

  testWidgets('a screen reader hears a heading button named for its person '
      'and its line, and its tap opens that person', (tester) async {
    final semantics = tester.ensureSemantics();
    await shareAround(tester);
    String? opened;
    await pumpPage(tester, onOpenPerson: (email) => opened = email);
    const label = 'Wen Zhou. Shared 1 note with you';
    expect(
      tester.getSemantics(heading('Wen Zhou')),
      matchesSemantics(
        isHeader: true,
        isButton: true,
        hasTapAction: true,
        label: label,
      ),
    );
    tester.semantics.tap(find.semantics.byLabel(label));
    expect(opened, 'wen@example.com');
    semantics.dispose();
  });

  testWidgets('a group nobody can be named for has its words alone: no '
      'faces, no line, no › and no button', (tester) async {
    final semantics = tester.ensureSemantics();
    await shareAround(tester);
    String? opened;
    await pumpPage(
      tester,
      onOpenPerson: (email) => opened = email,
      unnamed: [
        Note(
          id: 'unknown',
          body: 'Shopping list\nOat milk',
          createdAt: now,
          updatedAt: DateTime(2026, 11, 23, 9),
          spaceId: 'space-this-device-has-not-heard-of',
        ),
      ],
    );
    final group = heading('Shared');
    expect(group, findsOne);
    expect(
      find.descendant(of: group, matching: find.byType(ProfileAvatar)),
      findsNothing,
    );
    expect(
      find.descendant(
        of: group,
        matching: findKapyIcon(KapyIcons.chevronRightRounded),
      ),
      findsNothing,
    );
    expect(
      tester.getSemantics(group),
      matchesSemantics(isHeader: true, label: 'Shared'),
    );
    await tester.tap(find.descendant(of: group, matching: find.text('Shared')));
    expect(opened, isNull);
    semantics.dispose();
  });

  testWidgets('people come in the order of their latest note, newest first', (
    tester,
  ) async {
    await shareAround(tester, long: true);
    await pumpPage(tester, onOpenPerson: (_) {});
    final tops = [
      for (final name in ['Priya and luca', 'Wen Zhou', longName, 'nadia'])
        tester.getRect(heading(name)).top,
    ];
    expect(tops, [...tops]..sort());
  });

  testWidgets('a person’s notes sit in one card, as a day’s do in Notes: a '
      'hairline between two of them only, and every time on one right edge', (
    tester,
  ) async {
    await shareAround(tester, long: true);
    await pumpPage(tester, onOpenPerson: (_) {});
    final palette = KapyTheme.darkPalette;
    for (final title in [
      'Call with Arjun',
      'Renewal notes',
      'Book club picks',
      longTitle,
      'Spare keys',
    ]) {
      await reveal(tester, title);
      final rowRect = tester.getRect(row(title));
      expect(rowRect.left, 20, reason: title);
      expect(rowRect.right, 393 - 20, reason: title);
      expect(
        find.ancestor(
          of: row(title),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is ColoredBox && widget.color == palette.cardBackground,
          ),
        ),
        findsOne,
        reason: '$title is in a card',
      );
    }
    for (final (title, time) in [
      ('Call with Arjun', '8:55'),
      ('Renewal notes', 'Fri'),
      ('Book club picks', '7:50'),
      (longTitle, 'Sat'),
      ('Spare keys', 'Wed'),
    ]) {
      await reveal(tester, title);
      expect(
        tester
            .getRect(find.descendant(of: row(title), matching: find.text(time)))
            .right,
        393 - 20 - 16,
        reason: '$title’s time',
      );
    }
    // Two of Priya's notes: one hairline, and none between people.
    expect(find.byType(Divider), findsOne);
  });

  testWidgets('a long name and a long title are cut short, never the time or '
      'the ›', (tester) async {
    await shareAround(tester, long: true);
    for (final device in [_Phone.se, _Phone.duoUpright]) {
      await pumpPage(tester, onOpenPerson: (_) {}, device: device);
      final edge = device.size.width - 20;
      await reveal(tester, longTitle);
      final name = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.text(longName),
          matching: find.byType(RichText),
        ),
      );
      expect(name.didExceedMaxLines, isTrue, reason: device.name);
      expect(
        tester
            .getRect(
              find.descendant(
                of: heading(longName),
                matching: findKapyIcon(KapyIcons.chevronRightRounded),
              ),
            )
            .right,
        edge,
        reason: device.name,
      );
      final title = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.text(longTitle),
          matching: find.byType(RichText),
        ),
      );
      expect(title.didExceedMaxLines, isTrue, reason: device.name);
      final time = find.descendant(
        of: row(longTitle),
        matching: find.text('Sat'),
      );
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: time, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse, reason: device.name);
      expect(tester.getRect(time).right, edge - 16, reason: device.name);
    }
  });

  testWidgets('in the Duo’s narrowest column a heading’s line wraps whole, '
      'never cut', (tester) async {
    await shareAround(tester, long: true);
    await pumpPage(tester, onOpenPerson: (_) {}, device: _Phone.duoUpright);
    for (final line in [
      'You shared 2 notes · waiting for luca',
      'Shared 1 note with you',
    ]) {
      final text = find.text(line).first;
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: text, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse, reason: line);
      expect(tester.getRect(text).right, lessThanOrEqualTo(260 - 20));
    }
    final line = find.text('You shared 2 notes · waiting for luca');
    expect(
      tester.getSize(line).height,
      greaterThan(32),
      reason: 'it takes two more lines here',
    );
    // The faces and the › stay level with the name and the line's first
    // line, not the middle of the wrapped block.
    final name = tester.getRect(find.text('Priya and luca'));
    final level = (name.top + name.top + 22 + 2 + 16) / 2;
    expect(
      tester
          .getRect(find.byKey(const ValueKey('share-face-priya@example.com')))
          .center
          .dy,
      moreOrLessEquals(level, epsilon: 0.5),
    );
    expect(
      tester
          .getRect(
            find.descendant(
              of: heading('Priya and luca'),
              matching: findKapyIcon(KapyIcons.chevronRightRounded),
            ),
          )
          .center
          .dy,
      moreOrLessEquals(level, epsilon: 0.5),
    );
  });

  testWidgets('at 1.3× text a heading grows with its words rather than '
      'cutting a short name', (tester) async {
    await shareAround(tester);
    await pumpPage(tester, onOpenPerson: (_) {}, textScale: 1.3);
    final name = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.text('Wen Zhou'),
        matching: find.byType(RichText),
      ),
    );
    expect(name.didExceedMaxLines, isFalse);
    expect(name.size.height, greaterThan(22));
    expect(tester.getSize(heading('Wen Zhou')).height, greaterThan(44));
  });

  testWidgets('the search field opens search, and reads just Search at 1.3× '
      'text so it is not cut short', (tester) async {
    await shareAround(tester);
    var searched = 0;
    await pumpPage(tester, onOpenPerson: (_) {}, onSearch: () => searched++);
    expect(find.text('Search shared notes'), findsOneWidget);
    await tester.tap(find.text('Search shared notes'));
    await tester.pumpAndSettle();
    expect(searched, 1);

    await pumpPage(tester, onOpenPerson: (_) {}, textScale: 1.3);
    expect(find.text('Search shared notes'), findsNothing);
    expect(find.text('Search'), findsOneWidget);
  });

  testWidgets('an invitation’s Decline and Accept are set in Figtree, as the '
      'card around them is', (tester) async {
    await shareAround(tester, invitation: true);
    await pumpPage(tester, onOpenPerson: (_) {});
    for (final label in ['Decline', 'Accept']) {
      final words = tester.widget<RichText>(
        find.descendant(of: find.text(label), matching: find.byType(RichText)),
      );
      expect(words.text.style?.fontFamily, AppFonts.ui, reason: label);
    }
  });

  testWidgets('without a way to open people, a heading has no › and is no '
      'button', (tester) async {
    final semantics = tester.ensureSemantics();
    await shareAround(tester);
    await pumpPage(tester);
    expect(find.text('Wen Zhou'), findsOne);
    expect(findKapyIcon(KapyIcons.chevronRightRounded), findsNothing);
    expect(
      tester.getSemantics(heading('Wen Zhou')),
      matchesSemantics(
        isHeader: true,
        label: 'Wen Zhou. Shared 1 note with you',
      ),
    );
    semantics.dispose();
  });

  testWidgets('rows give the preview, who is typing and the tasks, keep '
      'their time, and carry no shared mark', (tester) async {
    await shareAround(tester);
    await pumpPage(tester, onOpenPerson: (_) {});
    final holds = find.byKey(const ValueKey('note-row-holds'));

    final call = row('Call with Arjun');
    expect(
      find.descendant(of: call, matching: find.text('Pricing page by Friday')),
      findsOne,
    );
    final callHolds = find.descendant(of: call, matching: holds);
    expect(
      find.descendant(of: callHolds, matching: find.text('Priya is typing…')),
      findsOne,
    );
    expect(
      find.descendant(of: callHolds, matching: find.text('0 of 1')),
      findsOne,
    );
    expect(
      find.descendant(of: call, matching: find.text('8:55')),
      findsOne,
      reason: 'the time stays where it is while someone types',
    );

    final renewal = row('Renewal notes');
    expect(
      find.descendant(
        of: renewal,
        matching: find.text('For the call with Acme on Friday.'),
      ),
      findsOne,
    );
    expect(
      find.descendant(of: renewal, matching: find.text('0 of 2')),
      findsOne,
    );
    expect(
      find.descendant(
        of: renewal,
        matching: find.byKey(const ValueKey('note-row-live')),
      ),
      findsNothing,
    );

    final book = row('Book club picks');
    expect(
      find.descendant(
        of: find.descendant(of: book, matching: holds),
        matching: find.text('View only'),
      ),
      findsOne,
    );

    expect(
      find.descendant(of: row('Spare keys'), matching: holds),
      findsNothing,
    );
    expect(findKapyIcon(KapyIcons.groupOutlined), findsNothing);
  });

  for (final device in _Phone.values) {
    for (final brightness in Brightness.values) {
      testWidgets('the phone Shared page, ${device.golden}, '
          '${brightness.name}', (tester) async {
        await shareAround(tester, invitation: true, long: true);
        await pumpPage(
          tester,
          onOpenPerson: (_) {},
          brightness: brightness,
          device: device,
        );
        expect(find.textContaining('Kwame Mensah'), findsWidgets);
        await expectLater(
          find.byType(Sidebar),
          matchesGoldenFile(
            'goldens/phone_shared_page_${device.golden}_${brightness.name}.png',
          ),
        );
      });
    }
  }

  // One note, several notes with someone still to join, an invitation nobody
  // has taken up, and a name too long for the line.
  for (final (state, name) in [
    ('one_note', 'Wen Zhou'),
    ('many_notes', 'Priya and luca'),
    ('pending_invite', 'nadia'),
    ('long_name', longName),
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets('a Shared heading, $state, ${brightness.name}', (
        tester,
      ) async {
        await shareAround(tester, long: true);
        await pumpPage(tester, onOpenPerson: (_) {}, brightness: brightness);
        await reveal(tester, name);
        await expectLater(
          heading(name),
          matchesGoldenFile(
            'goldens/phone_shared_heading_${state}_${brightness.name}.png',
          ),
        );
      });
    }
  }
}

/// The phones the page is drawn on: an iPhone 15, an iPhone SE, a Pixel 7,
/// and the list column of the Duo opened upright and on its side.
enum _Phone {
  iphone(Size(393, 852), TargetPlatform.iOS, 'iphone'),
  se(Size(375, 667), TargetPlatform.iOS, 'se'),
  android(Size(412, 915), TargetPlatform.android, 'android'),
  duoUpright(Size(260, 835), TargetPlatform.iOS, 'duo_upright'),
  duoSideways(Size(300, 669), TargetPlatform.iOS, 'duo_sideways');

  const _Phone(this.size, this.platform, this.golden);

  final Size size;
  final TargetPlatform platform;
  final String golden;
}
