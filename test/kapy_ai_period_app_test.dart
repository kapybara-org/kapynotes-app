import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/ui/home_page.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// openKapyAiForPeriod: Kapy AI about a period, opened from Home the way the
/// recap drawer's Ask Kapy AI opens it.

class _Store extends LocalStore {
  _Store() : super(fileName: 'kapy-ai-period-app-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const _windowMaterial = MethodChannel('kapynotes/window_material');
final _week = RecapPeriod.containing(
  DateTime(2026, 11, 17),
  RecapKind.week,
  firstWeekday: DateTime.sunday,
);

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  late _Store store;
  late NotesStore notes;
  late FakeKapyAi ai;
  late TagStore tags;

  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
    store = _Store()..data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    notes = NotesStore(store, now: () => DateTime(2026, 11, 17, 16, 40));
    ai = FakeKapyAi(pro: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_windowMaterial, (call) async => false);
  });
  tearDown(() {
    kapyAiAvailable = wasAvailable;
    ai.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    required Size size,
    required TargetPlatform platform,
    bool withTags = true,
  }) async {
    AppPlatform.debugTargetPlatformOverride = platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await notes.load();
    tags = TagStore(store);
    await tags.load();
    notes.create(body: 'Call with Arjun\nPricing page by Friday');
    notes.create(body: 'Launch checklist\n☐ Write release notes');
    final prefs = LayoutPrefs(store)..load();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        kapyAi: ai,
        tags: withTags ? tags : null,
        folders: FolderStore(store),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// A place under Home, as the row a drawer opens from is.
  BuildContext underHome(WidgetTester tester) => tester.element(
    find
        .descendant(of: find.byType(HomePage), matching: find.byType(Material))
        .first,
  );

  testWidgets('on a desktop it is the panel beside the page, about the week', (
    tester,
  ) async {
    await pump(
      tester,
      size: const Size(1500, 800),
      platform: TargetPlatform.macOS,
    );
    expect(openKapyAiForPeriod(underHome(tester), _week), isTrue);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kapy-ai-panel')), findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-ai-sheet')), findsNothing);
    expect(find.byKey(const ValueKey('kapy-ai-period-chip')), findsOneWidget);
    expect(find.text('Ask about this week'), findsOneWidget);
    expect(
      find.text(
        'Answers come only from your 2 notes from 15–21 Nov. Hidden notes '
        'are never used.',
      ),
      findsOneWidget,
      reason: 'Home reads the week as its recap would',
    );
    expect(ai.calls, contains('newChat'));
  });

  testWidgets('on a phone it is the ask box about the week, and its answer '
      'rises in the sheet over Home', (tester) async {
    await pump(
      tester,
      size: const Size(393, 852),
      platform: TargetPlatform.iOS,
    );
    expect(openKapyAiForPeriod(underHome(tester), _week), isTrue);
    await tester.pumpAndSettle();
    final box = find.byKey(const ValueKey('kapy-ask-box'));
    expect(box, findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-ai-sheet')), findsNothing);
    expect(
      find.descendant(
        of: box,
        matching: find.byKey(const ValueKey('kapy-ask-period')),
      ),
      findsOneWidget,
    );
    expect(find.text('Ask about this week'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('kapy-ask-field')),
      'What did I get done?',
    );
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect(box, findsNothing);
    expect(find.byKey(const ValueKey('kapy-ai-sheet')), findsOneWidget);
    expect(ai.calls, contains('askPeriod:What did I get done?:${_week.label}'));
    expect(
      find.byKey(const ValueKey('kapy-ai-period-chip')),
      findsOneWidget,
      reason: 'the sheet says what the answer is about',
    );
  });

  testWidgets("on a phone, today's period is named Today, and a past one "
      'by its label', (tester) async {
    await pump(
      tester,
      size: const Size(393, 852),
      platform: TargetPlatform.iOS,
    );
    RecapPeriod day(DateTime at) => RecapPeriod.containing(
      at,
      RecapKind.day,
      firstWeekday: DateTime.sunday,
    );
    expect(
      openKapyAiForPeriod(underHome(tester), day(DateTime(2026, 11, 17))),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(find.text('Ask about today'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    final monday = day(DateTime(2026, 11, 16));
    expect(openKapyAiForPeriod(underHome(tester), monday), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Ask about ${monday.label}'), findsOneWidget);
  });

  testWidgets('the third question comes once the week has a main topic', (
    tester,
  ) async {
    await pump(
      tester,
      size: const Size(1500, 800),
      platform: TargetPlatform.macOS,
    );
    expect(openKapyAiForPeriod(underHome(tester), _week), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('What did I get done this week?'), findsOneWidget);
    expect(find.text('What’s still open from this week?'), findsOneWidget);
    expect(
      find.textContaining('What did I decide about'),
      findsNothing,
      reason: 'no tag or folder on the week, so no main topic',
    );

    final call = notes.notes.firstWhere(
      (note) => note.title == 'Call with Arjun',
    );
    tags.setTags(call.id, [tags.create('Acme')!.id]);
    await tester.pumpAndSettle();
    expect(ai.calls, contains('periodsChanged'));
    expect(find.text('What did I decide about Acme?'), findsOneWidget);
    expect(find.text('What did I get done this week?'), findsOneWidget);
  });

  final field = find.byKey(const ValueKey('kapy-ai-field'));
  final chip = find.byKey(const ValueKey('kapy-ai-period-chip'));
  String typed(WidgetTester tester) =>
      tester.widget<TextField>(field).controller!.text;

  Future<void> openPanel(WidgetTester tester) async {
    await pump(
      tester,
      size: const Size(1500, 800),
      platform: TargetPlatform.macOS,
    );
    await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
    await tester.pumpAndSettle();
  }

  testWidgets('has a question of its own, while an unsent one waits with its '
      'chat', (tester) async {
    await openPanel(tester);
    final at = DateTime(2026, 11, 17, 12);
    final trip = KapyChat(
      id: 'trip',
      title: 'Trip',
      createdAt: at,
      updatedAt: at,
      model: KapyModel.cloud,
    );
    ai.set(chats: [trip], current: trip);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'And the hotel?');

    expect(openKapyAiForPeriod(underHome(tester), _week), isTrue);
    await tester.pumpAndSettle();
    expect(typed(tester), isEmpty);
    expect(chip, findsOneWidget);

    ai.openChat('trip');
    await tester.pumpAndSettle();
    expect(typed(tester), 'And the hotel?');
    expect(chip, findsNothing);
  });

  testWidgets('keeps a question already being written about the week', (
    tester,
  ) async {
    await openPanel(tester);
    expect(openKapyAiForPeriod(underHome(tester), _week), isTrue);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'What slipped?');

    expect(openKapyAiForPeriod(underHome(tester), _week), isTrue);
    await tester.pumpAndSettle();
    expect(typed(tester), 'What slipped?');
    expect(chip, findsOneWidget);
  });

  testWidgets('leaves an unsent new question for the next one', (tester) async {
    await openPanel(tester);
    await tester.enterText(field, 'Sort these');
    await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
    await tester.pumpAndSettle();

    expect(openKapyAiForPeriod(underHome(tester), _week), isTrue);
    await tester.pumpAndSettle();
    expect(typed(tester), isEmpty);
    expect(chip, findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('kapy-ai-new-chat')));
    await tester.pumpAndSettle();
    expect(typed(tester), 'Sort these');
    expect(chip, findsNothing);
  });

  testWidgets('on a phone, asked while Kapy answers, waits in the sheet '
      'about the week', (tester) async {
    await pump(
      tester,
      size: const Size(393, 852),
      platform: TargetPlatform.iOS,
    );
    ai.set(answering: true);
    expect(openKapyAiForPeriod(underHome(tester), _week), isTrue);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('kapy-ask-field')),
      'What slipped?',
    );
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect(typed(tester), 'What slipped?');
    expect(chip, findsOneWidget);
  });

  testWidgets('goes back to the chat about the same week', (tester) async {
    await pump(
      tester,
      size: const Size(1500, 800),
      platform: TargetPlatform.macOS,
    );
    final at = DateTime(2026, 11, 17, 12);
    final chat = KapyChat(
      id: 'week',
      title: 'Any news?',
      createdAt: at,
      updatedAt: at,
      model: KapyModel.cloud,
      scope: _week,
      messages: [
        KapyMessage(id: 'q', role: KapyRole.user, text: 'Any news?', at: at),
      ],
    );
    ai.set(chats: [chat], current: chat);
    expect(openKapyAiForPeriod(underHome(tester), _week), isTrue);
    await tester.pumpAndSettle();
    expect(ai.calls, isNot(contains('newChat')));
    expect(find.text('Any news?'), findsOneWidget);
  });

  testWidgets('opens nothing where the period cannot be read', (tester) async {
    await pump(
      tester,
      size: const Size(1500, 800),
      platform: TargetPlatform.macOS,
      withTags: false,
    );
    expect(openKapyAiForPeriod(underHome(tester), _week), isFalse);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kapy-ai-panel')), findsNothing);
  });

  testWidgets('opens nothing with Kapy AI off, or from outside Home', (
    tester,
  ) async {
    await pump(
      tester,
      size: const Size(1500, 800),
      platform: TargetPlatform.macOS,
    );
    expect(
      openKapyAiForPeriod(tester.element(find.byType(HomePage)), _week),
      isFalse,
    );
    ai.enabled = false;
    expect(openKapyAiForPeriod(underHome(tester), _week), isFalse);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kapy-ai-panel')), findsNothing);
  });

  testWidgets('Home lets go of the reader when it goes', (tester) async {
    await pump(
      tester,
      size: const Size(1500, 800),
      platform: TargetPlatform.macOS,
    );
    expect(ai.periods, isNotNull);
    await tester.pumpWidget(const SizedBox());
    expect(ai.periods, isNull);
  });
}
