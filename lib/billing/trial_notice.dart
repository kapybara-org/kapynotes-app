import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../data/local_store.dart';
import '../sync/account.dart';

/// Which of the two notices before a Pro trial ends.
enum TrialNoticeStage {
  /// Three or two days left, counted as Settings counts them.
  soon,

  /// The last day.
  lastDay,
}

/// What the notice says about the trial that ends: when, and the one thing
/// that changes then which this device can be sure of.
@immutable
class TrialEnding {
  const TrialEnding({
    required this.stage,
    required this.endsAt,
    required this.daysLeft,
    required this.signedIn,
    required this.ownNotes,
    required this.freeNoteLimit,
  });

  final TrialNoticeStage stage;
  final DateTime endsAt;

  /// Whole days left, counting today: 3, 2 or 1.
  final int daysLeft;

  /// Signed in it is the account's trial, and sync, sharing and Kapy AI
  /// Cloud stop with it. Signed out it is this device's own fortnight, and
  /// only the note limit does.
  final bool signedIn;

  /// The notes the limit will count once it applies, and the limit.
  final int ownNotes;
  final int freeNoteLimit;

  /// How many notes turn read-only when the trial ends.
  int get notesLocking => math.max(0, ownNotes - freeNoteLimit);

  @override
  bool operator ==(Object other) =>
      other is TrialEnding &&
      other.stage == stage &&
      other.endsAt == endsAt &&
      other.daysLeft == daysLeft &&
      other.signedIn == signedIn &&
      other.ownNotes == ownNotes &&
      other.freeNoteLimit == freeNoteLimit;

  @override
  int get hashCode =>
      Object.hash(stage, endsAt, daysLeft, signedIn, ownNotes, freeNoteLimit);
}

/// Tells somebody, twice, that their Pro trial is ending: about three days
/// before, and on its last day.
///
/// Each notice waits for a calm moment ([calm]: the app in front, nothing
/// being typed or recorded, nothing open over it, the notes list on screen),
/// then stays until it is closed, Pro is opened from it, or its day has
/// passed. Closing one is the end of it. What was closed is remembered on
/// this device only, against the moment the trial ends, so a different
/// account or a later trial starts afresh; it is not synced.
///
/// Never for anybody who owns Pro, and signed out only when this device's
/// own fortnight will actually lock notes: otherwise nothing changes for them
/// when it ends, and there is nothing to say.
class TrialNotice extends ChangeNotifier {
  TrialNotice({
    required Account account,
    required LocalStore store,
    required bool Function() calm,
    DateTime Function()? now,
    this.lookEvery = const Duration(seconds: 5),
  }) : _account = account,
       _store = store,
       _calm = calm,
       _now = now ?? DateTime.now {
    _account.addListener(_onAccount);
    _onAccount();
  }

  static const String _key = 'trialNotice.v1';

  final Account _account;
  final LocalStore _store;
  final bool Function() _calm;
  final DateTime Function() _now;

  /// How often a notice that is due looks for a calm moment, and how often
  /// one on screen checks that its day has not passed.
  final Duration lookEvery;

  Listenable? _sources;
  Timer? _look;
  TrialEnding? _showing;
  bool _disposed = false;

  /// The notice on screen, or null.
  TrialEnding? get showing => _showing;

  /// Whether a notice is waiting for the notes list to be on screen: for
  /// a dot on the button that shows it.
  bool get waiting => _showing == null && _due() != null;

  void _onAccount() {
    final next = Listenable.merge([
      _account.billing,
      _account.planTerms,
      _account.noteLimit,
    ]);
    _sources?.removeListener(_update);
    _sources = next..addListener(_update);
    _update();
  }

  /// The trial ending that a notice is due for, closed or not.
  TrialEnding? _ending() {
    final billing = _account.billing;
    final terms = _account.planTerms;
    final limit = _account.noteLimit;
    if (billing == null || terms == null || limit == null) return null;
    final now = _now();
    final signedIn = billing.isSignedIn;
    final DateTime? endsAt;
    if (signedIn) {
      final plan = billing.entitlements;
      endsAt = plan != null && !plan.isPro && billing.trialRunning
          ? plan.trialEndsAt
          : null;
    } else if (_account.state == AccountState.signedOut &&
        !billing.proOnThisDevice &&
        terms.enforced) {
      endsAt = terms.deviceTrialEndsAt;
    } else {
      endsAt = null;
    }
    if (endsAt == null || !endsAt.isAfter(now)) return null;
    final left = endsAt.difference(now);
    final days = (left.inMinutes / Duration.minutesPerDay).ceil().clamp(
      1,
      1 << 16,
    );
    final stage = switch (days) {
      1 => TrialNoticeStage.lastDay,
      2 || 3 => TrialNoticeStage.soon,
      _ => null,
    };
    if (stage == null) return null;
    final own = limit.ownCount;
    if (!signedIn && own <= terms.freeNoteLimit) return null;
    return TrialEnding(
      stage: stage,
      endsAt: endsAt,
      daysLeft: days,
      signedIn: signedIn,
      ownNotes: own,
      freeNoteLimit: terms.freeNoteLimit,
    );
  }

  TrialEnding? _due() {
    final ending = _ending();
    if (ending == null || _closed(ending)) return null;
    return ending;
  }

  void _update() {
    if (_disposed) return;
    final due = _due();
    final showing = _showing;
    TrialEnding? next;
    if (due != null && showing != null && showing.stage == due.stage) {
      next = due;
    } else if (due != null && _calm()) {
      next = due;
    }
    if (next != showing) {
      _showing = next;
      notifyListeners();
    }
    _arm(due != null);
  }

  void _arm(bool due) {
    if (!due) {
      _look?.cancel();
      _look = null;
      return;
    }
    _look ??= Timer.periodic(lookEvery, (_) => _update());
  }

  /// Something that [calm] reads has just changed, such as the notes list
  /// coming on screen: looks now rather than at the next tick.
  void look() => _update();

  /// The notice's ×, or its See Pro: either way it has been seen.
  void close() {
    final showing = _showing;
    if (showing == null) return;
    final closed = {..._closedStages(showing.endsAt), showing.stage.name};
    _store.putNow(_key, {
      'endsAt': showing.endsAt.millisecondsSinceEpoch,
      'closed': closed.toList()..sort(),
    });
    _showing = null;
    notifyListeners();
    _update();
  }

  bool _closed(TrialEnding ending) =>
      _closedStages(ending.endsAt).contains(ending.stage.name);

  Set<String> _closedStages(DateTime endsAt) {
    final raw = _store.read<Map<String, Object?>>(_key);
    if (raw == null || raw['endsAt'] != endsAt.millisecondsSinceEpoch) {
      return const {};
    }
    final closed = raw['closed'];
    return {
      if (closed is List)
        for (final stage in closed)
          if (stage is String) stage,
    };
  }

  @override
  void dispose() {
    _disposed = true;
    _look?.cancel();
    _sources?.removeListener(_update);
    _account.removeListener(_onAccount);
    super.dispose();
  }
}
