import 'dart:async';
import 'dart:io';

import 'package:core_pay_base/core_pay_base.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 基于 RevenueCat SDK 的跨平台支付实现
class RevenueCatPayService extends BasePayService {
  StreamSubscription<AuthState>? _authSubscription;
  CustomerInfoUpdateListener? _customerInfoListener;
  Future<void> _identityQueue = Future<void>.value();
  int _authEpoch = 0;
  DateTime? _lastEntitlementCallbackAt;
  bool _suppressInitialListenerReplay = false;

  RevenueCatPayService({
    required super.appId,
    required super.supabaseClient,
    super.debug = kDebugMode,
    super.productCacheStorage,
    super.productCacheTtl,
  });

  void _updateActiveEntitlement(CustomerInfo info) {
    if (isDisposed) return;
    setActiveEntitlement(info.entitlements.active.isNotEmpty);
  }

  void _notifyEntitlementsChanged() {
    if (isDisposed) return;
    final now = DateTime.now();
    if (_lastEntitlementCallbackAt != null &&
        now.difference(_lastEntitlementCallbackAt!) <
            const Duration(milliseconds: 500)) {
      return;
    }
    _lastEntitlementCallbackAt = now;
    onEntitlementsChanged?.call();
  }

  /// 串行化所有 RevenueCat 身份切换（logIn / logOut / 购买前校验），杜绝竞态错绑
  Future<T> _enqueueIdentityOp<T>(Future<T> Function() op) {
    final completer = Completer<T>();
    _identityQueue = _identityQueue.catchError((_) {}).then((_) async {
      try {
        completer.complete(await op());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  @override
  Future<bool> syncActiveEntitlement() async {
    if (isDisposed) return false;
    try {
      final info = await Purchases.getCustomerInfo();
      _updateActiveEntitlement(info);
    } catch (e, stack) {
      debugPrint('RevenueCatPayService.syncActiveEntitlement() failed: $e\n$stack');
    }
    return isDisposed ? false : activeEntitlementNotifier.value;
  }

  @override
  Future<void> initialize({
    required String apiKey,
  }) async {
    try {
      if (debug) {
        await Purchases.setLogLevel(LogLevel.debug);
      }
      final currentUserId = supabaseClient.auth.currentUser?.id;
      final alreadyConfigured = await Purchases.isConfigured;
      if (!alreadyConfigured) {
        final configuration = PurchasesConfiguration(apiKey);
        if (currentUserId != null && currentUserId.isNotEmpty) {
          configuration.appUserID = currentUserId;
        }
        await Purchases.configure(configuration);
      } else {
        await _syncIdentityWithCurrentUser();
      }

      await Purchases.setAttributes(<String, String>{
        'app_id': appId,
      });
      try {
        _updateActiveEntitlement(await Purchases.getCustomerInfo());
      } catch (_) {}

      await _authSubscription?.cancel();
      _authSubscription = supabaseClient.auth.onAuthStateChange.listen(
        (data) {
          if (isDisposed) return;
          final eventEpoch = ++_authEpoch;
          if (data.event == AuthChangeEvent.signedOut) {
            setActiveEntitlement(false);
            unawaited(_enqueueIdentityOp(() async {
              if (isDisposed || eventEpoch != _authEpoch) return;
              try {
                if (!await Purchases.isAnonymous) {
                  await Purchases.logOut();
                }
              } catch (err, st) {
                debugPrint('RevenueCat Purchases.logOut() failed: $err\n$st');
              }
            }));
            return;
          }

          // 仅在登录或初始会话事件时同步身份，避免 tokenRefreshed 频繁重复调用 logIn
          if (data.event != AuthChangeEvent.signedIn &&
              data.event != AuthChangeEvent.initialSession &&
              data.event != AuthChangeEvent.userUpdated) {
            return;
          }

          final uid = data.session?.user.id;
          if (uid != null && uid.isNotEmpty) {
            unawaited(_enqueueIdentityOp(() async {
              if (isDisposed ||
                  eventEpoch != _authEpoch ||
                  supabaseClient.auth.currentUser?.id != uid) {
                return;
              }
              try {
                final currentRcId = await Purchases.appUserID;
                if (currentRcId != uid) {
                  final loginRes = await Purchases.logIn(uid);
                  if (!isDisposed &&
                      eventEpoch == _authEpoch &&
                      supabaseClient.auth.currentUser?.id == uid) {
                    _updateActiveEntitlement(loginRes.customerInfo);
                  }
                }
                await Purchases.setAttributes(<String, String>{
                  'app_id': appId,
                });
              } catch (err, st) {
                debugPrint('RevenueCat Purchases.logIn failed: $err\n$st');
              }
            }));
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          debugPrint(
            'RevenueCatPayService auth stream error (handled): $error\n$stackTrace',
          );
        },
      );

      if (_customerInfoListener != null) {
        Purchases.removeCustomerInfoUpdateListener(_customerInfoListener!);
      }
      _suppressInitialListenerReplay = true;
      _customerInfoListener = (CustomerInfo customerInfo) {
        if (isDisposed) return;
        _updateActiveEntitlement(customerInfo);
        if (_suppressInitialListenerReplay) return;
        _notifyEntitlementsChanged();
      };
      Purchases.addCustomerInfoUpdateListener(_customerInfoListener!);
      _suppressInitialListenerReplay = false;
    } catch (e, stack) {
      debugPrint(
        'RevenueCatPayService.initialize failed. Error: $e\n$stack',
      );
      rethrow;
    }
  }

  bool get _isSupportedStorePlatform {
    if (kIsWeb) return false;
    return Platform.isIOS || Platform.isAndroid || Platform.isMacOS;
  }

  String _expectedStoreIdentifier(ProductInfo product) {
    final basePlanId = product.storeParams['base_plan_id']?.toString().trim();
    if (!kIsWeb &&
        Platform.isAndroid &&
        product.type == ProductType.subscription &&
        basePlanId != null &&
        basePlanId.isNotEmpty &&
        !product.storeProductId.contains(':')) {
      return '${product.storeProductId}:$basePlanId';
    }
    return product.storeProductId;
  }

  StoreProduct? _matchStoreProduct(
    ProductInfo product,
    List<StoreProduct> candidates,
  ) {
    final expectedId = _expectedStoreIdentifier(product);
    for (final sp in candidates) {
      if (sp.identifier == expectedId) return sp;
    }
    for (final sp in candidates) {
      if (sp.identifier == product.storeProductId) return sp;
    }
    return null;
  }

  @override
  Future<List<ProductInfo>> enrichStoreProducts(
    List<ProductInfo> products,
  ) async {
    if (products.isEmpty || !_isSupportedStorePlatform) {
      return products;
    }

    try {
      final subIds = products
          .where((p) =>
              p.type == ProductType.subscription &&
              p.storeProductId.isNotEmpty)
          .map((p) => p.storeProductId)
          .toSet()
          .toList();

      final nonSubIds = products
          .where((p) =>
              p.type != ProductType.subscription &&
              p.storeProductId.isNotEmpty)
          .map((p) => p.storeProductId)
          .toSet()
          .toList();

      if (debug) {
        debugPrint(
          '[Pay.fetchProducts] querying RevenueCat: subIds=$subIds, nonSubIds=$nonSubIds',
        );
      }

      final futures = <Future<List<StoreProduct>>>[
        if (subIds.isNotEmpty)
          Purchases.getProducts(
            subIds,
            productCategory: ProductCategory.subscription,
          ),
        if (nonSubIds.isNotEmpty)
          Purchases.getProducts(
            nonSubIds,
            productCategory: ProductCategory.nonSubscription,
          ),
      ];
      final results =
          futures.isEmpty ? const <List<StoreProduct>>[] : await Future.wait(futures);
      final List<StoreProduct> storeProducts = [
        for (final batch in results) ...batch,
      ];

      if (debug) {
        debugPrint(
          '[Pay.fetchProducts] RevenueCat returned ${storeProducts.length} store products: ${storeProducts.map((e) => '${e.identifier}(${e.priceString})').toList()}',
        );
      }

      return products.map((p) {
        final sp = _matchStoreProduct(p, storeProducts);
        if (sp == null) {
          if (debug) {
            debugPrint(
              '[Pay.fetchProducts] ⚠️ store product NOT found for storeProductId=${p.storeProductId}',
            );
          }
          return p;
        }
        return p.copyWith(
          localizedPrice: sp.priceString,
          price: sp.price,
          currency: sp.currencyCode,
        );
      }).toList();
    } catch (storeError, storeStack) {
      debugPrint(
        'RevenueCatPayService.enrichStoreProducts failed: $storeError\n$storeStack',
      );
      rethrow;
    }
  }

  /// 确保 RevenueCat appUserID 与当前 Supabase 会话严格一致（未登录时确保 RC 处于匿名态防止错绑上一位用户）
  Future<void> _syncIdentityWithCurrentUser() {
    return _enqueueIdentityOp(() async {
      if (isDisposed) return;
      final uid = supabaseClient.auth.currentUser?.id;
      if (uid != null && uid.isNotEmpty) {
        final currentRcId = await Purchases.appUserID;
        if (currentRcId != uid) {
          final loginRes = await Purchases.logIn(uid);
          if (!isDisposed && supabaseClient.auth.currentUser?.id == uid) {
            _updateActiveEntitlement(loginRes.customerInfo);
          }
          await Purchases.setAttributes(<String, String>{
            'app_id': appId,
          });
        }
      } else {
        if (!await Purchases.isAnonymous) {
          await Purchases.logOut();
          setActiveEntitlement(false);
        }
      }
    });
  }

  @override
  Future<PayResult> purchase(ProductInfo product) {
    return runGuardedTransaction(
      () => _purchaseInternal(product),
      productCode: product.code,
    );
  }

  Future<PayResult> _purchaseInternal(ProductInfo product) async {
    try {
      await _syncIdentityWithCurrentUser();

      final category = product.type == ProductType.subscription
          ? ProductCategory.subscription
          : ProductCategory.nonSubscription;

      if (debug) {
        debugPrint(
          '[Pay.purchase] code=${product.code}, type=${product.type.name}, billingCycle=${product.billingCycle.name}, storeProductId=${product.storeProductId}, category=${category.name}',
        );
      }

      final storeProducts = await Purchases.getProducts(
        [product.storeProductId],
        productCategory: category,
      );
      if (debug) {
        debugPrint(
          '[Pay.purchase] Purchases.getProducts returned ${storeProducts.length} items',
        );
      }
      final matchedProduct = _matchStoreProduct(product, storeProducts);
      if (matchedProduct == null) {
        return PayResult.failed(
          'Product not available in Store: ${_expectedStoreIdentifier(product)}',
          productCode: product.code,
        );
      }

      final purchaseResult = await Purchases.purchase(
        PurchaseParams.storeProduct(matchedProduct),
      );

      _updateActiveEntitlement(purchaseResult.customerInfo);
      _notifyEntitlementsChanged();

      return PayResult.success(
        productCode: product.code,
        channelTransactionId:
            purchaseResult.storeTransaction.transactionIdentifier,
      );
    } on PlatformException catch (pe) {
      final errorCode = PurchasesErrorHelper.getErrorCode(pe);
      if (debug) {
        debugPrint(
          '[Pay.purchase] PlatformException: errorCode=${errorCode.name}, message=${pe.message}',
        );
      }
      if (errorCode == PurchasesErrorCode.purchaseCancelledError) {
        return PayResult.cancelled(productCode: product.code);
      }
      if (errorCode == PurchasesErrorCode.paymentPendingError) {
        return PayResult.pending(
          productCode: product.code,
          errorMessage: pe.message ?? 'Payment is pending store approval',
        );
      }
      return PayResult.failed(
        pe.message ?? 'Purchase failed: ${errorCode.name}',
        productCode: product.code,
      );
    } catch (e, stack) {
      debugPrint(
        'RevenueCatPayService.purchase(product: ${product.code}) failed. Error: $e\n$stack',
      );
      return PayResult.failed(e.toString(), productCode: product.code);
    }
  }

  @override
  Future<PayResult> restorePurchases() {
    return runGuardedTransaction(_restorePurchasesInternal);
  }

  Future<PayResult> _restorePurchasesInternal() async {
    try {
      await _syncIdentityWithCurrentUser();

      final customerInfo = await Purchases.restorePurchases();
      _updateActiveEntitlement(customerInfo);
      // 仅以有效权益或有效订阅为准，排除已核销/已退款的历史消耗品交易记录
      final hasActive = customerInfo.entitlements.active.isNotEmpty ||
          customerInfo.activeSubscriptions.isNotEmpty;

      if (!hasActive) {
        return PayResult.failed('No active purchases found');
      }

      _notifyEntitlementsChanged();

      return PayResult.success();
    } on PlatformException catch (pe) {
      final errorCode = PurchasesErrorHelper.getErrorCode(pe);
      if (errorCode == PurchasesErrorCode.purchaseCancelledError) {
        return PayResult.cancelled();
      }
      if (errorCode == PurchasesErrorCode.paymentPendingError) {
        return PayResult.pending(
          errorMessage: pe.message ?? 'Restore is pending confirmation',
        );
      }
      return PayResult.failed(pe.message ?? 'Restore failed: ${errorCode.name}');
    } catch (e, stack) {
      debugPrint(
        'RevenueCatPayService.restorePurchases() failed. Error: $e\n$stack',
      );
      return PayResult.failed(e.toString());
    }
  }

  @override
  void dispose() {
    _authEpoch++;
    _authSubscription?.cancel();
    _authSubscription = null;
    if (_customerInfoListener != null) {
      Purchases.removeCustomerInfoUpdateListener(_customerInfoListener!);
      _customerInfoListener = null;
    }
    super.dispose();
  }
}
