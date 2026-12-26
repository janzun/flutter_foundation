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
  int _authEpoch = 0;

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

    // 独立初始化各渠道适配器：单一渠道 CDN/脚本异常不得阻断其他渠道或登录态权益同步
    final creemAdapter = _adapters[WebPayProvider.creem];
    if (creemAdapter != null &&
        (_config.creem != null || _config.defaultProvider == WebPayProvider.creem)) {
      try {
        await creemAdapter.initialize(_config);
      } catch (e, stack) {
        debugPrint('WebPayService: Creem adapter init warning: $e\n$stack');
      }
    }

    final paddleAdapter = _adapters[WebPayProvider.paddle];
    if (paddleAdapter != null &&
        (_config.paddle != null || _config.defaultProvider == WebPayProvider.paddle)) {
      try {
        await paddleAdapter.initialize(_config);
      } catch (e, stack) {
        debugPrint('WebPayService: Paddle adapter init warning: $e\n$stack');
      }
    }

    await _authSubscription?.cancel();
    _authSubscription = supabaseClient.auth.onAuthStateChange.listen(
      (data) {
        if (isDisposed) return;
        _authEpoch++;
        if (data.event == AuthChangeEvent.signedOut) {
          setActiveEntitlement(false);
        } else if (data.event == AuthChangeEvent.signedIn) {
          unawaited(syncActiveEntitlement());
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        debugPrint(
          'WebPayService auth stream error (handled): $error\n$stackTrace',
        );
      },
    );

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
      final rawLocalized = params['localized_price'];
      final localizedPrice =
          rawLocalized is String ? rawLocalized.trim() : null;
      final rawPrice = params['price'];
      final double? parsedPrice = switch (rawPrice) {
        num n => n.toDouble(),
        String s => double.tryParse(s.trim()),
        _ => null,
      };
      final rawCurrency = params['currency'];
      final currency = rawCurrency is String ? rawCurrency.trim() : null;
      return product.copyWith(
        localizedPrice:
            (localizedPrice != null && localizedPrice.isNotEmpty)
                ? localizedPrice
                : product.localizedPrice,
        price: parsedPrice ?? product.price,
        currency:
            (currency != null && currency.isNotEmpty)
                ? currency
                : product.currency,
      );
    }).toList();
  }

  @override
  Future<bool> syncActiveEntitlement() async {
    if (isDisposed) return false;
    final startEpoch = _authEpoch;
    final startUid = supabaseClient.auth.currentUser?.id;
    try {
      final active = await _queryActiveEntitlement();
      if (!isDisposed &&
          startEpoch == _authEpoch &&
          supabaseClient.auth.currentUser?.id == startUid) {
        setActiveEntitlement(active);
      }
      return active;
    } catch (e, stack) {
      debugPrint('WebPayService.syncActiveEntitlement() failed: $e\n$stack');
      return isDisposed ? false : activeEntitlementNotifier.value;
    }
  }

  Future<bool> _queryActiveEntitlement({
    ProductInfo? product,
    WebCheckoutOutcome? outcome,
    DateTime? purchaseStartedAtUtc,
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

    final userId = userRow?['id']?.toString();
    if (userId == null || userId.isEmpty) return false;

    // 若携带了本次购买时间戳且当前购买为消耗品或老会员增购，优先核验本次交易时间后的权益更新
    final requireFreshUpdate = purchaseStartedAtUtc != null &&
        (product?.type == ProductType.consumable ||
            (!isDisposed && activeEntitlementNotifier.value));

    final rows = await supabaseClient
        .schema(schema)
        .from('user_entitlements')
        .select('id, expire_at, updated_at')
        .eq('app_id', appId)
        .eq('user_id', userId)
        .eq('status', 'active')
        .limit(20);

    final now = DateTime.now().toUtc();
    for (final row in rows) {
      final expireRaw = row['expire_at']?.toString();
      if (expireRaw != null && expireRaw.isNotEmpty) {
        final expireAt = DateTime.tryParse(expireRaw);
        // Fail-closed：畸形到期时间不得视作永久有效
        if (expireAt == null || !expireAt.toUtc().isAfter(now)) {
          continue;
        }
      }
      if (requireFreshUpdate) {
        final updatedRaw = row['updated_at']?.toString();
        final updatedAt =
            updatedRaw != null ? DateTime.tryParse(updatedRaw)?.toUtc() : null;
        if (updatedAt != null && updatedAt.isBefore(purchaseStartedAtUtc)) {
          continue;
        }
      }
      return true;
    }
    return false;
  }

  @override
  Future<PayResult> purchase(ProductInfo product) {
    return runGuardedTransaction(
      () => _purchaseInternal(product),
      productCode: product.code,
    );
  }

  Future<PayResult> _purchaseInternal(ProductInfo product) async {
    final creator = _config.sessionCreator;
    if (creator == null) {
      return PayResult.failed(
        'Web checkout session creator is not configured yet. '
        'Wire api_hub Cloudflare Worker API via WebPayConfig.sessionCreator.',
        productCode: product.code,
      );
    }

    final user = supabaseClient.auth.currentUser;
    final provider = resolveProvider(product);
    try {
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
      return await _openCheckoutInternal(session, product: product);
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
  }) {
    return runGuardedTransaction(
      () => _openCheckoutInternal(session, product: product),
      productCode: product?.code,
    );
  }

  Future<PayResult> _openCheckoutInternal(
    WebCheckoutSession session, {
    ProductInfo? product,
  }) async {
    final startEpoch = _authEpoch;
    final purchaseStartedAtUtc = DateTime.now().toUtc();
    final adapter = adapterFor(session.provider);
    if (!adapter.isInitialized) {
      await adapter.initialize(_config);
    }

    final outcome = await adapter.openCheckout(session, _config);
    if (isDisposed) {
      return PayResult.cancelled(productCode: product?.code);
    }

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
          startEpoch: startEpoch,
          purchaseStartedAtUtc: purchaseStartedAtUtc,
        );
        if (isDisposed || startEpoch != _authEpoch) {
          return PayResult.pending(
            channelTransactionId: outcome.transactionId,
            productCode: product?.code,
            errorMessage: 'Session changed while confirming payment.',
          );
        }
        if (confirmed) {
          setActiveEntitlement(true);
          onEntitlementsChanged?.call();
          return PayResult.success(
            channelTransactionId: outcome.transactionId,
            productCode: product?.code,
          );
        }
        onEntitlementsChanged?.call();
        return PayResult.pending(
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
    required int startEpoch,
    required DateTime purchaseStartedAtUtc,
  }) async {
    // 默认 Supabase 路径下若当前未登录，无需空轮询 15 秒，直接返回 false 进入 pending 态
    if (_config.entitlementChecker == null &&
        supabaseClient.auth.currentUser == null) {
      return false;
    }

    final safeInterval = _config.entitlementPollInterval <
            const Duration(milliseconds: 50)
        ? const Duration(milliseconds: 50)
        : _config.entitlementPollInterval;
    final deadline = DateTime.now().add(_config.entitlementPollTimeout);

    while (!isDisposed && startEpoch == _authEpoch) {
      try {
        final active = await _queryActiveEntitlement(
          product: product,
          outcome: outcome,
          purchaseStartedAtUtc: purchaseStartedAtUtc,
        ).timeout(const Duration(seconds: 5));
        if (active) return true;
      } catch (e) {
        debugPrint('WebPayService entitlement check attempt failed: $e');
      }

      if (isDisposed ||
          startEpoch != _authEpoch ||
          DateTime.now().isAfter(deadline)) {
        return false;
      }
      await Future<void>.delayed(safeInterval);
    }
    return false;
  }

  @override
  Future<PayResult> restorePurchases() {
    return runGuardedTransaction(() async {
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
    });
  }

  @override
  void dispose() {
    _authEpoch++;
    _authSubscription?.cancel();
    _authSubscription = null;
    for (final adapter in _adapters.values) {
      try {
        adapter.dispose();
      } catch (e) {
        debugPrint('WebPayService adapter dispose warning: $e');
      }
    }
    super.dispose();
  }
}
