import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:kapy_notes/sync/link_flow.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';

/// The square code's text a scanner reads off a Kapy Notes device.
const fakeLinkUrl =
    'https://kapynotes.com/link#1.AAECAwQFBgcICQoLDA0ODw.'
    'ICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj8';

/// The n-th code a fake shows: two minutes long, thirty seconds in.
LinkCode fakeLinkCode([int n = 1]) {
  final now = clock.now();
  return LinkCode(
    url: '$fakeLinkUrl$n',
    typed: n == 1 ? 'K7QM 2XD9 T4RB' : 'P3VX 8NWE Q2HC',
    issuedAt: now.subtract(const Duration(seconds: 30)),
    expiresAt: now.add(const Duration(seconds: 90)),
  );
}

const samsIphone = LinkPeer(name: 'Sam’s iPhone', platform: 'iPhone');
const samsMac = LinkPeer(name: 'Sam’s MacBook Air', platform: 'Mac');

/// The names as the screens show them: inside a direction isolate, because
/// each is whatever the other device says.
const samsIphoneShown = '\u2068Sam’s iPhone\u2069';
const samsMacShown = '\u2068Sam’s MacBook Air\u2069';

/// A new device's link that records what the screens asked of it, and whose
/// view a test sets to reach every state.
class FakeJoiningLink extends ValueNotifier<LinkView> implements JoiningLink {
  FakeJoiningLink() : super(const LinkView());

  final calls = <String>[];
  bool shown = false;
  int _codes = 0;

  @override
  Future<void> show() async {
    calls.add('show');
    value = LinkView(phase: LinkPhase.showing, code: fakeLinkCode(++_codes));
  }

  @override
  Future<bool> readScanned(String text) async {
    calls.add('scanned $text');
    if (!text.startsWith('https://kapynotes.com/link#')) return false;
    value = const LinkView(phase: LinkPhase.working);
    return true;
  }

  @override
  Future<void> readTyped(String typed) async => calls.add('typed $typed');

  @override
  set visible(bool value) => shown = value;

  @override
  Future<void> cancel() async => calls.add('cancel');
}

/// A signed-in device's link, recording the same way.
class FakeApprovingLink extends ValueNotifier<LinkView>
    implements ApprovingLink {
  FakeApprovingLink() : super(const LinkView());

  final calls = <String>[];
  bool shown = false;
  int _codes = 0;

  @override
  Future<void> offer() async {
    calls.add('offer');
    value = LinkView(phase: LinkPhase.showing, code: fakeLinkCode(++_codes));
  }

  @override
  Future<bool> readScanned(String text) async {
    calls.add('scanned $text');
    if (!text.startsWith('https://kapynotes.com/link#')) return false;
    value = const LinkView(phase: LinkPhase.working);
    return true;
  }

  @override
  Future<void> readTyped(String typed) async {
    calls.add('typed $typed');
    // Reading another device's code voids this device's own, as the real
    // link does.
    value = const LinkView(phase: LinkPhase.working);
  }

  @override
  set visible(bool value) => shown = value;

  @override
  Future<void> approve({required bool copySettings}) async {
    calls.add('approve copySettings=$copySettings');
    value = LinkView(phase: LinkPhase.sent, peer: value.peer);
  }

  @override
  Future<void> decline() async {
    calls.add('decline');
    value = LinkView(
      phase: LinkPhase.failed,
      failure: LinkFailure.declined,
      peer: value.peer,
    );
  }

  @override
  Future<void> cancel() async {
    calls.add('cancel');
    value = const LinkView();
  }
}

/// Hands out fakes, keeping each, so a test can drive the one on screen.
class FakeLinkFlows implements LinkFlows {
  final joins = <FakeJoiningLink>[];
  final approvals = <FakeApprovingLink>[];

  FakeJoiningLink get join => joins.last;
  FakeApprovingLink get approval => approvals.last;

  @override
  JoiningLink joining() {
    final link = FakeJoiningLink();
    joins.add(link);
    return link;
  }

  @override
  ApprovingLink approving() {
    final link = FakeApprovingLink();
    approvals.add(link);
    return link;
  }
}

/// Face ID, Touch ID or Windows Hello, answering as told.
class FakeUnlock implements DeviceAuthenticator {
  FakeUnlock([this.answer = DeviceAuthenticationResult.authenticated]);

  DeviceAuthenticationResult answer;
  int asked = 0;

  @override
  Future<DeviceAuthenticationResult> authenticate() async {
    asked++;
    return answer;
  }
}
