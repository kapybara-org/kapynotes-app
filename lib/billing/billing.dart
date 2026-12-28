import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/platform.dart';
import '../data/local_store.dart';
import '../sync/sync_api.dart' show SyncRefusedException;
import 'billing_api.dart';
import 'entitlements.dart';
import 'plan_terms.dart';
import 'purchase_store.dart';

typedef WebCheckoutLauncher = Future<bool> Function(Uri url);

Future<bool> _openWebCheckout(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);

/// What billing is busy with, so the sheet can say so instead of spinning.
enum BillingActivity { idle, buying, confirming, restoring }

/// How asking the store for past purchases ended.
enum RestoreResult {
  /// Pro is on this account now.
  restored,

  /// This store account never bought anything that restores.
  nothingFound,

  /// This store account bought Pro, but for another Kapy Notes account. The
  /// licence is the account that paid, so it stays there.
  belongsToAnotherAccount,
  failed,
}

/// What this account has, and the way to buy more.
///
/// Follows the account rather than living inside it: a purchase belongs to a
/// session, not to the unlocked vault that sync hangs off, so it must work in
/// every signed-in state — including the ones before a passphrase exists.
///
/// A purchase is not finished when the store says so. The store tells
/// RevenueCat, RevenueCat tells the server, and only the server's answer is
/// shown — so after every purchase this asks the server until the thing bought
/// is there, rather than trusting the store's word on the device.
///
/// Signed out there is no account for the server to grant to, and one thing
/// still has to work: the note limit, which is the only part of Pro that needs
/// no account. A native mobile store may therefore sell Pro signed out,
/// [proOnThisDevice] comes from that store, and signing in hands the purchase
/// over. Desktop web checkout signs in first so the browser sale already names
/// its account. From then on the server's answer is the only one that counts.
class Billing extends ChangeNotifier {
  Billing({
    required Listenable session,
    required String? Function() userId,
    required String? Function() token,
    required BillingApi Function(String token) api,
    required PurchaseStore store,
    LocalStore? cache,
    PlanTerms? terms,
    DateTime Function()? now,
    WebCheckoutLauncher? launchWebCheckout,
    this.confirmEvery = const Duration(milliseconds: 1500),
    this.confirmFor = const Duration(seconds: 30),
    this.restoreConfirmFor = const Duration(seconds: 10),
    this.trialEndGrace = const Duration(seconds: 2),
  }) : _session = session,
       _userIdOf = userId,
       _tokenOf = token,
       _apiFor = api,
       _store = store,
       _cache = cache,
       _terms = terms,
       _now = now ?? DateTime.now,
       _launchWebCheckout = launchWebCheckout ?? _openWebCheckout {
    _proOnThisDevice =
        _cache?.read<Map<String, Object?>>(_deviceKey)?['pro'] == true;
    _session.addListener(_onSession);
    _terms?.addListener(_notifyListeners);
    _onSession();
    // A launch signed out notifies nothing — the id has not changed — so the
    // check that a refund has not taken this back belongs here.
    if (_proOnThisDevice) unawaited(_readStore());
  }

  static const _cacheKey = 'billing.v1';

  /// Kept beside the account's answer but not keyed by an account, because
  /// what it records happened before there was one.
  static const _deviceKey = 'billing.device.v1';

  /// The length of talk time last bought here, for the talk time sheet to
  /// open on. This device's, whoever was signed in.
  static const _talkKey = 'billing.talk.v1';

  /// What a talk sku's web checkout is refused with, in words: the account
  /// doesn't own Pro (a trial doesn't), or talk time isn't on sale.
  static const talkNeedsPro =
      'Talk time comes with Pro Lifetime, and this account doesn’t have it.';
  static const talkTimeOff = 'Talk time isn’t for sale right now.';

  final Listenable _session;
  final String? Function() _userIdOf;
  final String? Function() _tokenOf;
  final BillingApi Function(String token) _apiFor;
  final PurchaseStore _store;
  final LocalStore? _cache;

  /// Where a computer's price comes from: see [webPrice].
  final PlanTerms? _terms;
  final DateTime Function() _now;
  final WebCheckoutLauncher _launchWebCheckout;

  /// Asks again the moment a trial ends, because every field of the answer
  /// changes then and nothing on the server announces it to an app without
  /// a socket. See [Entitlements.trialEndsAt].
  Timer? _trialEnd;
  DateTime? _askedAt;

  /// How often, and for how long, to ask the server whether a purchase has
  /// arrived. A webhook normally lands in seconds; past this the sheet stops
  /// waiting and says the payment went through and the rest is on its way.
  final Duration confirmEvery;
  final Duration confirmFor;
  final Duration restoreConfirmFor;

  /// How long past the end of a trial to ask again: a moment, so the server's
  /// clock has certainly moved on too.
  final Duration trialEndGrace;

  String? _userId;
  Entitlements? _entitlements;
  List<StoreOffer> _offers = const [];
  bool _offersLoading = false;
  bool _offersFailed = false;
  bool _offersOffline = false;
  bool _refreshing = false;

  /// Device places moved while an answer was on its way, so it is asked for
  /// once more when that one lands.
  bool _askPlacesAgain = false;
  bool _refreshFailed = false;
  BillingActivity _activity = BillingActivity.idle;
  Sku? _activeSku;
  String? _notice;
  bool _disposed = false;

  void _notifyListeners() {
    if (!_disposed) notifyListeners();
  }

  /// What the store said was bought here, for the stretch where there is no
  /// account to ask instead. Never consulted while signed in.
  ///
  /// Remembered on disk so a launch knows it without asking, and re-checked
  /// against the store whenever it is true — a refund has to take it back.
  /// A device that has never bought anything never asks, and so never tells
  /// RevenueCat that it exists.
  bool _proOnThisDevice = false;

  /// Whether this build can buy through a native store or secure web checkout.
  bool get canPurchase => _store.isSupported || usesWebCheckout;

  /// Desktop builds from our site ship outside a store and hand Pro Lifetime
  /// to the browser. The Mac App Store's copy never does: Apple takes its
  /// payments, and without its store it sells nothing.
  bool get usesWebCheckout =>
      !_store.isSupported &&
      AppPlatform.isDesktop &&
      !AppPlatform.isMacAppStore;

  /// What Pro Lifetime costs at the web checkout, as the server last said
  /// within [PlanTerms.priceKeptFor]. Null where the store sells it, and
  /// whenever this device is not sure, when the Pro page says the price is
  /// shown at checkout instead.
  WebPrice? get webPrice => usesWebCheckout ? _terms?.proWebPrice : null;

  /// What [sku], a length of talk time, costs here: the store's own price
  /// on a phone, and the server's in US dollars on a computer. Null until
  /// [loadTalkPrices] has it.
  String? talkPrice(Sku sku) => usesWebCheckout
      ? _terms?.talkWebPrices[sku.talkMinutes]?.label
      : offerFor(sku)?.price;

  /// The lengths of talk time worth choosing, in minutes, shortest first:
  /// each costs less than every longer one, by the prices this device was
  /// given. A store's own conversion can price two lengths the same, and
  /// nobody should pay as much for less. A length without a price stays, and
  /// the longest always does.
  List<int> get talkLengths {
    final worth = <int>[];
    num? cheapestLonger;
    for (final sku in Sku.talkLengths.reversed) {
      final amount = usesWebCheckout
          ? _terms?.talkWebPrices[sku.talkMinutes]?.amount
          : offerFor(sku)?.amount;
      final cheaper = cheapestLonger == null || (amount ?? -1) < cheapestLonger;
      if (amount == null || cheaper) worth.add(sku.talkMinutes!);
      if (amount != null && cheaper) cheapestLonger = amount;
    }
    return worth.reversed.toList();
  }

  /// Whether the prices of talk time are being asked for.
  bool get talkPricesLoading =>
      usesWebCheckout ? _terms?.asking ?? false : _offersLoading;

  /// Whether the prices of talk time didn't come because this device couldn't
  /// reach the store, or on a computer the server: no connection, or no
  /// answer in time. Not when either answered without them.
  bool get talkPricesOffline {
    if (!usesWebCheckout) return _offersOffline;
    final terms = _terms;
    return terms != null &&
        !terms.asking &&
        terms.talkWebPrices.isEmpty &&
        terms.lastAskOffline;
  }

  /// Asks for every length's price at once, as the talk time sheet opens:
  /// the store's on a phone, `/plans` on a computer (see
  /// [PlanTerms.refreshForTalkPrices]).
  Future<void> loadTalkPrices() async {
    if (usesWebCheckout) {
      await _terms?.refreshForTalkPrices();
      _notifyListeners();
      return;
    }
    if (Sku.talkLengths.every((sku) => offerFor(sku) != null)) return;
    await loadOffers();
  }

  /// Whether this account may buy talk time here: it's on sale, the account
  /// owns Pro, and this build can take money.
  bool get canBuyTalkTime => canPurchase && _mayBuyTalk(_entitlements);

  /// Talking needs Pro, and a store grants what it was paid for whoever paid,
  /// so only an account that owns Pro, and that the server lets buy, is sold
  /// talk time: never a free account or a trial.
  static bool _mayBuyTalk(Entitlements? plan) =>
      (plan?.isPro ?? false) && (plan?.talkTime?.canBuy ?? false);

  /// The length of talk time last bought on this device, in minutes, or null
  /// before the first.
  int? get lastTalkMinutes {
    final minutes = _cache?.read<Map<String, Object?>>(_talkKey)?['minutes'];
    return minutes is int && Sku.talk(minutes) != null ? minutes : null;
  }

  void _rememberTalk(Sku sku) {
    final minutes = sku.talkMinutes;
    if (minutes != null) _cache?.put(_talkKey, {'minutes': minutes});
  }

  /// Packs remain native-store purchases for now.
  bool get canBuyPacks => _store.isSupported;

  /// The account's device places, or null while nothing limits them.
  DevicePlaces? get devicePlaces => _entitlements?.devices;

  /// Whether this device is waiting for one of the account's places.
  bool get deviceWaiting => devicePlaces?.waiting ?? false;

  /// Whether one more device may be bought for this account here: the server
  /// says so (it owns Pro, and the limit applies), and this build can take
  /// money, from the store or in the browser.
  bool get canAddDevice => canPurchase && (devicePlaces?.canAdd ?? false);

  /// What one more device costs here: the store's own price on a phone, and
  /// the server's in US dollars on a computer. Null until it is known, when
  /// nothing offers to sell it.
  String? get devicePrice => usesWebCheckout
      ? _terms?.deviceWebPrice?.label
      : offerFor(Sku.device1)?.price;

  /// How many devices words about Pro should promise, or null for the words
  /// from before the limit, which say every device. Follows the server only:
  /// signed in, the account's answer (null for an account with no limit, and
  /// until the answer comes); signed out, the plan terms, which name a number
  /// only while the server limits devices.
  int? get devicesPromised {
    if (_userId == null) return _terms?.devicePlaces;
    final plan = _entitlements;
    if (plan == null || !plan.deviceLimitOn) return null;
    final devices = plan.devices;
    if (devices != null && devices.places == null) return null;
    return _terms?.devicePlaces ?? proDevicePlaces;
  }

  /// What a refusal of one more device at web checkout means, in words.
  static const deviceNeedsPro =
      'Adding a device needs Pro Lifetime, and this account doesn’t have it.';
  static const deviceNoLimit =
      'Your Pro has no device limit, so there’s nothing to add.';

  /// Only native stores have a restore operation.
  bool get canRestorePurchases => _store.isSupported;
  bool get isSignedIn => _userId != null;

  /// Whether Pro was bought on this device but has no account yet.
  ///
  /// Only the note limit follows it; sync, sharing, storage and minutes all
  /// belong to an account and wait for one. False the moment somebody signs
  /// in, because the server answers for them from then on.
  bool get proOnThisDevice => _userId == null && _proOnThisDevice;

  /// The server's last answer for this account. Null while signed out, and
  /// until the first answer arrives on a device that has never had one.
  Entitlements? get entitlements => _entitlements;

  /// Whether the account has Pro or its trial. Unknown counts as no: a
  /// feature that only Pro syncs waits for the server's answer.
  bool get hasPro {
    final plan = _entitlements;
    return plan != null && (plan.isPro || trialRunning);
  }

  /// Whether this account is trying Pro rather than owning it, right now.
  bool get trialRunning => _entitlements?.trialRunningAt(_now()) ?? false;

  /// Whole days of the trial left, counting today, while one runs: 14 on the
  /// day it starts, 1 on its last. Null otherwise.
  int? get trialDaysLeft {
    final ends = _entitlements?.trialEndsAt;
    if (ends == null || !trialRunning) return null;
    final left = ends.difference(_now());
    return (left.inMinutes / Duration.minutesPerDay).ceil().clamp(1, 1 << 16);
  }

  /// How many days of Pro a new account starts with, for telling somebody
  /// who is not signed in. Null signed in, where the account's own answer
  /// says what it has; with Pro bought on this device, which signing in hands
  /// to whichever account it is; and until this device has heard that plans
  /// are enforced, because before then a new account has nothing to try.
  ///
  /// Never where the App Store sells Pro, on an iPhone, an iPad or the Mac
  /// App Store's copy: App Review asks for a free trial of something sold
  /// once to be a free purchase of its own, named for its length, and this
  /// one is the server's.
  int? get newAccountTrialDays {
    final terms = _terms;
    if (AppPlatform.isIOS || AppPlatform.isMacAppStore) return null;
    if (_userId != null || _proOnThisDevice) return null;
    if (terms == null || !terms.enforced) return null;
    return terms.trialDays;
  }

  /// What the store will sell here, with its prices. Empty until asked.
  List<StoreOffer> get offers => _offers;
  bool get offersLoading => _offersLoading;

  /// The store was asked and did not answer, or had nothing to sell.
  bool get offersFailed => _offersFailed;
  bool get refreshing => _refreshing;
  bool get refreshFailed => _refreshFailed;
  BillingActivity get activity => _activity;

  /// Which sku the current purchase is for, while one is under way.
  Sku? get activeSku => _activeSku;

  /// Something worth saying that outlives a toast: a payment the account has
  /// not heard about yet, or one waiting on approval.
  String? get notice => _notice;

  /// A browser checkout was opened and the next foreground refresh should
  /// briefly wait for its webhook, rather than asking once a little too soon.
  ///
  /// What it sells, and the answer from before, to see it arrive against.
  ({Sku sku, Entitlements? before})? _webCheckoutPending;

  /// Whether a browser checkout for one more device is open and not yet
  /// seen arriving, for the screen that says to finish it there.
  bool get addingDeviceInBrowser => _webCheckoutPending?.sku == Sku.device1;

  /// Somebody closed the browser without paying, and said so: the screen
  /// stops waiting. A payment that arrives later still shows when it does.
  void stopWaitingForBrowser() {
    if (_webCheckoutPending == null) return;
    _webCheckoutPending = null;
    _notifyListeners();
  }

  StoreOffer? offerFor(Sku sku) {
    for (final offer in _offers) {
      if (offer.sku == sku) return offer;
    }
    return null;
  }

  /// Whether another storage pack would still add anything. Past the cap the
  /// server clamps rather than refuses — the money is taken by then — so the
  /// buy button is where it has to stop.
  bool get canAddStorage {
    final now = _entitlements;
    if (now == null || !now.isPro) return false;
    final bonus = now.storageBytes - proStorageBytes;
    return bonus + storagePackBytes <= maxBonusStorageBytes;
  }

  void clearNotice() {
    if (_notice == null) return;
    _notice = null;
    _notifyListeners();
  }

  /// Runs on every account notification, which is often — sync forwards its
  /// status through it — so everything past the id check is rare.
  void _onSession() {
    final id = _userIdOf();
    if (id == _userId) return;
    _userId = id;
    _offers = const [];
    _offersFailed = false;
    _offersOffline = false;
    _refreshing = false;
    _askPlacesAgain = false;
    _refreshFailed = false;
    _notice = null;
    _webCheckoutPending = null;
    // A null id is also what a launch looks like before the keystore has
    // been read, so it leaves the cache alone: the cache is keyed by account,
    // and a different account simply never reads this one's answer.
    _entitlements = id == null ? null : _readCache(id);
    _askedAt = null;
    _armTrialEnd();
    if (id == null) {
      unawaited(_quietly(_store.logOut));
      // Signed out, the store is the only record again — and it may still
      // hold a purchase made on this store account, whoever was signed in.
      unawaited(_readStore(force: true));
    } else {
      unawaited(_joinAccount(id));
    }
    _notifyListeners();
  }

  /// Signing in: the store hands whatever was bought here to this account,
  /// and the server claims it. Only then is its answer worth asking for.
  Future<void> _joinAccount(String id) async {
    await _quietly(() => _store.logIn(id));
    if (_disposed || _userId != id) return;
    await _adopt(id);
    if (!_disposed && _userId == id) await refresh();
  }

  /// Claims a purchase made before there was an account. Quiet unless the
  /// answer is one somebody has to hear: a purchase that stays where it is.
  Future<void> _adopt(String id) async {
    final token = _tokenOf();
    if (token == null) return;
    try {
      final adopted = await _apiFor(token).adopt();
      if (_disposed || _userId != id) return;
      _entitlements = adopted.entitlements;
      _askedAt = _now();
      _cache?.put(_cacheKey, {
        'userId': id,
        'entitlements': adopted.entitlements.toJson(),
      });
      _armTrialEnd();
      _askWebPrice();
      if (adopted.heldByAnother) {
        _notice =
            'A purchase on this $storeAccountName belongs to a different '
            'Kapy Notes account. Sign in to that account to use it.';
      }
      _notifyListeners();
    } catch (error) {
      // A server too old to know the route, no key configured, or offline.
      // The webhook is the ordinary way in; this was the repair.
      debugPrint('KapyNotes: could not claim earlier purchases: $error');
    }
  }

  /// Asks the store what it has sold here. Signed out only; see
  /// [proOnThisDevice].
  ///
  /// Without [force] it asks only when this device already believes it bought
  /// something, so a fresh install never reaches RevenueCat at all.
  Future<void> _readStore({bool force = false}) async {
    if (!_store.isSupported || (!force && !_proOnThisDevice)) return;
    try {
      final owned = await _store.ownsProHere();
      if (_disposed || _userId != null || owned == _proOnThisDevice) return;
      _proOnThisDevice = owned;
      _cache?.put(_deviceKey, {'pro': owned});
      _notifyListeners();
    } catch (error) {
      debugPrint('KapyNotes: could not read the store: $error');
    }
  }

  /// Asks again if the answer here is older than [maxAge], or describes a
  /// trial that has since ended. For coming back to the foreground: a timer
  /// does not run while a phone has the app suspended.
  Future<void> refreshIfStale({
    Duration maxAge = const Duration(minutes: 30),
  }) async {
    final id = _userId;
    if (id == null) return;
    if (_webCheckoutPending case (:final sku, :final before)) {
      await _waitFor(sku, before, id, confirmFor);
      return;
    }
    final asked = _askedAt;
    final ends = _entitlements?.trialEndsAt;
    final trialOver =
        ends != null &&
        !(_entitlements?.isPro ?? false) &&
        !ends.isAfter(_now()) &&
        _entitlements?.noteLimit == null;
    if (asked != null && _now().difference(asked) < maxAge && !trialOver) {
      return;
    }
    await refresh();
  }

  void _armTrialEnd() {
    _trialEnd?.cancel();
    _trialEnd = null;
    final ends = _entitlements?.trialEndsAt;
    if (ends == null || !trialRunning) return;
    final wait = ends.difference(_now()) + trialEndGrace;
    _trialEnd = Timer(wait, () {
      _trialEnd = null;
      unawaited(refresh());
    });
  }

  /// Asks the server again, and keeps what it says.
  ///
  /// Quiet on failure: a cached answer, or none, is better than an error about
  /// something the user did not ask for. Returns the fresh answer, or null.
  Future<Entitlements?> refresh() async {
    final id = _userId;
    final token = _tokenOf();
    if (id == null || token == null || _refreshing) return _entitlements;
    _refreshing = true;
    _refreshFailed = false;
    _notifyListeners();
    try {
      final fresh = await _apiFor(token).entitlements();
      // Signed out, or somebody else signed in, while this was in flight.
      if (_disposed || _userId != id) return null;
      _entitlements = fresh;
      _askedAt = _now();
      if (_webCheckoutPending case (
        :final sku,
        :final before,
      ) when _reflects(sku, before, fresh)) {
        _webCheckoutPending = null;
        _rememberTalk(sku);
        if (sku == Sku.proLifetime) _notice = null;
      }
      _cache?.put(_cacheKey, {'userId': id, 'entitlements': fresh.toJson()});
      _armTrialEnd();
      _askWebPrice();
      _notifyListeners();
      return fresh;
    } catch (error) {
      debugPrint('KapyNotes: could not read entitlements: $error');
      if (_userId == id) _refreshFailed = true;
      return null;
    } finally {
      if (_userId == id) {
        _refreshing = false;
        _notifyListeners();
        if (_askPlacesAgain) {
          _askPlacesAgain = false;
          unawaited(refresh());
        }
      }
    }
  }

  /// The server said which devices hold the account's places may have
  /// changed: a device signed out, one more bought, a refund. Asks again, and
  /// if an answer is already on its way, once more after it, since that one
  /// may have been given before the change.
  Future<void> placesMayHaveChanged() async {
    if (_refreshing) {
      _askPlacesAgain = true;
      return;
    }
    await refresh();
  }

  /// A computer's price is the server's, asked at most once a day: signed
  /// out, or for an account known not to own Pro. Not while the account's
  /// plan is unknown, which may be Pro, and is shown no price.
  void _askWebPrice() {
    if (!usesWebCheckout) return;
    if (isSignedIn && _entitlements?.isPro != false) return;
    unawaited(_terms?.refreshIfStale());
  }

  /// Fetches prices, which only the store can give. Works signed out: the
  /// store keeps an id of its own until an account claims what it sold.
  Future<void> loadOffers() async {
    final id = _userId;
    _askWebPrice();
    if (!_store.isSupported || _offersLoading) return;
    _offersLoading = true;
    _offersFailed = false;
    _offersOffline = false;
    _notifyListeners();
    try {
      final offers = await _store.offers(userId: id);
      if (_disposed || _userId != id) return;
      // Asking for prices is the first thing a signed-out sheet does, and it
      // sets the store up; what it already sold is worth reading while there.
      if (id == null) unawaited(_readStore(force: true));
      _offers = offers;
      _offersFailed = offers.isEmpty;
    } catch (error) {
      debugPrint('KapyNotes: could not load store offers: $error');
      if (_userId == id) {
        _offersFailed = true;
        _offersOffline = error is StoreOfflineException;
      }
    } finally {
      _offersLoading = false;
      _notifyListeners();
    }
  }

  Future<PurchaseOutcome> buy(Sku sku) async {
    final id = _userId;
    // A store grants what it was paid for whoever paid, so one more device
    // is sold only where the server says it can be added: never to a trial.
    if (id != null && sku == Sku.device1) {
      final plan = _entitlements ?? await refresh();
      if (_userId != id) {
        return const PurchaseFailed('Sign in again to continue.');
      }
      final devices = plan?.devices;
      if (!(devices?.canAdd ?? false)) {
        return PurchaseFailed(switch ((plan, devices)) {
          // Not known yet: offline, or an answer still on its way.
          (null, _) => 'Couldn’t reach Kapy cloud. Try again.',
          (_, final devices?) when devices.places == null => deviceNoLimit,
          (final plan?, null) when !plan.deviceLimitOn => deviceNoLimit,
          _ => deviceNeedsPro,
        });
      }
    }
    if (id != null && sku.talkMinutes != null) {
      final plan = _entitlements ?? await refresh();
      if (_userId != id) {
        return const PurchaseFailed('Sign in again to continue.');
      }
      if (!_mayBuyTalk(plan)) return const PurchaseFailed(talkNeedsPro);
    }
    if (usesWebCheckout) return _buyOnWeb(sku, id);
    // Signed out, only the one product that unlocks something without an
    // account: a pack bought with no account to add it to would be money for
    // nothing until somebody signed in.
    if (id == null && sku != Sku.proLifetime) {
      return const PurchaseFailed(
        'Sign in first. Packs are added to your Kapy Notes account.',
      );
    }
    if (_activity != BillingActivity.idle) {
      return const PurchaseFailed('Another purchase is still finishing.');
    }

    _activity = BillingActivity.buying;
    _activeSku = sku;
    _notice = null;
    _notifyListeners();
    try {
      // The baseline a pack is measured against. Packs are only offered to an
      // account whose answer is already here, but asking costs one request
      // and guessing would confirm a pack that never arrived.
      final before = _entitlements ?? (id == null ? null : await refresh());
      final outcome = await _store.buy(sku, userId: id);
      if (outcome is PurchaseCompleted) _rememberTalk(sku);
      if (outcome is PurchaseCompleted && id == null) {
        // Nothing to confirm against: the store is the only record until an
        // account claims it.
        await _readStore(force: true);
      } else if (outcome is PurchaseCompleted) {
        _activity = BillingActivity.confirming;
        _notifyListeners();
        final arrived = await _waitFor(sku, before, id!, confirmFor);
        if (!arrived && _userId == id) {
          _notice =
              'The payment has gone through. It can take a minute to reach '
              'your account, and it will show here when it does.';
        }
      } else if (outcome is PurchasePending) {
        _notice =
            'The purchase is waiting for approval. It will show here once '
            '$storeName finishes it.';
      }
      return outcome;
    } catch (error) {
      debugPrint('KapyNotes: purchase failed: $error');
      return PurchaseFailed(
        'Something went wrong at $storeName. Try again in a moment.',
      );
    } finally {
      _activity = BillingActivity.idle;
      _activeSku = null;
      _notifyListeners();
    }
  }

  Future<PurchaseOutcome> _buyOnWeb(Sku sku, String? id) async {
    final device = sku == Sku.device1;
    final talk = sku.talkMinutes != null;
    if (sku != Sku.proLifetime && !device && !talk) {
      return const PurchaseFailed(
        'Storage and minutes packs are available in the mobile apps.',
      );
    }
    if (id == null || _tokenOf() == null) {
      return PurchaseFailed(
        device
            ? 'Sign in first. Devices are added to your Kapy Notes account.'
            : talk
            ? 'Sign in first. Talk time is added to your Kapy Notes account.'
            : 'Sign in first to buy Pro on the web.',
      );
    }
    if (_activity != BillingActivity.idle) {
      return const PurchaseFailed('Another purchase is still finishing.');
    }

    _activity = BillingActivity.buying;
    _activeSku = sku;
    _notice = null;
    _notifyListeners();
    try {
      final token = _tokenOf();
      if (token == null) {
        return const PurchaseFailed('Sign in again to continue.');
      }
      // What a talk purchase is seen arriving against: the bought time
      // before it. Pro needs nothing to compare with.
      final before = talk ? _entitlements ?? await refresh() : _entitlements;
      if (_userId != id) {
        return const PurchaseFailed('Sign in again to continue.');
      }
      final checkout = await _apiFor(token).webCheckout(sku: sku);
      if (_userId != id) {
        return const PurchaseFailed('Sign in again to continue.');
      }
      if (!await _launchWebCheckout(checkout)) {
        return const PurchaseFailed('Could not open your browser. Try again.');
      }

      // Returning to the foreground must ask even if the previous answer was
      // seconds old, then briefly poll if it beats the webhook back here.
      _webCheckoutPending = (sku: sku, before: before);
      _askedAt = null;
      // Adding a device and the talk time sheet say this themselves, in
      // place.
      if (!device && !talk) {
        _notice =
            'Finish the purchase in your browser. Pro will appear here when '
            'you return.';
      }
      return const PurchaseOpened();
    } on SyncRefusedException catch (error) {
      debugPrint('KapyNotes: web checkout refused: ${error.code}');
      final message = switch ((device, talk, error.status, error.code)) {
        (true, _, 409, 'pro-not-owned') => deviceNeedsPro,
        (true, _, 409, 'no-device-limit') => deviceNoLimit,
        (_, true, 409, 'talk-needs-pro') => talkNeedsPro,
        (_, true, 404, 'talk-time-off') => talkTimeOff,
        _ => null,
      };
      if (message == null) {
        return const PurchaseFailed(
          'Secure checkout is not available right now. Try again shortly.',
        );
      }
      // The account's answer is out of date: it still offers one more device
      // or talk time, or says it owns Pro. Asking again puts the screen right.
      unawaited(refresh());
      return PurchaseFailed(message);
    } catch (error) {
      debugPrint('KapyNotes: web checkout failed: $error');
      return const PurchaseFailed(
        'Secure checkout is not available right now. Try again shortly.',
      );
    } finally {
      _activity = BillingActivity.idle;
      _activeSku = null;
      _notifyListeners();
    }
  }

  Future<RestoreResult> restore() async {
    final id = _userId;
    if (!_store.isSupported) return RestoreResult.failed;
    if (_activity != BillingActivity.idle) return RestoreResult.failed;

    _activity = BillingActivity.restoring;
    _notice = null;
    _notifyListeners();
    try {
      final owned = await _store.restore(userId: id);
      if (id == null) {
        // Restoring with no account puts Pro back on this device, which is
        // all it can put back; the rest waits for somebody to sign in.
        await _readStore(force: true);
        return owned.contains(Sku.proLifetime)
            ? RestoreResult.restored
            : RestoreResult.nothingFound;
      }
      final now = await refresh();
      if (now?.isPro ?? false) return RestoreResult.restored;
      if (!owned.contains(Sku.proLifetime)) return RestoreResult.nothingFound;
      // The store says this store account bought Pro and the server has not
      // granted it here. A purchase made seconds ago can still be in flight,
      // so give it a moment before concluding it was bought for someone else.
      final arrived = await _waitFor(
        Sku.proLifetime,
        now,
        id,
        restoreConfirmFor,
      );
      return arrived
          ? RestoreResult.restored
          : RestoreResult.belongsToAnotherAccount;
    } catch (error) {
      debugPrint('KapyNotes: restore failed: $error');
      return RestoreResult.failed;
    } finally {
      _activity = BillingActivity.idle;
      _notifyListeners();
    }
  }

  /// Asks until the purchase shows, [within] is up, or the account changes.
  /// [within] runs on a timer, like the waits between asks, so a test's
  /// clock moves both.
  Future<bool> _waitFor(
    Sku sku,
    Entitlements? before,
    String id,
    Duration within,
  ) async {
    var timeUp = false;
    final deadline = Timer(within, () => timeUp = true);
    try {
      while (true) {
        final now = await refresh();
        if (_userId != id) return false;
        if (now != null && _reflects(sku, before, now)) return true;
        if (timeUp) return false;
        await Future<void>.delayed(confirmEvery);
      }
    } finally {
      deadline.cancel();
    }
  }

  static bool _reflects(
    Sku sku,
    Entitlements? before,
    Entitlements now,
  ) => switch (sku) {
    Sku.proLifetime => now.isPro,
    Sku.storage5gb => now.storageBytes > (before?.storageBytes ?? 0),
    Sku.voice1000 =>
      now.speechCreditSeconds > (before?.speechCreditSeconds ?? 0),
    // One more place: this device stops waiting, or the account has one
    // more bought than before.
    Sku.device1 =>
      (before?.devices?.waiting ?? false) && !(now.devices?.waiting ?? true) ||
          (now.devices?.extraPlaces ?? 0) > (before?.devices?.extraPlaces ?? 0),
    // Every length of talk time: the bought time has grown.
    _ => now.talkCreditSeconds > (before?.talkCreditSeconds ?? 0),
  };

  Entitlements? _readCache(String id) {
    final raw = _cache?.read<Map<String, Object?>>(_cacheKey);
    if (raw == null || raw['userId'] != id) return null;
    final stored = raw['entitlements'];
    return stored is Map
        ? Entitlements.fromJson(stored.cast<String, Object?>())
        : null;
  }

  /// Store bookkeeping that must never take the app down with it: a sign-in
  /// that cannot reach RevenueCat just means the next purchase identifies
  /// again first.
  Future<void> _quietly(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      debugPrint('KapyNotes: store session: $error');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _trialEnd?.cancel();
    _session.removeListener(_onSession);
    _terms?.removeListener(_notifyListeners);
    super.dispose();
  }
}
