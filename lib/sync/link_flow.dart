import 'package:flutter/foundation.dart';

/// The UI's side of linking a device (Settings › Link a device, and
/// onboarding's "With your other device"). The protocol behind it lives in
/// link.dart; screens only read these views and call these methods.

/// The code a device shows: the square code's text and the typed code.
@immutable
class LinkCode {
  const LinkCode({
    required this.url,
    required this.typed,
    required this.issuedAt,
    required this.expiresAt,
  });

  /// `https://kapynotes.com/link#1.<linkId>.<secret>`, drawn as the square code.
  final String url;

  /// Twelve characters in groups of four, "K7QM 2XD9 T4RB".
  final String typed;
  final DateTime issuedAt;
  final DateTime expiresAt;
}

/// The other device, as the approval and the progress name it.
@immutable
class LinkPeer {
  const LinkPeer({required this.name, required this.platform});

  /// Self-reported, "Sam’s iPhone".
  final String name;

  /// Read by the server from the user agent: iPhone, Android phone, Mac,
  /// Windows PC, Linux computer. Wins over the name when they disagree.
  final String platform;
}

/// Why a link stopped. Each maps to one title, one line and one action (§6).
enum LinkFailure {
  /// The code ran out after its automatic refreshes.
  ranOut,

  /// The signed-in device didn't answer the prompt in time.
  noAnswer,
  declined,

  /// Approved, but the new device never collected in time.
  notCollected,
  offline,

  /// A MAC that didn't check, or a key that didn't open the account.
  didntMatch,
  twoDevices,

  /// Encryption was reset elsewhere mid-link.
  lockChanged,

  /// A typed code the server doesn't know.
  wrongCode,

  /// Five wrong typed codes: try again in [LinkView.retryAfter].
  tooManyTries,
  tooManyToday,

  /// The device isn't ready (locked or keys changed) and can't approve.
  notReady,
  other,
}

/// How this device met the code, for the words of the prompt: it scanned
/// or typed the other device's code, or it showed its own and the other
/// device scanned or typed it.
enum LinkVia { scanned, typed, theyScanned, theyTyped }

/// The progress steps on the new device. [settings] is present only when the
/// grant carried settings.
enum LinkStep { signingIn, unlocking, notes, settings }

enum LinkPhase {
  idle,

  /// Making a code, or checking a code that was read (Argon2id for a typed
  /// one: "Checking the code…").
  working,

  /// A code is on screen and nothing has read it yet.
  showing,

  /// The other device read the code; waiting for its yes (new device) or
  /// waiting for this device's yes (signed-in device: see [LinkView.peer]).
  claimed,

  /// Signed-in device: asking "Link Sam’s iPhone?".
  asking,

  /// Signed-in device: sent, waiting for the new device to collect.
  sent,

  /// New device: running the progress steps.
  progressing,

  /// New device: All set. Signed-in device: "Sent. Finish on …".
  done,
  failed,
}

@immutable
class LinkView {
  const LinkView({
    this.phase = LinkPhase.idle,
    this.code,
    this.peer,
    this.failure,
    this.retryAfter,
    this.step,
    this.steps = const [],
    this.notesProgress,
    this.unreachable = false,
    this.via,
  });

  final LinkPhase phase;
  final LinkCode? code;
  final LinkPeer? peer;
  final LinkFailure? failure;
  final Duration? retryAfter;

  /// The step in progress, and the steps this link runs, in order.
  final LinkStep? step;
  final List<LinkStep> steps;

  /// 0–1 while bringing notes; null when unknown.
  final double? notesProgress;

  /// Waiting, but the other side hasn't been heard from for a while: "Can't
  /// reach it yet. Is it online with Kapy Notes open?"
  final bool unreachable;

  /// Set once the code has been read. Null on a new device that showed its
  /// own code, which can't know how the other device read it.
  final LinkVia? via;
}

/// The new, signed-out device.
abstract class JoiningLink implements ValueListenable<LinkView> {
  /// Show a code (new computer, or a phone's "Show a code"). Refreshes itself
  /// while [visible], up to five codes in a row, then fails with ranOut.
  Future<void> show();

  /// Read the signed-in computer's square code (new phone's scanner).
  /// Returns false when the text isn't a Kapy Notes link code, so the scanner
  /// keeps scanning.
  Future<bool> readScanned(String text);

  /// Type the signed-in computer's typed code (phone with its camera off).
  Future<void> readTyped(String typed);

  /// Whether the screen showing the code is in front. A hidden screen stops
  /// refreshing codes.
  set visible(bool value);

  /// Back, or leaving the screen: voids a live link so nothing is left open.
  Future<void> cancel();
}

/// The signed-in, ready device.
abstract class ApprovingLink implements ValueListenable<LinkView> {
  /// Show this device's own code (signed-in computer).
  Future<void> offer();
  set visible(bool value);

  /// Read a new device's square code (phone scanner). False when the text
  /// isn't a Kapy Notes link code.
  Future<bool> readScanned(String text);

  /// Read a new device's typed code ("Type a code instead").
  Future<void> readTyped(String typed);

  /// After the system unlock (Face ID, Touch ID, Windows Hello, device code)
  /// has passed in the UI. [copySettings] is the "Copied once" choice.
  Future<void> approve({required bool copySettings});
  Future<void> decline();
  Future<void> cancel();
}

/// Where screens get a link from. [Account.links] holds it.
abstract class LinkFlows {
  /// For a signed-out device, from onboarding or signed-out Account.
  JoiningLink joining();

  /// For a ready device, from Settings › Link a device.
  ApprovingLink approving();
}
