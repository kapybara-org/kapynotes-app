import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/billing_api.dart';
import 'package:kapy_notes/billing/entitlements.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/billing/purchase_store.dart';
import 'package:kapy_notes/data/attachment_limits.dart';
import 'package:kapy_notes/data/local_store.dart';

Entitlements entitlementsFor({
  bool pro = false,
  int? storageBytes,
  int? attachmentMaxBytes,
  int speechCreditSeconds = 0,
  bool sync = true,
  int? noteLimit,
  DateTime? trialEndsAt,
  TalkTime? talkTime,
}) => Entitlements(
  plan: pro ? 'pro' : 'free',
  storageBytes: storageBytes ?? (pro ? proStorageBytes : 100 * 1024 * 1024),
  storageUsedBytes: 0,
  attachmentMaxBytes:
      attachmentMaxBytes ??
      (pro ? proAttachmentMaxBytes : freeAttachmentMaxBytes),
  speechSecondsPerMonth: pro ? 7200 : 900,
  speechCreditSeconds: speechCreditSeconds,
  sync: sync,
  sharing: sync,
  noteLimit: noteLimit,
  trialEndsAt: trialEndsAt,
  talkCreditSeconds: talkTime?.creditSeconds ?? 0,
  talkTime: talkTime,
);

/// Talk time as the server tells it while it's on sale: the one [balance],
/// what came with Pro and what was bought, or a trial's [used] of its
/// [quota]. [pro] is what Pro brings, 0 until the server sets it.
TalkTime talkTimeFor({
  Duration used = Duration.zero,
  Duration quota = Duration.zero,
  Duration balance = Duration.zero,
  Duration pro = Duration.zero,
  TalkPeriod period = TalkPeriod.balance,
  bool canBuy = true,
}) => TalkTime(
  usedSeconds: used.inSeconds,
  quotaSeconds: quota.inSeconds,
  creditSeconds: balance.inSeconds,
  proSeconds: pro.inSeconds,
  period: period,
  canBuy: canBuy,
);

/// A Pro account while talk time is on sale, with [balance] left.
Entitlements proWithTalk({Duration balance = Duration.zero}) =>
    entitlementsFor(pro: true, talkTime: talkTimeFor(balance: balance));

/// Each length's price at $2 an hour less a cent, as `/plans` and the stores
/// say it: $9.99 for 5 h.
int talkCents(int minutes) => (200 * minutes / 60).round() - 1;

String talkPriceLabel(int minutes) {
  final cents = talkCents(minutes);
  return '\$${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';
}

/// The store's offer for every length of talk time, at $2 an hour.
List<StoreOffer> talkOffers() => [
  for (final sku in Sku.talkLengths)
    StoreOffer(
      sku: sku,
      price: talkPriceLabel(sku.talkMinutes!),
      amount: talkCents(sku.talkMinutes!) / 100,
    ),
];

/// A store whose own conversion, in pounds, prices 20 h the same as 25 h,
/// and 40 h and 45 h the same as 50 h.
List<StoreOffer> unevenTalkOffers() => [
  for (final sku in Sku.talkLengths)
    unevenTalkOffer(sku, switch (sku.talkMinutes!) {
      1200 => 1500,
      2400 || 2700 => 3000,
      final minutes => minutes,
    }),
];

StoreOffer unevenTalkOffer(Sku sku, int pricedLike) {
  final pence = 160 * pricedLike ~/ 60 - 1;
  return StoreOffer(
    sku: sku,
    price: '£${pence ~/ 100}.${(pence % 100).toString().padLeft(2, '0')}',
    amount: pence / 100,
  );
}

/// `/plans`'s web prices for every length, at $2 an hour.
Map<int, WebPrice> talkWebPrices() => {
  for (final sku in Sku.talkLengths)
    sku.talkMinutes!: WebPrice(
      amount: talkCents(sku.talkMinutes!),
      currency: 'USD',
    ),
};

/// A free account trying Pro, [left] from now.
Entitlements trialFor(Duration left, {DateTime? from}) => entitlementsFor(
  attachmentMaxBytes: proAttachmentMaxBytes,
  trialEndsAt: (from ?? DateTime.now()).add(left),
);

/// A free account whose trial ended: no sync, and the note limit.
Entitlements afterTrial({DateTime? endedAt}) => entitlementsFor(
  sync: false,
  noteLimit: 5,
  trialEndsAt: endedAt ?? DateTime.now().subtract(const Duration(days: 1)),
);

class _TermsStore extends LocalStore {
  _TermsStore() : super(fileName: 'plan-terms-fake.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
  @override
  void putNow(String key, Object? value) => data[key] = value;
}

/// `GET /plans`, answering what it is told to.
class FakePlanTermsApi implements PlanTermsApi {
  FakePlanTermsApi({
    this.enforced = true,
    this.trialDays = 14,
    this.talkPrices = const {},
  });

  bool enforced;
  int trialDays;
  Map<int, WebPrice> talkPrices;
  WebPrice? proPrice;

  /// Set to fail asking, as being offline would.
  Object? failure;
  int calls = 0;

  @override
  Future<PlanTermsAnswer> fetch() async {
    calls++;
    final failure = this.failure;
    if (failure != null) throw failure;
    return PlanTermsAnswer(
      enforced: enforced,
      trialDays: trialDays,
      freeNoteLimit: 20,
      proWebPrice: proPrice,
      talkWebPrices: talkPrices,
    );
  }
}

/// This device's plan terms, kept in memory, not yet asked.
PlanTerms termsFor(PlanTermsApi api, {DateTime Function()? now}) =>
    PlanTerms(store: _TermsStore(), api: api, now: now);

/// A store that keeps everything in memory.
LocalStore memoryStore() => _TermsStore();

/// This device's plan terms once it has heard [api]'s answer. Inside a
/// widget test, call it within `tester.runAsync` or before pumping.
Future<PlanTerms> termsHeard(FakePlanTermsApi api) async {
  final terms = PlanTerms(store: _TermsStore(), api: api);
  await terms.refreshIfStale();
  return terms;
}

/// An account that is signed in when told to be.
class FakeSession extends ChangeNotifier {
  String? userId;

  void signIn(String id) {
    userId = id;
    notifyListeners();
  }

  void signOut() {
    userId = null;
    notifyListeners();
  }
}

/// Billing for whoever [session] says, answered by [api], with no store.
Billing billingFor(FakeSession session, BillingApi api) => Billing(
  session: session,
  userId: () => session.userId,
  token: () => session.userId == null ? null : 'token-${session.userId}',
  api: (_) => api,
  store: FakePurchaseStore(supported: false),
);

/// The server's answer, scripted. Free until told otherwise.
class FakeBillingApi implements BillingApi {
  Entitlements Function() answer = entitlementsFor;
  final List<String> tokens = [];
  int calls = 0;

  /// What claiming an earlier purchase answers. Nothing to claim by default,
  /// which is what a purchase made after signing in looks like.
  List<String> claimed = const [];
  bool heldByAnother = false;
  int adoptCalls = 0;

  /// Set to fail adopting, as an old server or a missing key would.
  Object? adoptFailure;

  Uri checkoutUrl = Uri.parse('https://pay.rev.cat/pro-link/user-1');
  Object? checkoutFailure;
  int checkoutCalls = 0;

  /// What each checkout was asked to sell.
  final List<Sku> checkoutSkus = [];

  /// Set to fail asking for the account's plan, as being offline would.
  Object? entitlementsFailure;

  @override
  Future<Entitlements> entitlements() async {
    calls++;
    final failure = entitlementsFailure;
    if (failure != null) throw failure;
    return answer();
  }

  @override
  Future<AdoptedPurchases> adopt() async {
    adoptCalls++;
    final failure = adoptFailure;
    if (failure != null) throw failure;
    return AdoptedPurchases(
      claimed: claimed,
      heldByAnother: heldByAnother,
      entitlements: answer(),
    );
  }

  @override
  Future<Uri> webCheckout({Sku sku = Sku.proLifetime}) async {
    checkoutCalls++;
    checkoutSkus.add(sku);
    final failure = checkoutFailure;
    if (failure != null) throw failure;
    return checkoutUrl;
  }
}

/// A store that sells whatever it is told to, and writes down every call.
class FakePurchaseStore implements PurchaseStore {
  FakePurchaseStore({this.supported = true});

  bool supported;

  /// What the store itself says was bought on this device, for the stretch
  /// with no account to ask about instead.
  bool ownsPro = false;
  int ownsProCalls = 0;
  final List<String> log = [];
  PurchaseOutcome next = const PurchaseCompleted();
  Set<Sku> owned = {};
  void Function()? onBuy;
  List<StoreOffer> offerList = const [
    StoreOffer(sku: Sku.proLifetime, price: r'$24.00'),
    StoreOffer(sku: Sku.storage5gb, price: r'$10.00'),
    StoreOffer(sku: Sku.voice1000, price: r'$10.00'),
  ];

  @override
  bool get isSupported => supported;

  @override
  Future<void> logIn(String userId) async => log.add('logIn $userId');

  @override
  Future<void> logOut() async => log.add('logOut');

  /// Set to fail asking for prices: [StoreOfflineException] for no
  /// connection.
  Object? offersFailure;

  /// Holds the prices, or the purchase, until completed.
  Completer<void>? offersGate;
  Completer<void>? buyGate;

  @override
  Future<List<StoreOffer>> offers({String? userId}) async {
    log.add('offers as ${userId ?? 'nobody'}');
    await offersGate?.future;
    final failure = offersFailure;
    if (failure != null) throw failure;
    return offerList;
  }

  @override
  Future<PurchaseOutcome> buy(Sku sku, {String? userId}) async {
    log.add('buy ${sku.id} as ${userId ?? 'nobody'}');
    await buyGate?.future;
    onBuy?.call();
    if (next is PurchaseCompleted && sku == Sku.proLifetime) ownsPro = true;
    return next;
  }

  @override
  Future<Set<Sku>> restore({String? userId}) async {
    log.add('restore as ${userId ?? 'nobody'}');
    if (owned.contains(Sku.proLifetime)) ownsPro = true;
    return owned;
  }

  @override
  Future<bool> ownsProHere() async {
    ownsProCalls++;
    log.add('ownsProHere');
    return ownsPro;
  }
}
