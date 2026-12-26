import 'package:core_pay_web/core_pay_web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeBridge implements WebCheckoutBridge {
  int initCreemCalls = 0;
  int initPaddleCalls = 0;
  int openCreemCalls = 0;
  int openPaddleCalls = 0;
  final List<WebPayProvider> closedProviders = [];

  WebCheckoutOutcome creemOutcome = WebCheckoutOutcome.completed(
    transactionId: 'creem_tx_1',
  );
  WebCheckoutOutcome paddleOutcome = WebCheckoutOutcome.completed(
    transactionId: 'paddle_tx_1',
  );

  @override
  Future<void> initCreem({
    required String bridgeName,
    required CreemWebConfig config,
  }) async {
    initCreemCalls++;
  }

  @override
  Future<void> initPaddle({
    required String bridgeName,
    required PaddleWebConfig config,
  }) async {
    initPaddleCalls++;
  }

  @override
  Future<WebCheckoutOutcome> openCreemCheckout({
    required String bridgeName,
    required WebCheckoutSession session,
    required CreemWebConfig config,
  }) async {
    openCreemCalls++;
    return creemOutcome;
  }

  @override
  Future<WebCheckoutOutcome> openPaddleCheckout({
    required String bridgeName,
    required WebCheckoutSession session,
    required PaddleWebConfig config,
  }) async {
    openPaddleCalls++;
    return paddleOutcome;
  }

  @override
  void closeCheckout({
    required String bridgeName,
    required WebPayProvider provider,
  }) {
    closedProviders.add(provider);
  }
}

void main() {
  late SupabaseClient fakeClient;
  late _FakeBridge fakeBridge;

  setUp(() {
    fakeClient = SupabaseClient(
      'https://example.supabase.co',
      'anon-key-placeholder',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    fakeBridge = _FakeBridge();
  });

  tearDown(() {
    Pay.dispose();
  });

  ProductInfo makeProduct({
    String code = 'vip_monthly_web',
    Map<String, dynamic> storeParams = const {},
  }) =>
      ProductInfo(
        code: code,
        group: 'subscription',
        type: ProductType.subscription,
        billingCycle: BillingCycle.monthly,
        storeProductId: 'prod_123',
        storeParams: storeParams,
      );

  test('coexists Creem and Paddle and routes by storeParams provider', () async {
    final requestedProviders = <WebPayProvider>[];
    var entitlementReady = true;
    var changedCount = 0;

    final service = WebPayService(
      appId: 'app-uuid',
      supabaseClient: fakeClient,
      adapters: {
        WebPayProvider.creem: CreemWebAdapter(bridge: fakeBridge),
        WebPayProvider.paddle: PaddleWebAdapter(bridge: fakeBridge),
      },
      config: WebPayConfig(
        defaultProvider: WebPayProvider.creem,
        creem: const CreemWebConfig(testMode: true),
        paddle: const PaddleWebConfig(clientToken: 'test_token', sandbox: true),
        entitlementPollInterval: const Duration(milliseconds: 5),
        entitlementPollTimeout: const Duration(milliseconds: 50),
        entitlementChecker: (_, _) async => entitlementReady,
        sessionCreator: (req) async {
          requestedProviders.add(req.provider);
          if (req.provider == WebPayProvider.creem) {
            return const WebCheckoutSession(
              provider: WebPayProvider.creem,
              checkoutUrl: 'https://checkout.creem.io/test_123',
            );
          }
          return const WebCheckoutSession(
            provider: WebPayProvider.paddle,
            transactionId: 'txn_123',
          );
        },
      ),
    );
    service.onEntitlementsChanged = () => changedCount++;

    await service.initialize(apiKey: '');
    expect(fakeBridge.initCreemCalls, 1);
    expect(fakeBridge.initPaddleCalls, 1);

    final creemRes = await service.purchase(
      makeProduct(storeParams: const {'provider': 'creem'}),
    );
    expect(creemRes.status, PayStatus.success);
    expect(creemRes.channelTransactionId, 'creem_tx_1');
    expect(fakeBridge.openCreemCalls, 1);
    expect(fakeBridge.openPaddleCalls, 0);

    final paddleRes = await service.purchase(
      makeProduct(
        code: 'vip_annual_web',
        storeParams: const {'provider': 'paddle'},
      ),
    );
    expect(paddleRes.status, PayStatus.success);
    expect(paddleRes.channelTransactionId, 'paddle_tx_1');
    expect(fakeBridge.openCreemCalls, 1);
    expect(fakeBridge.openPaddleCalls, 1);

    expect(requestedProviders, [WebPayProvider.creem, WebPayProvider.paddle]);
    expect(changedCount, 2);
    expect(service.hasActiveEntitlement.value, isTrue);

    service.dispose();
    expect(fakeBridge.closedProviders, [
      WebPayProvider.creem,
      WebPayProvider.paddle,
    ]);
  });

  test('returns failed when sessionCreator is not wired yet', () async {
    final service = WebPayService(
      appId: 'app-uuid',
      supabaseClient: fakeClient,
      adapters: {
        WebPayProvider.creem: CreemWebAdapter(bridge: fakeBridge),
        WebPayProvider.paddle: PaddleWebAdapter(bridge: fakeBridge),
      },
    );

    final res = await service.purchase(makeProduct());
    expect(res.status, PayStatus.failed);
    expect(res.errorMessage, contains('api_hub'));
    service.dispose();
  });

  test('returns pending when payment succeeds but webhook entitlement times out',
      () async {
    final service = WebPayService(
      appId: 'app-uuid',
      supabaseClient: fakeClient,
      adapters: {
        WebPayProvider.creem: CreemWebAdapter(bridge: fakeBridge),
        WebPayProvider.paddle: PaddleWebAdapter(bridge: fakeBridge),
      },
      config: WebPayConfig(
        entitlementPollInterval: const Duration(milliseconds: 5),
        entitlementPollTimeout: const Duration(milliseconds: 20),
        entitlementChecker: (_, _) async => false,
        sessionCreator: (req) async => const WebCheckoutSession(
          provider: WebPayProvider.creem,
          checkoutUrl: 'https://checkout.creem.io/test_pending',
        ),
      ),
    );

    final res = await service.purchase(makeProduct());
    expect(res.status, PayStatus.pending);
    expect(res.channelTransactionId, 'creem_tx_1');
    service.dispose();
  });

  test('maps cancelled and failed overlay outcomes correctly', () async {
    fakeBridge.creemOutcome = WebCheckoutOutcome.cancelled();
    fakeBridge.paddleOutcome = WebCheckoutOutcome.failed('Card declined');

    final service = WebPayService(
      appId: 'app-uuid',
      supabaseClient: fakeClient,
      adapters: {
        WebPayProvider.creem: CreemWebAdapter(bridge: fakeBridge),
        WebPayProvider.paddle: PaddleWebAdapter(bridge: fakeBridge),
      },
      config: WebPayConfig(
        creem: const CreemWebConfig(testMode: true),
        paddle: const PaddleWebConfig(clientToken: 'test_token'),
        sessionCreator: (req) async => req.provider == WebPayProvider.creem
            ? const WebCheckoutSession(
                provider: WebPayProvider.creem,
                checkoutUrl: 'https://checkout.creem.io/test_cancel',
              )
            : const WebCheckoutSession(
                provider: WebPayProvider.paddle,
                transactionId: 'txn_fail',
              ),
      ),
    );

    final cancelled = await service.purchase(makeProduct());
    expect(cancelled.status, PayStatus.cancelled);

    final failed = await service.purchase(
      makeProduct(storeParams: const {'provider': 'paddle'}),
    );
    expect(failed.status, PayStatus.failed);
    expect(failed.errorMessage, 'Card declined');
    service.dispose();
  });

  test('enrichStoreProducts fills optional fallback price fields from storeParams',
      () async {
    final service = WebPayService(
      appId: 'app-uuid',
      supabaseClient: fakeClient,
      adapters: {
        WebPayProvider.creem: CreemWebAdapter(bridge: fakeBridge),
        WebPayProvider.paddle: PaddleWebAdapter(bridge: fakeBridge),
      },
    );

    final enriched = await service.enrichStoreProducts([
      makeProduct(
        storeParams: const {
          'provider': 'paddle',
          'localized_price': r'$9.99',
          'price': 9.99,
          'currency': 'USD',
        },
      ),
    ]);

    expect(enriched.single.localizedPrice, r'$9.99');
    expect(enriched.single.price, 9.99);
    expect(enriched.single.currency, 'USD');
    service.dispose();
  });

  test('restorePurchases syncs active entitlement status', () async {
    var active = false;
    final service = WebPayService(
      appId: 'app-uuid',
      supabaseClient: fakeClient,
      config: WebPayConfig(
        entitlementChecker: (_, _) async => active,
      ),
    );

    final none = await service.restorePurchases();
    expect(none.status, PayStatus.failed);

    active = true;
    final restored = await service.restorePurchases();
    expect(restored.status, PayStatus.success);
    expect(service.hasActiveEntitlement.value, isTrue);
    service.dispose();
  });

  test('WebCheckoutSession.fromJson parses Worker envelope payload', () {
    final session = WebCheckoutSession.fromJson(
      const {
        'code': 0,
        'data': {
          'provider': 'paddle',
          'transaction_id': 'txn_999',
          'customer_email': 'user@example.com',
          'custom_data': {'app_id': 'app-1'},
        },
      },
      provider: WebPayProvider.creem,
    );

    expect(session.provider, WebPayProvider.paddle);
    expect(session.transactionId, 'txn_999');
    expect(session.customerEmail, 'user@example.com');
    expect(session.customData['app_id'], 'app-1');
  });

  test('stub bridge safely reports non-web unsupported error', () async {
    final stub = createWebCheckoutBridge();
    final res = await stub.openCreemCheckout(
      bridgeName: 'CorePayWebBridge',
      session: const WebCheckoutSession(
        provider: WebPayProvider.creem,
        checkoutUrl: 'https://checkout.creem.io/test',
      ),
      config: const CreemWebConfig(),
    );
    expect(res.status, WebCheckoutOutcomeStatus.failed);
    expect(res.errorMessage, contains('Flutter Web'));
  });

  test('enrichStoreProducts safely handles malformed store_params and numeric strings',
      () async {
    final service = WebPayService(
      appId: 'app-uuid',
      supabaseClient: fakeClient,
      adapters: {
        WebPayProvider.creem: CreemWebAdapter(bridge: fakeBridge),
        WebPayProvider.paddle: PaddleWebAdapter(bridge: fakeBridge),
      },
    );
    addTearDown(service.dispose);

    final enriched = await service.enrichStoreProducts([
      makeProduct(
        storeParams: const {
          'provider': 'paddle',
          'localized_price': 123,
          'price': '19.99',
          'currency': ['USD'],
        },
      ),
    ]);

    expect(enriched.single.price, 19.99);
    expect(enriched.single.localizedPrice, '');
    expect(enriched.single.currency, '');
  });

  test('PaddleWebAdapter does not mark initialized when clientToken is missing',
      () async {
    final adapter = PaddleWebAdapter(bridge: fakeBridge);
    await adapter.initialize(const WebPayConfig(
      paddle: PaddleWebConfig(clientToken: ''),
    ));
    expect(adapter.isInitialized, isFalse);
  });

  test('dispose during entitlement polling aborts cleanly without throwing',
      () async {
    fakeBridge.creemOutcome =
        WebCheckoutOutcome.completed(transactionId: 'tx_abort');
    var pollCount = 0;

    final service = WebPayService(
      appId: 'app-uuid',
      supabaseClient: fakeClient,
      adapters: {
        WebPayProvider.creem: CreemWebAdapter(bridge: fakeBridge),
        WebPayProvider.paddle: PaddleWebAdapter(bridge: fakeBridge),
      },
      config: WebPayConfig(
        creem: const CreemWebConfig(testMode: true),
        entitlementPollInterval: const Duration(milliseconds: 50),
        entitlementPollTimeout: const Duration(seconds: 5),
        sessionCreator: (_) async => const WebCheckoutSession(
          provider: WebPayProvider.creem,
          checkoutUrl: 'https://checkout.creem.io/abort',
        ),
        entitlementChecker: (_, _) async {
          pollCount++;
          return false;
        },
      ),
    );

    final purchaseFuture = service.purchase(makeProduct());
    await Future<void>.delayed(const Duration(milliseconds: 80));
    service.dispose();

    final res = await purchaseFuture;
    expect(res.status, PayStatus.pending);
    expect(pollCount, lessThan(10));
  });
}
