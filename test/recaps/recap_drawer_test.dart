import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/ui/recaps/recap_drawer.dart';
import 'package:kapy_notes/ui/recaps/recap_story_view.dart';
import 'package:kapy_notes/ui/store_rating_scope.dart';
import 'package:material_ui/material_ui.dart';

import '../support/store_rating.dart';
import 'recap_fixtures.dart';
import 'recap_maker_fixtures.dart';

/// What the drawer handed the app.
class _Calls {
  final List<RecapPeriod> asked = [];
  final List<String> went = [];

  late final hooks = RecapDrawerHooks(
    onAsk: asked.add,
    saveAsNote: (_) => went.add('save'),
    shareImage: (_, _) async => went.add('share'),
    onManageAccounts: () => went.add('accounts'),
    onSignIn: () => went.add('sign in'),
    onUpgrade: () => went.add('upgrade'),
  );
}

void main() {
  late MakerWorld w;

  setUp(() => w = MakerWorld());
  tearDown(() {
    w.maker.dispose();
    AppPlatform.debugTargetPlatformOverride = null;
  });

  /// With [fullYear], twenty notes in March too, so 2026 has enough for a
  /// recap and a first note long before November.
  Future<void> start(
    WidgetTester tester, {
    AnswerEngine? engine,
    int? left = 412,
    bool fullYear = false,
  }) => tester.runAsync(
    () => w.start(
      engine: engine ?? ScriptedEngine([monthDigest, monthAnswer]),
      left: left,
      more: fullYear
          ? (world) {
              for (var day = 1; day <= 20; day++) {
                world.note(
                  'mar$day',
                  '2026-03-${day.toString().padLeft(2, '0')}T09:00:00Z',
                );
              }
            }
          : null,
    ),
  );

  /// Opens the drawer on [period] from a page, on an iPhone unless [desktop]
  /// or [android],
  /// in an app whose store rating is [rating].
  Future<_Calls> open(
    WidgetTester tester,
    RecapPeriod period, {
    bool desktop = false,
    bool android = false,
    ToldRating? rating,
  }) async {
    AppPlatform.debugTargetPlatformOverride = desktop
        ? TargetPlatform.macOS
        : android
        ? TargetPlatform.android
        : TargetPlatform.iOS;
    tester.view
      ..physicalSize = desktop ? const Size(1440, 900) : const Size(393, 852)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final calls = _Calls();
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        builder: (context, child) =>
            StoreRatingScope(rating: rating, child: child!),
        home: Builder(
          builder: (context) => Align(
            alignment: Alignment.topLeft,
            child: GestureDetector(
              onTap: () => showRecapDrawer(
                context,
                period,
                maker: w.maker,
                hooks: calls.hooks,
                anchor: const Rect.fromLTWH(300, 200, 24, 24),
              ),
              child: const Text('Recap icon'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Recap icon'));
    await tester.pumpAndSettle();
    return calls;
  }

  Finder text(String it) => find.text(it);
  Finder key(String it) => find.byKey(ValueKey(it));
  Finder sentence(String part) => find.textContaining(part);

  testWidgets('quotes the cost and what goes in before anything is spent', (
    tester,
  ) async {
    final ai = ScriptedEngine([monthDigest, monthAnswer]);
    await start(tester, engine: ai);
    await open(tester, w.month);

    expect(text('November recap'), findsOneWidget);
    expect(text('This month so far · 1 to 30\u00A0November'), findsOneWidget);
    for (final label in ['November', '2026']) {
      expect(text(label), findsOneWidget);
    }
    expect(find.textContaining('Today'), findsNothing);
    expect(find.textContaining('Week'), findsNothing);
    expect(text('Notes'), findsOneWidget);
    expect(text('10'), findsOneWidget);
    expect(
      text(
        'Hidden notes are never used. The month isn’t over, so you can '
        'make it again later.',
      ),
      findsOneWidget,
    );
    expect(text('Uses 2 Kapy AI credits'), findsOneWidget);
    expect(text('412 of 500 left'), findsOneWidget);
    expect(
      sentence(
        'sends the notes, tasks and voice notes from this month through '
        'Kapy cloud',
      ),
      findsOneWidget,
    );
    expect(text('Ask Kapy AI about this month'), findsOneWidget);
    expect(sentence('each answer uses 1 credit'), findsOneWidget);
    expect(ai.asked, isEmpty);

    await tester.tap(text('Create recap'));
    await tester.pumpAndSettle();
    expect(ai.paid, 2);
    expect(text('Ready to watch'), findsOneWidget);
  });

  testWidgets('Create recap is 52 tall and Ask Kapy AI 50, both stadiums', (
    tester,
  ) async {
    await start(tester, engine: ScriptedEngine([monthDigest, monthAnswer]));
    await open(tester, w.month);
    final create = find.byKey(const ValueKey('recap-create'));
    final ask = find.byKey(const ValueKey('recap-ask'));
    expect(tester.getSize(create).height, 52);
    expect(tester.getSize(ask).height, 50);
    for (final button in [create, ask]) {
      final style = tester
          .widget<TextButton>(
            find.descendant(of: button, matching: find.byType(TextButton)),
          )
          .style!;
      expect(style.shape!.resolve({}), isA<StadiumBorder>());
    }
  });

  testWidgets('the period switch quotes each period', (tester) async {
    await start(tester, fullYear: true);
    await open(tester, w.month);
    await tester.tap(text('2026'));
    await tester.pumpAndSettle();
    expect(text('2026 recap'), findsOneWidget);
    expect(text('Uses 3 Kapy AI credits'), findsOneWidget);
    expect(
      text('This year so far · 1\u00A0January to 31\u00A0December'),
      findsOneWidget,
    );
    await tester.tap(text('November'));
    await tester.pumpAndSettle();
    expect(text('November recap'), findsOneWidget);
    expect(text('Uses 2 Kapy AI credits'), findsOneWidget);
  });

  testWidgets('the switch is only a month and a year', (tester) async {
    await start(tester);
    await open(tester, w.month);
    expect(key('recap-period-month'), findsOneWidget);
    expect(key('recap-period-year'), findsOneWidget);
    expect(key('recap-period-day'), findsNothing);
    expect(key('recap-period-week'), findsNothing);
  });

  testWidgets('‹ › step the chosen period, no further than the first note '
      'and the period still going', (tester) async {
    await start(tester, fullYear: true);
    await open(tester, w.month);
    bool live(String it) => tester.widget<InkResponse>(key(it)).onTap != null;
    expect(live('recap-step-previous'), isTrue);
    expect(live('recap-step-next'), isFalse, reason: 'November is going');
    expect(find.bySemanticsLabel('Previous month'), findsOneWidget);
    expect(find.bySemanticsLabel('Next month'), findsOneWidget);

    await tester.tap(key('recap-step-previous'));
    await tester.pumpAndSettle();
    expect(text('October'), findsNWidgets(2));
    expect(live('recap-step-next'), isTrue);

    await tester.tap(key('recap-step-next'));
    await tester.pumpAndSettle();
    expect(text('November recap'), findsOneWidget);
    await tester.tap(text('2026'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Previous year'), findsOneWidget);
    expect(live('recap-step-previous'), isFalse, reason: 'March is the first');
    expect(live('recap-step-next'), isFalse);
  });

  testWidgets('a screen reader can press the step buttons', (tester) async {
    await start(tester);
    await open(tester, periodOf(DateTime(2026, 10, 16), RecapKind.month));
    expect(
      tester.getSemantics(find.bySemanticsLabel('Next month')),
      isSemantics(isButton: true, hasTapAction: true),
    );
    tester.semantics.tap(find.semantics.byLabel('Next month'));
    await tester.pumpAndSettle();
    expect(text('November recap'), findsOneWidget);
  });

  testWidgets('a long span keeps each day with its month', (tester) async {
    await start(tester);
    expect(
      recapSpan(
        periodOf(DateTime(2026, 12, 2), RecapKind.year),
        today: DateTime(2026, 12, 2),
      ),
      'This year so far · 1\u00A0January to 31\u00A0December',
    );
    expect(
      recapSpan(
        periodOf(DateTime(2026, 10, 2), RecapKind.month),
        today: DateTime(2026, 12, 2),
      ),
      '1 to 31\u00A0October',
    );
  });

  testWidgets('making it shows its parts, keeps going closed, and stops', (
    tester,
  ) async {
    final ai = GatedEngine();
    await start(tester, engine: ai);
    await open(tester, w.month);
    await tester.tap(text('Create recap'));
    await tester.pump();

    expect(text('Making your recap'), findsOneWidget);
    expect(text('Part 1 of 2'), findsOneWidget);
    expect(sentence('Reading 10 notes'), findsOneWidget);
    ai.reply('A digest.');
    await tester.pump();
    expect(text('Part 2 of 2'), findsOneWidget);

    await tester.tap(key('recap-drawer-close'));
    await tester.pumpAndSettle();
    expect(key('recap-drawer'), findsNothing);
    expect(w.maker.progressOf(w.month), (made: 1, parts: 2));

    await tester.tap(text('Recap icon'));
    await tester.pumpAndSettle();
    await tester.tap(text('Stop'));
    await tester.pump();
    expect(text('Stopping…'), findsOneWidget);
    ai.reply('TITLE: Your month');
    await tester.pumpAndSettle();
    expect(w.maker.hasRecap(w.month), isTrue);
  });

  testWidgets('Stop before the last part goes back to Create, for less', (
    tester,
  ) async {
    final ai = GatedEngine();
    await start(tester, engine: ai);
    await open(tester, w.month);
    await tester.tap(text('Create recap'));
    await tester.pump();
    await tester.tap(text('Stop'));
    ai.reply('A digest.');
    await tester.pumpAndSettle();
    expect(text('Uses 1 Kapy AI credit'), findsOneWidget);
    expect(text('Create recap'), findsOneWidget);
  });

  testWidgets('made: Watch is free, and again quotes its cost', (tester) async {
    await start(tester);
    await tester.runAsync(() => w.make(w.month));
    w.world.store.updateBody('a', 'Alpha plan\nShipped');
    final calls = await open(tester, w.month);

    expect(text('Ready to watch'), findsOneWidget);
    expect(sentence('It opens free, as often as you like.'), findsOneWidget);
    expect(text('Make it again · 2 credits'), findsOneWidget);
    expect(sentence('changed since then'), findsOneWidget);
    expect(text('Ask Kapy AI about this month'), findsOneWidget);

    await tester.tap(text('Watch recap'));
    await tester.pumpAndSettle();
    expect(key('recap-drawer'), findsNothing);
    expect(find.byType(RecapStoryView), findsOneWidget);
    expect(calls.asked, isEmpty);
  });

  testWidgets('a recap made and watched is a good moment for the store '
      'rating, twice', (tester) async {
    await start(tester);
    await tester.runAsync(() => w.make(w.month));
    final rating = ToldRating();
    await open(tester, w.month, rating: rating);
    expect(rating.told, ['recap']);

    await tester.tap(text('Watch recap'));
    await tester.pumpAndSettle();
    expect(rating.told, ['recap', 'recap']);
  });

  testWidgets('a drawer with no recap yet is no good moment', (tester) async {
    await start(tester);
    final rating = ToldRating();
    await open(tester, w.month, rating: rating);
    expect(text('Create recap'), findsOneWidget);
    expect(rating.told, isEmpty);
  });

  testWidgets('too little: a small drawer where Ask is the only action', (
    tester,
  ) async {
    await start(tester);
    final october = periodOf(DateTime(2026, 10, 16), RecapKind.month);
    final calls = await open(tester, october);

    expect(text('October'), findsNWidgets(2));
    expect(text('Too little for a recap'), findsOneWidget);
    expect(sentence('A month recap needs at least 10 notes'), findsOneWidget);
    expect(sentence('October has nothing yet'), findsOneWidget);
    expect(text('Create recap'), findsNothing);
    expect(text('Each answer uses 1 credit · 412 of 500 left'), findsOneWidget);

    await tester.tap(text('Ask Kapy AI about October'));
    await tester.pumpAndSettle();
    expect(calls.asked, [october]);
    expect(key('recap-drawer'), findsNothing);
  });

  testWidgets('not enough credits offers what Kapy AI’s card does', (
    tester,
  ) async {
    await start(tester, left: 0);
    w.ai.trial = true;
    final rating = ToldRating();
    final calls = await open(tester, w.month, rating: rating);

    expect(text('Not enough credits for this one'), findsOneWidget);
    expect(
      sentence(
        'A month recap uses 2 credits, and you have 0 credits left until 1 Dec.',
      ),
      findsOneWidget,
    );
    expect(text('Sign in'), findsNothing);
    expect(text('Create recap'), findsNothing);
    expect(rating.told, ['hold']);
    await tester.tap(text('Upgrade'));
    await tester.pumpAndSettle();
    expect(calls.went, ['upgrade']);
  });

  testWidgets('one credit short says credit in the singular', (tester) async {
    await start(tester, left: 1);
    await open(tester, w.month);

    expect(text('Not enough credits for this one'), findsOneWidget);
    expect(
      sentence(
        'A month recap uses 2 credits, and you have 1 credit left until 1 Dec.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('signed out on Free: Sign in, Upgrade and own account', (
    tester,
  ) async {
    await start(tester);
    w.ai.held = const KapyCloudLocked(signIn: true, upgrade: true);
    final calls = await open(tester, w.month);

    expect(text('Kapy AI Cloud is part of Pro'), findsOneWidget);
    expect(text('Sign in'), findsOneWidget);
    expect(text('Upgrade'), findsOneWidget);
    await tester.tap(text('Use your own account'));
    await tester.pumpAndSettle();
    expect(calls.went, ['accounts']);
  });

  // KAP-988.
  testWidgets('signed out, it says what a new account starts with, under '
      'the notice', (tester) async {
    await start(tester);
    w.ai
      ..held = const KapyCloudLocked(signIn: true, upgrade: true)
      ..trialOffer = 14;
    await open(tester, w.month);

    expect(
      text('New accounts get 14 days of Pro free, no card needed.'),
      findsOneWidget,
    );
    expect(
      tester.getRect(key('recap-trial-offer')).bottom,
      lessThan(tester.getRect(key('recap-sign-in')).top),
    );
  });

  testWidgets('no new account\'s days of Pro once signed in, or before '
      'plans apply', (tester) async {
    await start(tester);
    for (final (held, days) in [
      (const KapyCloudLocked(signIn: false, upgrade: true), 14),
      (const KapyCloudLocked(signIn: true, upgrade: false), 14),
      (const KapyCloudLocked(signIn: true, upgrade: true), null),
    ]) {
      w.ai
        ..held = held
        ..trialOffer = days;
      await open(tester, w.month);
      expect(key('recap-trial-offer'), findsNothing, reason: '$held $days');
    }
  });

  for (final desktop in [false, true]) {
    testWidgets('golden: signed out, with a new account\'s days of Pro, on '
        'a ${desktop ? 'computer' : 'phone'}', (tester) async {
      await start(tester);
      w.ai
        ..held = const KapyCloudLocked(signIn: true, upgrade: true)
        ..trialOffer = 14;
      // Never offered on an iPhone, so the phone is an Android one.
      await open(tester, w.month, desktop: desktop, android: !desktop);
      await expectLater(
        key('recap-drawer'),
        matchesGoldenFile(
          'goldens/recap_drawer_trial_offer_${desktop ? 'desktop' : 'android'}'
          '_dark.png',
        ),
      );
    });
  }

  testWidgets('offline: nothing was used, and Try again', (tester) async {
    final ai = ScriptedEngine([
      const AnswerOffline(),
      monthDigest,
      monthAnswer,
    ]);
    await start(tester, engine: ai);
    final rating = ToldRating();
    await open(tester, w.month, rating: rating);
    await tester.tap(text('Create recap'));
    await tester.pumpAndSettle();

    expect(text('You’re offline'), findsOneWidget);
    expect(rating.told, ['hold']);
    expect(sentence('Nothing was used.'), findsOneWidget);
    await tester.tap(text('Try again'));
    await tester.pumpAndSettle();
    expect(text('Ready to watch'), findsOneWidget);
    expect(ai.paid, 2);
  });

  testWidgets('an error keeps its parts, and Try again quotes what is left', (
    tester,
  ) async {
    final ai = GatedEngine();
    await start(tester, engine: ai);
    await open(tester, w.month);
    await tester.tap(text('Create recap'));
    await tester.pump();
    ai.reply('A digest.');
    await tester.pump();
    ai.fail(const AnswerFailed('Busy.'));
    await tester.pumpAndSettle();

    expect(text('Couldn’t finish the recap'), findsOneWidget);
    expect(sentence('Part 2 of 2 couldn’t be made.'), findsOneWidget);
    expect(sentence('Try again only makes what’s left'), findsOneWidget);
    w.ai.engine = ScriptedEngine(['TITLE: Your month']);
    await tester.tap(text('Try again · 1 credit'));
    await tester.pumpAndSettle();
    expect(text('Ready to watch'), findsOneWidget);
    expect(ai.paid, 1);
  });

  testWidgets('their own account: no credits, and its own consent line', (
    tester,
  ) async {
    await start(tester, left: null);
    w.ai.defaultModel = const KapyModel(
      kind: KapyModelKind.claudeCode,
      id: 's',
      label: 'Claude Sonnet',
    );
    await open(tester, w.month);
    expect(text('Uses your own account'), findsOneWidget);
    expect(
      sentence('through Claude Code. Hidden notes never leave.'),
      findsOneWidget,
    );
    expect(sentence('Kapy cloud'), findsNothing);
  });

  testWidgets('their own account signed out says so', (tester) async {
    await start(tester);
    w.ai.held = const KapyAccountError(
      account: KapyAccountKind.codex,
      model: KapyModel(kind: KapyModelKind.codex, id: 'g', label: 'G'),
    );
    await open(tester, w.month);
    expect(text('Codex is signed out'), findsOneWidget);
    expect(text('Open Settings'), findsOneWidget);
  });

  testWidgets('one recap at a time: another period waits', (tester) async {
    final ai = GatedEngine();
    await start(tester, engine: ai, fullYear: true);
    await open(tester, w.month);
    await tester.tap(text('Create recap'));
    await tester.pump();
    await tester.tap(text('2026'));
    await tester.pump();
    expect(
      text(
        'One recap is made at a time. The November recap is being made now.',
      ),
      findsOneWidget,
    );
    VoidCallback? create() => tester
        .widget<TextButton>(
          find.descendant(
            of: key('recap-create'),
            matching: find.byType(TextButton),
          ),
        )
        .onPressed;
    expect(create(), isNull);
    ai.reply(monthDigest);
    await tester.pump();
    ai.reply(monthAnswer);
    await tester.pumpAndSettle();
    expect(create(), isNotNull);
  });

  testWidgets('on a desktop it is a 372 px popover beside the icon', (
    tester,
  ) async {
    await start(tester);
    await open(tester, w.month, desktop: true);
    final box = tester.getRect(key('recap-drawer'));
    expect(box.width, recapPopoverWidth);
    expect(box.left, 332);
    expect(text('Ask Kapy AI'), findsOneWidget);
    expect(
      tester.getTopLeft(text('Ask Kapy AI')).dy,
      closeTo(tester.getTopLeft(text('Create recap')).dy, 1),
    );
    expect(text('This month so far · 1 to 30\u00A0November'), findsOneWidget);
  });

  testWidgets('on a desktop its buttons lift by their fill alone', (
    tester,
  ) async {
    await start(tester);
    await open(tester, w.month, desktop: true);
    for (final button in ['recap-ask', 'recap-create']) {
      final style = tester
          .widget<TextButton>(
            find.descendant(of: key(button), matching: find.byType(TextButton)),
          )
          .style!;
      expect(
        style.overlayColor!.resolve({WidgetState.hovered}),
        Colors.transparent,
        reason: button,
      );
    }
  });
}
