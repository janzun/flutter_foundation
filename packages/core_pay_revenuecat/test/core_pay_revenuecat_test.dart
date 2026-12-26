import 'package:core_pay_revenuecat/core_pay_revenuecat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('RevenueCatPayService can be constructed and disposed cleanly', () {
    final client = SupabaseClient('https://example.supabase.co', 'anon');
    addTearDown(client.dispose);

    final service = RevenueCatPayService(
      appId: 'app-rc',
      supabaseClient: client,
      debug: true,
    );
    expect(service.schema, 'common_test');
    expect(service.hasActiveEntitlement.value, isFalse);
    expect(service.isDisposed, isFalse);

    service.dispose();
    expect(service.isDisposed, isTrue);
    // Double dispose is safe
    service.dispose();
  });

  test('Pay facade re-exports PayResult status getters', () {
    final ok = PayResult.success(productCode: 'vip');
    final pending = PayResult.pending(productCode: 'vip');
    expect(ok.isSuccess, isTrue);
    expect(pending.isPending, isTrue);
  });
}
