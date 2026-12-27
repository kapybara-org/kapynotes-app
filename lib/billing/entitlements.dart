import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../data/attachment_limits.dart';

/// What the server says this account may do.
///
/// The server is the only authority on it, and the app never works it out for
/// itself: storage and transcription are enforced there on the way in, and a
/// purchase made anywhere but this device would be invisible to anything the
/// store SDK here could say. So this is parsed, cached and rendered — never
/// computed.
class Entitlements {
  const Entitlements({
    required this.plan,
    required this.storageBytes,
    required this.storageUsedBytes,
    this.attachmentMaxBytes = freeAttachmentMaxBytes,
    required this.speechSecondsPerMonth,
    this.speechSecondsUsedThisMonth = 0,
    required this.speechCreditSeconds,
    this.summaryGenerationsPerMonth = 0,
    this.summaryGenerationsUsedThisMonth = 0,
    this.speechResetsAt,
    required this.sync,
    required this.sharing,
    this.noteLimit,
    this.trialEndsAt,
    this.talkCreditSeconds = 0,
    this.talkTime,
  });

  /// `free` or `pro`. Anything else a newer server invents reads as free,
  /// which is the answer that never unlocks something by mistake.
  final String plan;

  /// The plan's storage plus every pack bought, already summed.
  final int storageBytes;
  final int storageUsedBytes;

  /// Largest encrypted attachment the active plan accepts.
  final int attachmentMaxBytes;
  final int speechSecondsPerMonth;
  final int speechSecondsUsedThisMonth;

  /// Successful cloud summaries and rewrites used during this UTC month.
  final int summaryGenerationsPerMonth;
  final int summaryGenerationsUsedThisMonth;

  /// The first instant of the next UTC month, when metered usage resets.
  final DateTime? speechResetsAt;

  /// Bought minutes, spent only once a month's allowance is gone.
  final int speechCreditSeconds;

  /// Sent rather than derived from [plan]: until plans are enforced every
  /// account may sync and share, whatever it paid.
  final bool sync;
  final bool sharing;

  /// How many notes may be kept editable, or null for no limit. Past it the
  /// rest turn read-only; see `NoteLimit` for which.
  ///
  /// Sent for the same reason [sync] is: it is null for everybody until plans
  /// are enforced and for as long as Pro, or a trial of it, lasts. A server
  /// that predates it sends nothing, which reads as no limit.
  final int? noteLimit;

  /// When this account's Pro trial ends, or ended. Null where there is no
  /// trial to speak of: the account owns Pro, or plans are not enforced yet.
  ///
  /// While it is ahead, everything above already describes Pro. Once it has
  /// passed, this answer is stale — every field changes at that moment — and
  /// has to be asked for again rather than read.
  final DateTime? trialEndsAt;

  /// Talk time not yet spent: what came with Pro and what was bought, as one
  /// amount that never runs out by date. Zero from a server older than talk
  /// time for sale.
  final int talkCreditSeconds;

  /// The account's talk time, and whether it may buy more. Null while talk
  /// time is not on sale, and from a server that predates it: nothing offers
  /// it then.
  final TalkTime? talkTime;

  bool get isPro => plan == 'pro';

  static const int proSummaryGenerationsPerMonth = 1000;

  /// Trying Pro rather than owning it.
  bool trialRunningAt(DateTime now) =>
      !isPro && (trialEndsAt?.isAfter(now) ?? false);

  static Entitlements fromJson(Map<String, Object?> raw) {
    int count(String key) => switch (raw[key]) {
      final int value when value >= 0 => value,
      final double value when value >= 0 => value.round(),
      _ => 0,
    };
    final limit = raw['noteLimit'];
    final trial = raw['trialEndsAt'];
    final plan = raw['plan'] == 'pro' ? 'pro' : 'free';
    final talkTime = TalkTime.tryParse(raw['talkTime']);
    final summaryLimit = raw.containsKey('summaryGenerationsPerMonth')
        ? count('summaryGenerationsPerMonth')
        : plan == 'pro'
        ? proSummaryGenerationsPerMonth
        : 0;
    return Entitlements(
      plan: plan,
      storageBytes: count('storageBytes'),
      storageUsedBytes: count('storageUsedBytes'),
      attachmentMaxBytes: switch (count('attachmentMaxBytes')) {
        final value when value > 0 => value,
        _ => freeAttachmentMaxBytes,
      },
      speechSecondsPerMonth: count('speechSecondsPerMonth'),
      speechSecondsUsedThisMonth: count('speechSecondsUsedThisMonth'),
      speechCreditSeconds: count('speechCreditSeconds'),
      summaryGenerationsPerMonth: summaryLimit,
      summaryGenerationsUsedThisMonth: count('summaryGenerationsUsedThisMonth'),
      speechResetsAt: switch (raw['speechResetsAt']) {
        final String value => DateTime.tryParse(value)?.toLocal(),
        _ => null,
      },
      sync: raw['sync'] == true,
      sharing: raw['sharing'] == true,
      noteLimit: limit is int && limit > 0 ? limit : null,
      trialEndsAt: trial is String ? DateTime.tryParse(trial) : null,
      talkCreditSeconds: raw.containsKey('talkCreditSeconds')
          ? count('talkCreditSeconds')
          : talkTime?.creditSeconds ?? 0,
      talkTime: talkTime,
    );
  }

  Map<String, Object?> toJson() => {
    'plan': plan,
    'storageBytes': storageBytes,
    'storageUsedBytes': storageUsedBytes,
    'attachmentMaxBytes': attachmentMaxBytes,
    'speechSecondsPerMonth': speechSecondsPerMonth,
    'speechSecondsUsedThisMonth': speechSecondsUsedThisMonth,
    'speechCreditSeconds': speechCreditSeconds,
    'summaryGenerationsPerMonth': summaryGenerationsPerMonth,
    'summaryGenerationsUsedThisMonth': summaryGenerationsUsedThisMonth,
    'speechResetsAt': speechResetsAt?.toUtc().toIso8601String(),
    'sync': sync,
    'sharing': sharing,
    'noteLimit': noteLimit,
    'trialEndsAt': trialEndsAt?.toUtc().toIso8601String(),
    'talkCreditSeconds': talkCreditSeconds,
    'talkTime': ?talkTime?.toJson(),
  };
}

/// What a talk's time is: the one balance that came with Pro and was bought,
/// or a trial's own allowance, counted apart and not coming back.
enum TalkPeriod { balance, trial }

/// The account's talk time with Kapy AI, for the sheet that shows and sells
/// it. Mirrors `TalkTime` in the contract: `VoiceUsage` and [canBuy].
@immutable
class TalkTime {
  const TalkTime({
    required this.usedSeconds,
    required this.quotaSeconds,
    required this.creditSeconds,
    this.proSeconds = 0,
    this.period = TalkPeriod.balance,
    required this.canBuy,
  });

  /// Talk time used during the trial. Zero outside one.
  final int usedSeconds;

  /// The trial's allowance. Zero outside one.
  final int quotaSeconds;

  /// The one balance: what came with Pro and what was bought, unspent. Never
  /// expires and never refills.
  final int creditSeconds;

  /// What Pro brings, once per purchase of it, for saying so to a trial or a
  /// free account. Zero until the server sets it, and then nothing names an
  /// amount.
  final int proSeconds;
  final TalkPeriod period;

  /// Whether this account may buy more: it owns Pro. A trial does not.
  final bool canBuy;

  /// What is left of the trial's allowance.
  Duration get allowanceLeft =>
      Duration(seconds: math.max(0, quotaSeconds - usedSeconds));

  Duration get credit => Duration(seconds: creditSeconds);

  Duration get pro => Duration(seconds: proSeconds);

  /// Everything there is to talk with: the trial's allowance left and the
  /// balance.
  Duration get left => allowanceLeft + credit;

  /// Null for anything that is not an object with the counts in it: a
  /// half-understood answer offers nothing for sale. An answer cached from
  /// before the balance, with a `resetsAt` and a "month", still reads.
  static TalkTime? tryParse(Object? raw) {
    if (raw is! Map) return null;
    int? count(String key) => switch (raw[key]) {
      final int value when value >= 0 => value,
      final double value when value >= 0 => value.round(),
      _ => null,
    };
    final used = count('usedSeconds');
    final quota = count('quotaSeconds');
    final credit = count('creditSeconds');
    if (used == null || quota == null || credit == null) return null;
    return TalkTime(
      usedSeconds: used,
      quotaSeconds: quota,
      creditSeconds: credit,
      proSeconds: count('proSeconds') ?? 0,
      period: raw['period'] == 'trial' ? TalkPeriod.trial : TalkPeriod.balance,
      canBuy: raw['canBuy'] == true,
    );
  }

  Map<String, Object?> toJson() => {
    'usedSeconds': usedSeconds,
    'quotaSeconds': quotaSeconds,
    'creditSeconds': creditSeconds,
    'proSeconds': proSeconds,
    'period': period.name,
    'canBuy': canBuy,
  };

  @override
  bool operator ==(Object other) =>
      other is TalkTime &&
      other.usedSeconds == usedSeconds &&
      other.quotaSeconds == quotaSeconds &&
      other.creditSeconds == creditSeconds &&
      other.proSeconds == proSeconds &&
      other.period == period &&
      other.canBuy == canBuy;

  @override
  int get hashCode => Object.hash(
    usedSeconds,
    quotaSeconds,
    creditSeconds,
    proSeconds,
    period,
    canBuy,
  );
}

/// The things that can be bought, by the server's name for them: Pro, the
/// two packs, and talk time in each length it is sold in.
///
/// Mirrors `PRODUCTS` in the contract. The server maps store ids onto these
/// same names, so a purchase and the entitlement it turns into are spoken of
/// the same way at both ends.
enum Sku {
  proLifetime('pro_lifetime', 'com.kapybara.kapynotes.pro_lifetime'),
  storage5gb('storage_5gb', 'com.kapybara.kapynotes.storage_5gb'),
  voice1000('voice_1000', 'com.kapybara.kapynotes.voice_1000'),

  /// Talk time with Kapy AI, one per length: half an hour to ten hours in
  /// half-hour steps, the contract's `TALK_MINUTES`.
  talk30('talk_30', 'com.kapybara.kapynotes.talk_30'),
  talk60('talk_60', 'com.kapybara.kapynotes.talk_60'),
  talk90('talk_90', 'com.kapybara.kapynotes.talk_90'),
  talk120('talk_120', 'com.kapybara.kapynotes.talk_120'),
  talk150('talk_150', 'com.kapybara.kapynotes.talk_150'),
  talk180('talk_180', 'com.kapybara.kapynotes.talk_180'),
  talk210('talk_210', 'com.kapybara.kapynotes.talk_210'),
  talk240('talk_240', 'com.kapybara.kapynotes.talk_240'),
  talk270('talk_270', 'com.kapybara.kapynotes.talk_270'),
  talk300('talk_300', 'com.kapybara.kapynotes.talk_300'),
  talk330('talk_330', 'com.kapybara.kapynotes.talk_330'),
  talk360('talk_360', 'com.kapybara.kapynotes.talk_360'),
  talk390('talk_390', 'com.kapybara.kapynotes.talk_390'),
  talk420('talk_420', 'com.kapybara.kapynotes.talk_420'),
  talk450('talk_450', 'com.kapybara.kapynotes.talk_450'),
  talk480('talk_480', 'com.kapybara.kapynotes.talk_480'),
  talk510('talk_510', 'com.kapybara.kapynotes.talk_510'),
  talk540('talk_540', 'com.kapybara.kapynotes.talk_540'),
  talk570('talk_570', 'com.kapybara.kapynotes.talk_570'),
  talk600('talk_600', 'com.kapybara.kapynotes.talk_600');

  const Sku(this.id, this.storeProductId);

  final String id;

  /// The product id in App Store Connect. The contract's
  /// `STORE_PRODUCT_SKUS` maps exactly these back to [id]; a store id the
  /// server does not know is recorded and never granted.
  final String storeProductId;

  /// How many minutes of talk time this sells, or null when it sells none.
  int? get talkMinutes => id.startsWith(_talkPrefix)
      ? int.parse(id.substring(_talkPrefix.length))
      : null;

  static const _talkPrefix = 'talk_';

  /// Every length of talk time, shortest first.
  static List<Sku> get talkLengths => [
    for (final sku in values)
      if (sku.talkMinutes != null) sku,
  ];

  /// The sku that sells [minutes] of talk time, or null for a length not sold.
  static Sku? talk(int minutes) {
    for (final sku in values) {
      if (sku.talkMinutes == minutes) return sku;
    }
    return null;
  }

  static Sku? forStoreProduct(String productId) {
    for (final sku in values) {
      if (sku.storeProductId == productId) return sku;
    }
    return null;
  }
}

/// What Pro gives on its own, before any pack. From the contract's
/// `PLAN_ENTITLEMENTS`; used only to tell bought storage from the plan's.
const int proStorageBytes = 1024 * 1024 * 1024;

/// Kapy AI Cloud credits Pro gives each month, for the Pro sheet to say. From
/// the contract's `AI_MONTHLY_ANSWERS`; a trial gets fewer.
const int proAiCreditsPerMonth = 500;

/// What a trial gets instead, from the contract's `AI_TRIAL_MONTHLY_ANSWERS`.
const int trialAiCreditsPerMonth = 50;

/// One storage pack. From the contract's `PRODUCTS`.
const int storagePackBytes = 5 * 1024 * 1024 * 1024;

/// The most packs may add, from the contract's `MAX_BONUS_STORAGE_BYTES`.
///
/// The server clamps anything past it rather than refusing, because by then
/// the money is taken — so the buy button is where it has to stop.
const int maxBonusStorageBytes = 100 * 1024 * 1024 * 1024;
