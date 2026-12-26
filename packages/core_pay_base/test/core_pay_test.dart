import 'package:flutter_test/flutter_test.dart';
import 'package:core_pay_base/core_pay_base.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakePayService extends BasePayService {
  bool shouldThrowOnInit = false;
  int purchaseCalls = 0;

  _FakePayService({
    required super.appId,
    required super.supabaseClient,
  });

  @override
  Future<void> initialize({required String apiKey}) async {
    if (shouldThrowOnInit) {
      throw StateError('init failed');
    }
  }

  void emitActive(bool active) => setActiveEntitlement(active);

  @override
  Future<PayResult> purchase(ProductInfo product) {
    return runGuardedTransaction(() async {
      purchaseCalls++;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      setActiveEntitlement(true);
      onEntitlementsChanged?.call();
      return PayResult.success(productCode: product.code);
    }, productCode: product.code);
  }

  @override
  Future<PayResult> restorePurchases() {
    return runGuardedTransaction(() async => PayResult.success());
  }
}

void main() {
  group('Core Pay Models & Contracts Test', () {
    test('ProductInfo serialization & deserialization with minimal contract', () {
      final json = {
        'code': 'vip_monthly_ios',
        'group': 'subscription',
        'type': 'subscription',
        'billing_cycle': 'monthly',
        'store_product_id': 'com.rtt.vip.monthly',
        'store_params': {'offer_id': 'intro_discount'},
        'localized_price': '\$4.99',
        'price': 4.99,
        'currency': 'USD',
      };

      final product = ProductInfo.fromJson(json);

      expect(product.code, equals('vip_monthly_ios'));
      expect(product.group, equals('subscription'));
      expect(product.type, equals(ProductType.subscription));
      expect(product.billingCycle, equals(BillingCycle.monthly));
      expect(product.storeProductId, equals('com.rtt.vip.monthly'));
      expect(product.storeParams['offer_id'], equals('intro_discount'));
      expect(product.localizedPrice, equals('\$4.99'));
      expect(product.price, equals(4.99));
      expect(product.currency, equals('USD'));

      final serialized = product.toJson();
      expect(serialized['type'], equals('subscription'));
      expect(serialized['billing_cycle'], equals('monthly'));
      expect(serialized['group'], equals('subscription'));
      expect(serialized['store_product_id'], equals('com.rtt.vip.monthly'));
    });

    test('ProductInfo handles consumable and non_consumable types', () {
      const consumable = ProductInfo(
        code: 'points_100',
        group: 'points',
        type: ProductType.consumable,
        storeProductId: 'com.rtt.points.100',
      );
      expect(consumable.type, equals(ProductType.consumable));
      expect(consumable.toJson()['type'], equals('consumable'));

      const nonConsumable = ProductInfo(
        code: 'lifetime_vip',
        group: 'subscription',
        type: ProductType.nonConsumable,
        billingCycle: BillingCycle.lifetime,
        storeProductId: 'com.rtt.vip.lifetime',
      );
      expect(nonConsumable.type, equals(ProductType.nonConsumable));
      expect(nonConsumable.toJson()['type'], equals('non_consumable'));
    });

    test('PayResult factory methods', () {
      final success = PayResult.success(
        channelTransactionId: 'tx_123456',
        productCode: 'vip_monthly_ios',
      );
      expect(success.status, equals(PayStatus.success));
      expect(success.channelTransactionId, equals('tx_123456'));
      expect(success.productCode, equals('vip_monthly_ios'));

      final cancelled = PayResult.cancelled(productCode: 'vip_monthly_ios');
      expect(cancelled.status, equals(PayStatus.cancelled));

      final failed = PayResult.failed('Network timeout', productCode: 'vip_monthly_ios');
      expect(failed.status, equals(PayStatus.failed));
      expect(failed.errorMessage, equals('Network timeout'));
      expect(failed.isFailure, isTrue);
      expect(success.isSuccess, isTrue);
      expect(cancelled.isCancelled, isTrue);

      final pending = PayResult.pending(productCode: 'vip_monthly_ios');
      expect(pending.isPending, isTrue);
    });
  });

  group('Pay Facade Lifecycle & Re-entrancy Tests', () {
    test('hasActiveEntitlement listener persists across initialize, updates, and dispose', () async {
      final client = SupabaseClient('https://example.supabase.co', 'anon');
      addTearDown(client.dispose);
      addTearDown(Pay.dispose);

      final observed = <bool>[];
      void listener() => observed.add(Pay.hasActiveEntitlement.value);

      // Subscribe BEFORE Pay.initialize()
      Pay.hasActiveEntitlement.addListener(listener);
      addTearDown(() => Pay.hasActiveEntitlement.removeListener(listener));
      expect(Pay.hasActiveEntitlement.value, isFalse);

      var callbackCount = 0;
      Pay.onEntitlementsChanged = () => callbackCount++;

      final service = _FakePayService(appId: 'app-1', supabaseClient: client);
      await Pay.initialize(service: service, apiKey: 'key');

      service.emitActive(true);
      expect(Pay.hasActiveEntitlement.value, isTrue);
      expect(observed, [true]);

      // Concurrent purchase is blocked by re-entrancy guard
      const prod = ProductInfo(
        code: 'vip',
        group: 'subscription',
        type: ProductType.subscription,
        storeProductId: 'com.test.vip',
      );
      final results = await Future.wait([
        Pay.purchase(prod),
        Pay.purchase(prod),
      ]);
      expect(results.where((r) => r.isSuccess).length, 1);
      expect(results.where((r) => r.isFailure).length, 1);
      expect(service.purchaseCalls, 1);
      expect(callbackCount, 1);

      // Failed re-init rolls back cleanly without destroying existing active instance
      final broken = _FakePayService(appId: 'app-1', supabaseClient: client)
        ..shouldThrowOnInit = true;
      await expectLater(
        Pay.initialize(service: broken, apiKey: 'bad'),
        throwsA(isA<StateError>()),
      );
      expect(broken.isDisposed, isTrue);
      expect(Pay.isInitialized, isTrue);

      Pay.dispose();
      expect(Pay.isInitialized, isFalse);
      expect(Pay.hasActiveEntitlement.value, isFalse);
      expect(observed, [true, false]);
      // Listener removal in tearDown must NOT throw after Pay.dispose()
    });
  });
}
