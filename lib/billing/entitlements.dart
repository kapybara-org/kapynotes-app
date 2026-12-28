import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/talk_in_build.dart';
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
    this.devices,
    this.deviceLimitOn = false,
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

  /// Bought speech-to-text minutes, spent only once the month's
  /// transcription is gone. Not talk time, which is [talkCreditSeconds].
  final int speechCreditSeconds;

  /// Sent rather than derived from [plan]: until plans are enforced every
  /// account may sync and share, whatever it paid.
  final bool sync;
  final bool sharing;

  /// The account's device places as this device sees them, or null when
  /// nothing limits its devices: the limit is off, the plan doesn't sync, or
  /// the server predates the limit. See [DevicePlaces].
  final DevicePlaces? devices;

  /// Whether the server limits devices at all, whatever it says of this
  /// account: it sent `devices`, if only as null for a plan that doesn't
  /// sync. What a free account's Pro page goes by, because what it would
  /// buy is Pro with the limit.
  final bool deviceLimitOn;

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
    final devices = DevicePlaces.tryParse(raw['devices']);
    final trial = raw['trialEndsAt'];
    final plan = raw['plan'] == 'pro' ? 'pro' : 'free';
    // A build without talking knows of no talk time, so none shows or sells.
    final talkTime = talkInBuild ? TalkTime.tryParse(raw['talkTime']) : null;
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
      devices: devices,
      deviceLimitOn: raw.containsKey('devices'),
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
    if (deviceLimitOn) 'devices': devices?.toJson(),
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
/// two packs, one more device, and talk time in each length it is sold in.
///
/// Mirrors `PRODUCTS` in the contract. The server maps store ids onto these
/// same names, so a purchase and the entitlement it turns into are spoken of
/// the same way at both ends.
enum Sku {
  proLifetime('pro_lifetime', 'com.kapybara.kapynotes.pro_lifetime'),

  /// One more device that may sync, for life. Sold only to an account that
  /// owns Pro and whose devices are limited: see [DevicePlaces.canAdd].
  device1('device_1', 'com.kapybara.kapynotes.device_1'),
  storage5gb('storage_5gb', 'com.kapybara.kapynotes.storage_5gb'),
  voice1000('voice_1000', 'com.kapybara.kapynotes.voice_1000'),

  /// Talk time with Kapy AI, one per length: 5 to 50 hours in 5-hour
  /// steps, the contract's `TALK_MINUTES`.
  talk300('talk_300', 'com.kapybara.kapynotes.talk_300'),
  talk600('talk_600', 'com.kapybara.kapynotes.talk_600'),
  talk900('talk_900', 'com.kapybara.kapynotes.talk_900'),
  talk1200('talk_1200', 'com.kapybara.kapynotes.talk_1200'),
  talk1500('talk_1500', 'com.kapybara.kapynotes.talk_1500'),
  talk1800('talk_1800', 'com.kapybara.kapynotes.talk_1800'),
  talk2100('talk_2100', 'com.kapybara.kapynotes.talk_2100'),
  talk2400('talk_2400', 'com.kapybara.kapynotes.talk_2400'),
  talk2700('talk_2700', 'com.kapybara.kapynotes.talk_2700'),
  talk3000('talk_3000', 'com.kapybara.kapynotes.talk_3000');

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

/// The account's device places, as the device asking sees them. Mirrors
/// `DevicePlaces` in the contract.
///
/// Pro, and its trial, sync on [proDevicePlaces] devices plus every extra one
/// bought; places go to devices in the order they first synced, so the newest
/// waits. Absent, rather than all-permitting, whenever the server limits
/// nothing, which is how every screen knows to look exactly as it did before.
class DevicePlaces {
  const DevicePlaces({
    required this.places,
    this.extraPlaces = 0,
    required this.used,
    required this.waiting,
    required this.canAdd,
  });

  /// How many devices may sync, or null for no limit: Pro bought before the
  /// limit began, or given by us.
  final int? places;

  /// How many of [places] were bought as [Sku.device1].
  final int extraPlaces;

  /// How many devices hold a place.
  final int used;

  /// This device holds none, so the account's own notes and tasks do not sync
  /// on it. Everything else still works.
  final bool waiting;

  /// One more device can be bought for this account: it owns Pro and the
  /// limit applies. False on a trial and with no limit.
  final bool canAdd;

  bool get limited => places != null;

  /// Null for anything that isn't an object with the counts in it.
  static DevicePlaces? tryParse(Object? raw) {
    if (raw is! Map) return null;
    int? count(Object? value) => switch (value) {
      final int value when value >= 0 => value,
      final double value when value >= 0 => value.round(),
      _ => null,
    };
    final used = count(raw['used']);
    if (used == null) return null;
    return DevicePlaces(
      places: count(raw['places']),
      extraPlaces: count(raw['extraPlaces']) ?? 0,
      used: used,
      waiting: raw['waiting'] == true,
      canAdd: raw['canAdd'] == true,
    );
  }

  Map<String, Object?> toJson() => {
    'places': places,
    'extraPlaces': extraPlaces,
    'used': used,
    'waiting': waiting,
    'canAdd': canAdd,
  };

  @override
  bool operator ==(Object other) =>
      other is DevicePlaces &&
      other.places == places &&
      other.extraPlaces == extraPlaces &&
      other.used == used &&
      other.waiting == waiting &&
      other.canAdd == canAdd;

  @override
  int get hashCode => Object.hash(places, extraPlaces, used, waiting, canAdd);
}

/// How many devices Pro syncs on before one more has to be bought. From the
/// contract's `PRO_DEVICE_PLACES`, for words where no answer says it.
const int proDevicePlaces = 3;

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
