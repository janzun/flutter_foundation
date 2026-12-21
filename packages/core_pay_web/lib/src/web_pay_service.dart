import 'dart:async';

import 'package:core_pay_base/core_pay_base.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'adapters/creem_web_adapter.dart';
import 'adapters/paddle_web_adapter.dart';
import 'adapters/web_pay_adapter.dart';
import 'models/web_pay_models.dart';

/// Web payment service implementing [BasePayService] with simultaneous
/// Creem and Paddle Billing v2 overlay modal checkouts.
class WebPayService extends BasePayService {
  WebPayConfig _config;
  final Map<WebPayProvider, WebPayAdapter> _adapters;
  StreamSubscription<AuthState>? _authSubscription;

  WebPayService({
    required super.appId,
    required super.supabaseClient,
    WebPayConfig config = const WebPayConfig(),
    super.debug = kDebugMode,
    Map<WebPayProvider, WebPayAdapter>? adapters,
  })  : _config = config,
        _adapters = adapters ??
            <WebPayProvider, WebPayAdapter>{
              WebPayProvider.creem: CreemWebAdapter(),
              WebPayProvider.paddle: PaddleWebAdapter(),
            };

  /// Active Web payment configuration.
  WebPayConfig get config => _config;

  /// Updates the reserved Cloudflare Worker (`api_hub`) session creator at runtime.
  void setSessionCreator(WebCheckoutSessionCreator creator) {
    _config = WebPayConfig(
      defaultProvider: _config.defaultProvider,
      creem: _config.creem,
      paddle: _config.paddle,
      sessionCreator: creator,
      entitlementChecker: _config.entitlementChecker,
      entitlementPollInterval: _config.entitlementPollInterval,
      entitlementPollTimeout: _config.entitlementPollTimeout,
      jsBridgeName: _config.jsBridgeName,
    );
  }

  /// Resolves the provider for a given [product], preferring `store_params['provider']`.
  WebPayProvider resolveProvider(ProductInfo product) {
    final raw = product.storeParams['provider'];
    if (raw is String) {
      final parsed = WebPayProvider.tryParse(raw);
      if (parsed != null) return parsed;
    }
    return _config.defaultProvider;
  }

  /// Returns the adapter instance for [provider].
  WebPayAdapter adapterFor(WebPayProvider provider) {
    final adapter = _adapters[provider];
    if (adapter == null) {
      throw StateError('No WebPayAdapter registered for provider: ${provider.name}');
    }
    return adapter;
  }

  @override
  Future<void> initialize({required String apiKey}) async {
    final effectiveConfig = _mergeApiKey(apiKey);
    _config = effectiveConfig;

    // Initialize both Creem and Paddle adapters independently so they coexist cleanly.
    final creemAdapter = _adapters[WebPayProvider.creem];
    if (creemAdapter != null &&
        (_config.creem != null || _config.defaultProvider == WebPayProvider.creem)) {
      await creemAdapter.initialize(_config);
    }

    final paddleAdapter = _adapters[WebPayProvider.paddle];
    if (paddleAdapter != null &&
        (_config.paddle != null || _config.defaultProvider == WebPayProvider.paddle)) {
      await paddleAdapter.initialize(_config);
    }

    await _authSubscription?.cancel();
    _authSubscription = supabaseClient.auth.onAuthStateChange.listen((data) {
      if (data.event == AuthChangeEvent.signedOut) {
        activeEntitlementNotifier.value = false;
      } else if (data.event == AuthChangeEvent.signedIn) {
        unawaited(syncActiveEntitlement());
      }
    });

    if (supabaseClient.auth.currentUser != null) {
      unawaited(syncActiveEntitlement());
    }
  }

  WebPayConfig _mergeApiKey(String apiKey) {
    if (apiKey.isEmpty) return _config;
    final currentPaddle = _config.paddle;
    final shouldApplyToPaddle = currentPaddle != null
        ? (currentPaddle.clientToken == null || currentPaddle.clientToken!.isEmpty)
        : _config.defaultProvider == WebPayProvider.paddle;
    if (!shouldApplyToPaddle) return _config;

    return WebPayConfig(
      defaultProvider: _config.defaultProvider,
      creem: _config.creem,
      paddle: PaddleWebConfig(
        clientToken: apiKey,
        sandbox: currentPaddle?.sandbox ?? debug,
        theme: currentPaddle?.theme,
        locale: currentPaddle?.locale,
        variant: currentPaddle?.variant,
      ),
      sessionCreator: _config.sessionCreator,
      entitlementChecker: _config.entitlementChecker,
      entitlementPollInterval: _config.entitlementPollInterval,
      entitlementPollTimeout: _config.entitlementPollTimeout,
      jsBridgeName: _config.jsBridgeName,
    );
  }

  @override
  Future<List<ProductInfo>> enrichStoreProducts(
    List<ProductInfo> products,
  ) async {
    return products.map((product) {
      final params = product.storeParams;
      final localizedPrice = params['localized_price'] as String?;
      final rawPrice = params['price'];
      final currency = params['currency'] as String?;
      return product.copyWith(
        localizedPrice:
            (localizedPrice != null && localizedPrice.isNotEmpty)
                ? localizedPrice
                : product.localizedPrice,
        price: rawPrice is num ? rawPrice.toDouble() : product.price,
        currency:
            (currency != null && currency.isNotEmpty)
                ? currency
                : product.currency,
      );
    }).toList();
  }

  @override
  Future<bool> syncActiveEntitlement() async {
    try {
      final active = await _queryActiveEntitlement();
      if (activeEntitlementNotifier.value != active) {
        activeEntitlementNotifier.value = active;
      }
      return active;
    } catch (e, stack) {
      debugPrint('WebPayService.syncActiveEntitlement() failed: $e\n$stack');
      return activeEntitlementNotifier.value;
    }
  }

  Future<bool> _queryActiveEntitlement({
    ProductInfo? product,
    WebCheckoutOutcome? outcome,
  }) async {
    final customChecker = _config.entitlementChecker;
    if (customChecker != null) {
      return customChecker(product, outcome ?? WebCheckoutOutcome.completed());
    }

    final user = supabaseClient.auth.currentUser;
    if (user == null) return false;

    final userRow = await supabaseClient
        .schema(schema)
        .from('users')
        .select('id')
        .eq('app_id', appId)
        .eq('supabase_uid', user.id)
        .maybeSingle();

    final userId = userRow?['id'] as String?;
    if (userId == null || userId.isEmpty) return false;

    final rows = await supabaseClient
        .schema(schema)
        .from('user_entitlements')
        .select('id, expire_at')
        .eq('app_id', appId)
        .eq('user_id', userId)
        .eq('status', 'active')
        .limit(20);

    final now = DateTime.now().toUtc();
    for (final row in rows) {
      final expireRaw = row['expire_at'] as String?;
      if (expireRaw == null || expireRaw.isEmpty) return true;
      final expireAt = DateTime.tryParse(expireRaw);
      if (expireAt == null || expireAt.toUtc().isAfter(now)) return true;
    }
    return false;
  }

  @override
  Future<PayResult> purchase(ProductInfo product) async {
    final creator = _config.sessionCreator;
    if (creator == null) {
      return PayResult.failed(
        'Web checkout session creator is not configured yet. '
        'Wire api_hub Cloudflare Worker API via WebPayConfig.sessionCreator.',
        productCode: product.code,
      );
    }

    final provider = resolveProvider(product);
    try {
      final user = supabaseClient.auth.currentUser;
      final session = await creator(
        WebCheckoutRequest(
          provider: provider,
          appId: appId,
          product: product,
          userId: user?.id,
          accessToken: supabaseClient.auth.currentSession?.accessToken,
          customerEmail: user?.email,
          metadata: Map<String, dynamic>.from(product.storeParams),
          debug: debug,
        ),
      );
      return await openCheckout(session, product: product);
    } catch (e, stack) {
      debugPrint(
        'WebPayService.purchase(product: ${product.code}, provider: ${provider.name}) failed: $e\n$stack',
      );
      return PayResult.failed(e.toString(), productCode: product.code);
    }
  }

  /// Opens a top-level Creem or Paddle overlay modal directly from a pre-created [session].
  Future<PayResult> openCheckout(
    WebCheckoutSession session, {
    ProductInfo? product,
  }) async {
    final adapter = adapterFor(session.provider);
    if (!adapter.isInitialized) {
      await adapter.initialize(_config);
    }

    final outcome = await adapter.openCheckout(session, _config);
    switch (outcome.status) {
      case WebCheckoutOutcomeStatus.cancelled:
        return PayResult.cancelled(productCode: product?.code);
      case WebCheckoutOutcomeStatus.failed:
        return PayResult.failed(
          outcome.errorMessage ?? 'Web checkout failed',
          productCode: product?.code,
        );
      case WebCheckoutOutcomeStatus.completed:
        final confirmed = await _waitForEntitlement(
          product: product,
          outcome: outcome,
        );
        if (confirmed) {
          activeEntitlementNotifier.value = true;
          onEntitlementsChanged?.call();
          return PayResult.success(
            channelTransactionId: outcome.transactionId,
            productCode: product?.code,
          );
        }
        onEntitlementsChanged?.call();
        return PayResult(
          status: PayStatus.pending,
          channelTransactionId: outcome.transactionId,
          productCode: product?.code,
          errorMessage:
              'Payment submitted; waiting for webhook entitlement sync.',
        );
    }
  }

  Future<bool> _waitForEntitlement({
    ProductInfo? product,
    required WebCheckoutOutcome outcome,
  }) async {
    final deadline = DateTime.now().add(_config.entitlementPollTimeout);
    while (true) {
      try {
        final active = await _queryActiveEntitlement(
          product: product,
          outcome: outcome,
        );
        if (active) return true;
      } catch (e) {
        debugPrint('WebPayService entitlement check attempt failed: $e');
      }

      if (DateTime.now().isAfter(deadline)) {
        return false;
      }
      await Future<void>.delayed(_config.entitlementPollInterval);
    }
  }

  @override
  Future<PayResult> restorePurchases() async {
    try {
      final active = await syncActiveEntitlement();
      if (!active) {
        return PayResult.failed('No active purchases found');
      }
      onEntitlementsChanged?.call();
      return PayResult.success();
    } catch (e, stack) {
      debugPrint('WebPayService.restorePurchases() failed: $e\n$stack');
      return PayResult.failed(e.toString());
    }
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _authSubscription = null;
    for (final adapter in _adapters.values) {
      adapter.dispose();
    }
    super.dispose();
  }
}
