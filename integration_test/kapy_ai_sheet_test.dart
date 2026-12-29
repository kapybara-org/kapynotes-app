// Kapy AI as a sheet over a note (M10) on a real phone or simulator: the
// whole app over notes kept in memory, with a Kapy AI that answers from the
// test and never from a model or the network.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/kapy_ai_sheet_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// Call with Arjun is opened from Notes, and its Ask pill's Sum it up pulls
// Kapy AI up as a sheet resting over the note (KAP-1000), with the note's
// header and title still in view. A question is typed and sent, the answer lands once the sheet says it
// is reading, and with the keyboard down the shot is taken dark, at 1× and 2×
// text, with the sheet back at its rest and the answer on screen. At 1×, a
// change follows: the note behind the sheet washed where Kapy AI wrote, and
// the change card under the answer. Each is a
// screenshot in build/screenshots, and a device shot where
// tool/ci/phone_screenshots.sh names the device.
//
// A draft (KAP-1068): its card in an answer opens it over everything, Chat
// goes back to the chat where it was, and so does the system's back, after
// which the sheet behaves as it always has.
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/ui/editor/change_wash.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';

import '../test/fake_kapy_ai.dart';
import '../test/support/store_updates.dart';
import 'keyboard_support.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'kapy-ai-sheet-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  final binding = offlineBinding();

  const question = 'What is left on this note?';
  const answer =
      'One task: send the deck this morning. The pricing page is due Friday.';

  for (final scale in [1.0, 2.0]) {
    testWidgets('a note with the sheet up and an answer at ${scale}x text', (
      tester,
    ) async {
      kapyAiAvailable = true;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final today = DateTime.now();
      final asked = DateTime(today.year, today.month, today.day, 9, 41);
      var clock = DateTime(today.year, today.month, today.day, 8, 55);
      final store = _MemoryStore();
      store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
      final notes = NotesStore(store, now: () => clock);
      final tags = TagStore(store);
      final prefs = LayoutPrefs(store)..load();
      prefs.appearance = AppearanceMode.dark;
      await notes.load();
      await tags.load();
      const body =
          'Call with Arjun\n'
          'Acme renewal, 40 seats from January\n'
          '☑ Share the new seat count\n'
          '☐ Send the deck this morning\n'
          'Pricing page due Friday';
      final call = notes.create(body: body);
      for (final name in ['Work', 'Acme']) {
        tags.addTag(call.id, tags.create(name)!.id);
      }
      clock = asked;

      final ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
      KapyChat chat(List<KapyMessage> messages) => KapyChat(
        id: 'm10',
        title: question,
        createdAt: asked,
        updatedAt: asked,
        model: KapyModel.cloud,
        messages: messages,
      );
      final questionMessage = KapyMessage(
        id: 'q',
        role: KapyRole.user,
        text: question,
        at: asked,
      );

      await tester.pumpWidget(
        KapyNotesApp(
          store: store,
          storeUpdates: quietStoreUpdates(store),
          notes: notes,
          rates: offlineRates(store),
          prefs: prefs,
          shortcuts: ShortcutPrefs(store)..load(),
          tags: tags,
          kapyAi: ai,
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 1));

      /// Pumps frames until [ready], and fails naming [what] if it never is.
      Future<void> until(bool Function() ready, String what) async {
        for (var i = 0; i < 100 && !ready(); i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(ready(), isTrue, reason: 'waited 10 s for $what');
        await tester.pumpAndSettle();
      }

      final back = find.byKey(const ValueKey('note-back'));
      if (back.evaluate().isNotEmpty) {
        await tester.tap(back);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.widgetWithText(NoteRow, 'Call with Arjun'));
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await settleKeyboard(tester, up: false);
      final pill = find.byKey(const ValueKey('kapy-note-pill-ask'));
      await until(() => pill.evaluate().isNotEmpty, 'the note’s Ask pill');

      // The sheet's route cancels the press it opens under, and the live
      // binding hands that cancel to its finder printer unless device pointer
      // events reach the app.
      binding.shouldPropagateDevicePointerEvents = true;
      addTearDown(() => binding.shouldPropagateDevicePointerEvents = false);
      await tester.tap(pill);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sum it up'));
      final panel = find.byKey(const ValueKey('kapy-ai-panel'));
      await until(() => panel.evaluate().isNotEmpty, 'the Kapy AI sheet');
      binding.shouldPropagateDevicePointerEvents = false;
      ai.set(answering: false);
      await tester.pumpAndSettle();
      // Nothing tags the note any more (KAPY-325): the question asked from
      // its pill goes out with it as the open note.
      expect(
        ai.calls,
        contains('ask:Sum it up:${call.id}'),
        reason: 'the sheet asks about the note it was opened from',
      );
      final sheet = find.byKey(const ValueKey('kapy-ai-sheet'));
      final rest =
          tester.view.physicalSize.height /
          tester.view.devicePixelRatio *
          (1 - kapyAiSheetRest);
      bool resting() => (tester.getRect(sheet).top - rest).abs() < 1;
      final field = find.byKey(const ValueKey('kapy-ai-field'));
      // The note asked for the keyboard as it opened and the sheet put it
      // away, which can be halfway in (KAP-359), so the rest is checked once
      // the keyboard has settled. The same race is then made likely: the
      // keyboard is asked for and put away as soon as it starts to come up.
      await settleKeyboard(tester, up: false);
      expect(resting(), isTrue, reason: 'the sheet rests over the note');
      await tester.tap(field);
      for (var i = 0; i < 100 && tester.view.viewInsets.bottom == 0; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      FocusManager.instance.primaryFocus?.unfocus();
      await settleKeyboard(tester, up: false);
      expect(
        resting(),
        isTrue,
        reason: 'the sheet rests over the note with the keyboard put away',
      );

      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.enterText(field, question);
      await tester.pumpAndSettle();
      if (scale == 1.0) {
        // The keyboard's round corners show what is behind them, which is
        // the sheet's own colour carried on to the foot of the screen. It
        // is plainest in light, with the light keyboard a light page asks
        // for as it comes up.
        prefs.appearance = AppearanceMode.light;
        FocusManager.instance.primaryFocus?.unfocus();
        await settleKeyboard(tester, up: false);
        await tester.tap(field);
        await settleKeyboard(tester, up: true);
        final keyboardTop =
            (tester.view.physicalSize.height - tester.view.viewInsets.bottom) /
            tester.view.devicePixelRatio;
        expect(tester.getRect(sheet).bottom, closeTo(keyboardTop, 0.5));
        await screenshot('kapy-ai-sheet-keyboard-light', device: true);
        prefs.appearance = AppearanceMode.dark;
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('kapy-ai-send')));
      await tester.pumpAndSettle();
      expect(ai.calls.last, 'ask:$question:${call.id}');

      ai.set(current: chat([questionMessage]));
      final thinking = find.byKey(const ValueKey('kapy-ai-thinking'));
      await until(() => thinking.evaluate().isNotEmpty, 'Reading your notes…');

      ai.set(
        current: chat([
          questionMessage,
          KapyMessage(
            id: 'a',
            role: KapyRole.assistant,
            text: answer,
            at: asked,
            model: KapyModel.cloud,
          ),
        ]),
        answering: false,
      );
      final answerText = find.textContaining(answer, findRichText: true);
      await until(
        () => answerText.evaluate().isNotEmpty && thinking.evaluate().isEmpty,
        'the answer',
      );

      FocusManager.instance.primaryFocus?.unfocus();
      await settleKeyboard(tester, up: false);
      await until(resting, 'the sheet to rest over the note');

      expect(answerText, findsOneWidget);
      final over = tester.getRect(sheet);
      final shown = tester.getRect(answerText);
      final composer = tester.getRect(field);
      expect(
        shown.top >= over.top && shown.bottom <= composer.top,
        isTrue,
        reason:
            'the answer $shown is on screen, inside $over and above $composer',
      );
      expect(
        tester.getRect(find.byType(NoteField)).top,
        lessThan(over.top),
        reason: 'the note stays in view above the sheet',
      );
      expect(find.textContaining(question), findsOneWidget);
      expect(tester.takeException(), isNull);
      await screenshot(
        'kapy-ai-sheet-${scale.toInt()}x-answer-dark',
        device: true,
      );
      if (scale != 1.0) return;

      // A change made from the sheet: the note behind it is washed where
      // Kapy AI wrote, and the card under the answer says what it did.
      const asks = 'Make the pricing page a task';
      const changed =
          'Call with Arjun\n'
          'Acme renewal, 40 seats from January\n'
          '☑ Share the new seat count\n'
          '☐ Send the deck this morning\n'
          '☐ Pricing page due Friday';
      notes.updateBody(call.id, changed);
      ai.undoable.add('a2');
      ai.set(
        current: chat([
          questionMessage,
          KapyMessage(
            id: 'a',
            role: KapyRole.assistant,
            text: answer,
            at: asked,
            model: KapyModel.cloud,
          ),
          KapyMessage(id: 'q2', role: KapyRole.user, text: asks, at: asked),
          KapyMessage(
            id: 'a2',
            role: KapyRole.assistant,
            text: 'The pricing page line is a task now.',
            at: asked,
            model: KapyModel.cloud,
            act: KapyAct(
              status: KapyActStatus.applied,
              changed: 1,
              tasks: 1,
              noteId: call.id,
              lines: const [
                (added: false, text: 'Pricing page due Friday'),
                (added: true, text: 'Pricing page due Friday'),
              ],
            ),
          ),
        ]),
      );
      ChangeWash.show(call.id, changed, [
        TextRange(start: changed.lastIndexOf('☐'), end: changed.length),
      ]);
      final card = find.byKey(const ValueKey('kapy-ai-change'));
      for (var i = 0; i < 30 && card.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(card, findsOneWidget);
      expect(find.text('Turned 1 line into tasks'), findsOneWidget);
      expect(resting(), isTrue, reason: 'the sheet stays at its rest');
      await tester.pump(const Duration(milliseconds: 300));
      final washed = tester
          .state<NoteFieldState>(find.byType(NoteField))
          .caretRectAt(TextPosition(offset: changed.length))!
          .shift(tester.getTopLeft(find.byType(NoteField)));
      expect(
        washed.bottom,
        lessThan(tester.getRect(sheet).top),
        reason: 'the changed line shows above the sheet',
      );
      await screenshot('kapy-ai-sheet-1x-change-dark', device: true);
    });
  }
  testWidgets('a draft opens from its card over everything, and goes back', (
    tester,
  ) async {
    kapyAiAvailable = true;
    final today = DateTime.now();
    final asked = DateTime(today.year, today.month, today.day, 10, 14);
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store, now: () => asked);
    final tags = TagStore(store);
    final prefs = LayoutPrefs(store)..load();
    await notes.load();
    await tags.load();
    notes.create(body: 'Sintra ideas\nSkip Monserrate if it rains\nPena early');
    final ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        storeUpdates: quietStoreUpdates(store),
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        tags: tags,
        kapyAi: ai,
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));

    Future<void> until(bool Function() ready, String what) async {
      for (var i = 0; i < 100 && !ready(); i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(ready(), isTrue, reason: 'waited 10 s for $what');
      await tester.pumpAndSettle();
    }

    final back = find.byKey(const ValueKey('note-back'));
    if (back.evaluate().isNotEmpty) {
      await tester.tap(back);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.widgetWithText(NoteRow, 'Sintra ideas'));
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await settleKeyboard(tester, up: false);
    final pill = find.byKey(const ValueKey('kapy-note-pill-ask'));
    await until(() => pill.evaluate().isNotEmpty, 'the note’s Ask pill');
    binding.shouldPropagateDevicePointerEvents = true;
    addTearDown(() => binding.shouldPropagateDevicePointerEvents = false);
    await tester.tap(pill);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sum it up'));
    final sheet = find.byKey(const ValueKey('kapy-ai-sheet'));
    await until(() => sheet.evaluate().isNotEmpty, 'the Kapy AI sheet');
    binding.shouldPropagateDevicePointerEvents = false;

    const plan =
        'Here’s Saturday, with Pena first:\n\n'
        ':::page Sintra, Saturday {#s4t1}\n'
        '- [ ] Train from Rossio at 9:11 AM\n'
        '- [ ] Pena Palace, from 10:15 AM\n'
        '- [ ] Moorish Castle on the walk down\n'
        '- [ ] Lunch in the old town\n'
        '- [ ] Monserrate, only if it is dry\n'
        '- [ ] Train back by 6 PM\n'
        ':::';
    ai.set(
      answering: false,
      current: KapyChat(
        id: 'sintra',
        title: 'Sintra',
        createdAt: asked,
        updatedAt: asked,
        model: KapyModel.cloud,
        messages: [
          KapyMessage(
            id: 'q',
            role: KapyRole.user,
            text: 'Make that into a plan for the day.',
            at: asked,
          ),
          KapyMessage(
            id: 'a',
            role: KapyRole.assistant,
            text: plan,
            at: asked,
            model: KapyModel.cloud,
          ),
        ],
      ),
    );
    final card = find.byKey(const ValueKey('kapy-ai-draft-card-s4t1'));
    await until(() => card.evaluate().isNotEmpty, 'the draft’s card');
    FocusManager.instance.primaryFocus?.unfocus();
    await settleKeyboard(tester, up: false);
    await Scrollable.ensureVisible(tester.element(card), alignment: 0.5);
    await tester.pumpAndSettle();
    final cardAt = tester.getRect(card);

    final screen = find.byKey(const ValueKey('kapy-ai-draft-screen'));
    await tester.tap(card);
    await until(() => screen.evaluate().isNotEmpty, 'the draft');
    expect(find.text('Sintra, Saturday'), findsOneWidget);
    expect(find.text('Version 1 of 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await screenshot('kapy-ai-phone-draft', device: true);

    await tester.tap(find.byKey(const ValueKey('kapy-ai-draft-back')));
    await until(() => screen.evaluate().isEmpty, 'the chat again');
    expect(sheet, findsOneWidget);
    expect(tester.getRect(card), cardAt, reason: 'the chat where it was');

    // The system's back, Android's button or an iPhone's swipe, closes the
    // draft first, and then the sheet as it always has.
    await tester.tap(card);
    await until(() => screen.evaluate().isNotEmpty, 'the draft again');
    await tester.binding.handlePopRoute();
    await until(() => screen.evaluate().isEmpty, 'the chat after back');
    expect(sheet, findsOneWidget);
    await tester.binding.handlePopRoute();
    await until(() => sheet.evaluate().isEmpty, 'the note after back');
    expect(find.byType(NoteField), findsOneWidget);
  });
}
