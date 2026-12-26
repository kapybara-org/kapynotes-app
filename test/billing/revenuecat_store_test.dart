import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/billing/purchase_store.dart';
import 'package:kapy_notes/billing/revenuecat_store.dart';
import 'package:purchases_flutter/purchases_flutter.dart' as rc;

/// The store's prices, asked of RevenueCat through its platform channel: a
/// store out of reach is offline (KAP-1007); any other refusal is not.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('purchases_flutter');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void answer(Object? Function(MethodCall call) reply) =>
      messenger.setMockMethodCallHandler(channel, (call) async => reply(call));

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  PlatformException failure(rc.PurchasesErrorCode code) =>
      PlatformException(code: '${code.index}', message: code.name);

  test('no connection while asking for prices is offline', () async {
    answer(
      (call) => switch (call.method) {
        'isConfigured' => true,
        'getProductInfo' => throw failure(rc.PurchasesErrorCode.networkError),
        _ => null,
      },
    );
    await expectLater(
      RevenueCatStore(apiKey: 'test').offers(),
      throwsA(isA<StoreOfflineException>()),
    );
  });

  test('no connection while signing the store in is offline too', () async {
    answer(
      (call) => switch (call.method) {
        'isConfigured' => true,
        'logIn' => throw failure(rc.PurchasesErrorCode.networkError),
        _ => null,
      },
    );
    await expectLater(
      RevenueCatStore(apiKey: 'test').offers(userId: 'user-1'),
      throwsA(isA<StoreOfflineException>()),
    );
  });

  test('a store that said no is not offline', () async {
    answer(
      (call) => switch (call.method) {
        'isConfigured' => true,
        'getProductInfo' => throw failure(
          rc.PurchasesErrorCode.storeProblemError,
        ),
        _ => null,
      },
    );
    await expectLater(
      RevenueCatStore(apiKey: 'test').offers(),
      throwsA(
        allOf(isA<PlatformException>(), isNot(isA<StoreOfflineException>())),
      ),
    );
  });
}
