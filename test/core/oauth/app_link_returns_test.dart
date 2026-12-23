import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/deep_links.dart';
import 'package:kapy_notes/core/oauth/app_link_returns.dart';

AppLinkReturns _returns({Duration settle = const Duration(milliseconds: 20)}) =>
    AppLinkReturns(scheme: 'kapynotes', host: 'sign-in', settle: settle);

void main() {
  final state = 's' * 43;

  test('the answer with the waiting state ends the wait', () async {
    final returns = _returns();
    final waiting = returns.wait(state, const Duration(minutes: 5));
    expect(
      returns.offer(
        Uri.parse('kapynotes://sign-in?handoff=${'h' * 20}&state=$state'),
      ),
      isTrue,
    );
    expect(await waiting, {'handoff': 'h' * 20, 'state': state});
    expect(returns.waiting, isFalse);
  });

  test("another state's answer is taken but answers nothing", () async {
    final returns = _returns();
    final waiting = returns.wait(state, const Duration(minutes: 5));
    expect(
      returns.offer(Uri.parse('kapynotes://sign-in?handoff=x&state=other')),
      isTrue,
    );
    expect(returns.waiting, isTrue);
    returns.stop(state);
    expect(await waiting, isNull);
  });

  test('other links are not answers', () {
    final returns = _returns();
    expect(returns.offer(Uri.parse('kapynotes://join/abc')), isFalse);
    expect(
      returns.offer(Uri.parse('https://kapynotes.com/sign-in?state=x')),
      isFalse,
    );
  });

  test('coming back with nothing ends the wait once it settles', () async {
    final returns = _returns();
    final waiting = returns.wait(state, const Duration(minutes: 5));
    returns.resumed();
    expect(await waiting, isNull);
    expect(returns.timedOut(state), isFalse);
  });

  test('an answer just after coming back still counts', () async {
    final returns = _returns(settle: const Duration(seconds: 2));
    final waiting = returns.wait(state, const Duration(minutes: 5));
    returns.resumed();
    returns.offer(
      Uri.parse('kapynotes://sign-in?error=cancelled&state=$state'),
    );
    expect(await waiting, {'error': 'cancelled', 'state': state});
  });

  test('nothing at all in time is a timeout', () async {
    final returns = _returns();
    final waiting = returns.wait(state, const Duration(milliseconds: 20));
    expect(await waiting, isNull);
    expect(returns.timedOut(state), isTrue);
  });

  group('DeepLinks', () {
    test('hands a sign-in answer to the waiting sign-in only', () async {
      final links = StreamController<Uri>();
      final returns = _returns();
      final deepLinks = DeepLinks(links.stream, returns: returns);
      final waiting = returns.wait(state, const Duration(minutes: 5));

      deepLinks.offer(
        Uri.parse('kapynotes://sign-in?handoff=${'h' * 20}&state=$state'),
      );
      expect(await waiting, {'handoff': 'h' * 20, 'state': state});
      expect(deepLinks.pending, isNull);

      // One for no sign-in is dropped, never taken as a place to go.
      deepLinks.offer(Uri.parse('kapynotes://sign-in?handoff=x&state=late'));
      expect(deepLinks.pending, isNull);

      deepLinks.offer(Uri.parse('kapynotes://join/abcdefghijklmnop'));
      expect(deepLinks.pending, isNotNull);
      deepLinks.dispose();
      await links.close();
    });
  });
}
