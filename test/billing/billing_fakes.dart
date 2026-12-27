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
);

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
  FakePlanTermsApi({this.enforced = true, this.trialDays = 14});

  bool enforced;
  int trialDays;

  @override
  Future<PlanTermsAnswer> fetch() async => PlanTermsAnswer(
    enforced: enforced,
    trialDays: trialDays,
    freeNoteLimit: 20,
  );
}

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

  @override
  Future<List<StoreOffer>> offers({String? userId}) async {
    log.add('offers as ${userId ?? 'nobody'}');
    return offerList;
  }

  @override
  Future<PurchaseOutcome> buy(Sku sku, {String? userId}) async {
    log.add('buy ${sku.id} as ${userId ?? 'nobody'}');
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
