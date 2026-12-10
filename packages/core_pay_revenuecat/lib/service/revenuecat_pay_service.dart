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

  RevenueCatPayService({
    required super.appId,
    required super.supabaseClient,
    super.debug = kDebugMode,
  });

  void _updateActiveEntitlement(CustomerInfo info) {
    final active = info.entitlements.active.isNotEmpty;
    if (activeEntitlementNotifier.value != active) {
      activeEntitlementNotifier.value = active;
    }
  }

  @override
  Future<bool> syncActiveEntitlement() async {
    try {
      final info = await Purchases.getCustomerInfo();
      _updateActiveEntitlement(info);
    } catch (e, stack) {
      debugPrint('RevenueCatPayService.syncActiveEntitlement() failed: $e\n$stack');
    }
    return activeEntitlementNotifier.value;
  }

  @override
  Future<void> initialize({
    required String apiKey,
  }) async {
    try {
      if (debug) {
        await Purchases.setLogLevel(LogLevel.debug);
      }
      final configuration = PurchasesConfiguration(apiKey);
      final currentUserId = supabaseClient.auth.currentUser?.id;
      if (currentUserId != null && currentUserId.isNotEmpty) {
        configuration.appUserID = currentUserId;
      }
      await Purchases.configure(configuration);
      await Purchases.setAttributes(<String, String>{
        'app_id': appId,
        'debug': debug.toString(),
      });
      try {
        _updateActiveEntitlement(await Purchases.getCustomerInfo());
      } catch (_) {}

      await _authSubscription?.cancel();
      _authSubscription =
          supabaseClient.auth.onAuthStateChange.listen((data) async {
        if (data.event == AuthChangeEvent.signedOut) {
          activeEntitlementNotifier.value = false;
          try {
            if (!await Purchases.isAnonymous) {
              await Purchases.logOut();
            }
          } catch (err, st) {
            debugPrint('RevenueCat Purchases.logOut() failed: $err\n$st');
          }
          return;
        }
        final uid = data.session?.user.id;
        if (uid != null && uid.isNotEmpty) {
          try {
            final loginRes = await Purchases.logIn(uid);
            _updateActiveEntitlement(loginRes.customerInfo);
            await Purchases.setAttributes(<String, String>{
              'app_id': appId,
              'debug': debug.toString(),
            });
          } catch (err, st) {
            debugPrint('RevenueCat Purchases.logIn($uid) failed: $err\n$st');
          }
        }
      });

      Purchases.addCustomerInfoUpdateListener((customerInfo) {
        _updateActiveEntitlement(customerInfo);
        onEntitlementsChanged?.call();
      });
    } catch (e, stack) {
      debugPrint(
        'RevenueCatPayService.initialize(apiKey: $apiKey) failed. Error: $e\n$stack',
      );
      rethrow;
    }
  }

  @override
  Future<List<ProductInfo>> enrichStoreProducts(
    List<ProductInfo> products,
  ) async {
    if (products.isEmpty || (!Platform.isIOS && !Platform.isAndroid)) {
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

      final List<StoreProduct> storeProducts = [];
      if (subIds.isNotEmpty) {
        storeProducts.addAll(await Purchases.getProducts(
          subIds,
          productCategory: ProductCategory.subscription,
        ));
      }
      if (nonSubIds.isNotEmpty) {
        storeProducts.addAll(await Purchases.getProducts(
          nonSubIds,
          productCategory: ProductCategory.nonSubscription,
        ));
      }

      final storeMap = {for (var p in storeProducts) p.identifier: p};
      if (debug) {
        debugPrint(
          '[Pay.fetchProducts] RevenueCat returned ${storeProducts.length} store products: ${storeProducts.map((e) => '${e.identifier}(${e.priceString})').toList()}',
        );
      }

      return products.map((p) {
        final sp = storeMap[p.storeProductId];
        if (sp == null) {
          if (debug) {
            debugPrint(
              '[Pay.fetchProducts] ⚠️ store product NOT found in storeMap for storeProductId=${p.storeProductId}',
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

  /// 确保延迟匿名登录后，RevenueCat 的 appUserID 与当前 supabase_uid 严格一致
  Future<void> _ensureRevenueCatUserSynced() async {
    final uid = supabaseClient.auth.currentUser?.id;
    if (uid != null && uid.isNotEmpty) {
      final currentRcId = await Purchases.appUserID;
      if (currentRcId != uid) {
        final loginRes = await Purchases.logIn(uid);
        _updateActiveEntitlement(loginRes.customerInfo);
        await Purchases.setAttributes(<String, String>{
          'app_id': appId,
          'debug': debug.toString(),
        });
      }
    }
  }

  @override
  Future<PayResult> purchase(ProductInfo product) async {
    try {
      await _ensureRevenueCatUserSynced();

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
      if (storeProducts.isEmpty) {
        return PayResult.failed(
          'Product not available in Store: ${product.storeProductId}',
          productCode: product.code,
        );
      }

      final purchaseResult = await Purchases.purchase(
        PurchaseParams.storeProduct(storeProducts.first),
      );

      _updateActiveEntitlement(purchaseResult.customerInfo);
      onEntitlementsChanged?.call();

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
  Future<PayResult> restorePurchases() async {
    try {
      await _ensureRevenueCatUserSynced();

      final customerInfo = await Purchases.restorePurchases();
      _updateActiveEntitlement(customerInfo);
      final hasActive = customerInfo.entitlements.active.isNotEmpty ||
          customerInfo.activeSubscriptions.isNotEmpty ||
          customerInfo.nonSubscriptionTransactions.isNotEmpty;

      if (!hasActive) {
        return PayResult.failed('No active purchases found');
      }

      onEntitlementsChanged?.call();

      return PayResult.success();
    } catch (e, stack) {
      debugPrint(
        'RevenueCatPayService.restorePurchases() failed. Error: $e\n$stack',
      );
      return PayResult.failed(e.toString());
    }
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _authSubscription = null;
    super.dispose();
  }
}
