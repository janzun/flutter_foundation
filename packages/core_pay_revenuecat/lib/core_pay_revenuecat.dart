import 'package:core_pay_base/core_pay_base.dart' as base;
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'service/revenuecat_pay_service.dart';

export 'package:core_pay_base/core_pay_base.dart' hide Pay;
export 'service/revenuecat_pay_service.dart';

/// RevenueCat 渠道专属统一支付门面（自动注入 [RevenueCatPayService]）
class Pay {
  Pay._();

  static VoidCallback? get onEntitlementsChanged =>
      base.Pay.onEntitlementsChanged;
  static set onEntitlementsChanged(VoidCallback? callback) {
    base.Pay.onEntitlementsChanged = callback;
  }

  /// 配置全局本地持久化商品缓存存储（可在 [initialize] 之前注册，使冷启动 0ms 即可同步读取）。
  static void configureProductCache(base.ProductCacheStorage? storage) =>
      base.Pay.configureProductCache(storage);

  /// 初始化全局支付单例（自动创建 [RevenueCatPayService]）
  ///
  /// [debug] 默认跟随 [kDebugMode]，仅控制 SDK 与业务调试日志（统一使用 `common` Schema）。
  /// [preloadProducts] 默认为 `true`：初始化完成后自动后台预加载商品目录与商店本地化价格。
  static Future<void> initialize({
    required SupabaseClient client,
    required String appId,
    required String apiKey,
    bool debug = kDebugMode,
    base.ProductCacheStorage? productCacheStorage,
    Duration productCacheTtl = const Duration(minutes: 30),
    bool preloadProducts = true,
  }) =>
      base.Pay.initialize(
        service: RevenueCatPayService(
          appId: appId,
          supabaseClient: client,
          debug: debug,
          productCacheStorage:
              productCacheStorage ?? base.Pay.productCacheStorage,
          productCacheTtl: productCacheTtl,
        ),
        apiKey: apiKey,
        preloadProducts: preloadProducts,
      );

  static bool get isInitialized => base.Pay.isInitialized;

  /// 内存商品缓存是否新鲜有效
  static bool get isProductCacheFresh => base.Pay.isProductCacheFresh;

  /// 同步获取最佳可用商品缓存（未初始化前也可安全读取持久化快照）
  static List<base.ProductInfo> getCachedProducts({String? group}) =>
      base.Pay.getCachedProducts(group: group);

  /// 静默预加载全量商品与商店本地化价格
  static Future<List<base.ProductInfo>> preloadProducts({bool force = false}) =>
      base.Pay.preloadProducts(force: force);

  /// 商店本地已核验的有效权益响应式状态
  static ValueListenable<bool> get hasActiveEntitlement =>
      base.Pay.hasActiveEntitlement;

  /// 主动向商店同步当前本地已核验权益状态
  static Future<bool> syncActiveEntitlement() =>
      base.Pay.syncActiveEntitlement();

  /// 获取商品列表 (支持按业务分组 [group] 过滤，默认命中新鲜缓存；传 `forceRefresh: true` 强制刷新)
  static Future<List<base.ProductInfo>> fetchProducts({
    String? group,
    bool forceRefresh = false,
  }) =>
      base.Pay.fetchProducts(group: group, forceRefresh: forceRefresh);

  /// 唤起购买指定商品
  static Future<base.PayResult> purchase(base.ProductInfo product) =>
      base.Pay.purchase(product);

  /// 恢复购买记录
  static Future<base.PayResult> restorePurchases() =>
      base.Pay.restorePurchases();

  static void dispose() => base.Pay.dispose();
}
