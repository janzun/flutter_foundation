import 'dart:async';

import 'package:flutter/foundation.dart';
import '../model/pay_result.dart';
import '../model/product_info.dart';
import '../service/base_pay_service.dart';

export 'model/product_info.dart';
export 'model/pay_result.dart';
export 'service/base_pay_service.dart';

/// 全局统一支付中枢门面 (Pay)
class Pay {
  Pay._();

  static BasePayService? _instance;
  static VoidCallback? _onEntitlementsChanged;
  static VoidCallback? _serviceEntitlementListener;
  static Future<void>? _pendingInit;
  static ProductCacheStorage? _productCacheStorage;

  /// 配置全局本地持久化商品缓存存储（可在 [initialize] 之前注册，使冷启动 0ms 即可同步读取）。
  static void configureProductCache(ProductCacheStorage? storage) {
    _productCacheStorage = storage;
  }

  /// 当前已注册的全局商品持久化缓存存储（供渠道包构造 service 时自动继承）
  static ProductCacheStorage? get productCacheStorage => _productCacheStorage;

  /// 由 Pay 门面持久持有的响应式权益状态（永不销毁，安全跨 initialize / dispose 生命周期）
  static final ValueNotifier<bool> _entitlementNotifier = ValueNotifier<bool>(false);

  static BasePayService get _impl {
    if (_instance == null) {
      throw StateError('Pay 尚未初始化，请先调用 Pay.initialize()');
    }
    return _instance!;
  }

  /// 商店本地已核验的有效权益响应式状态（未初始化时安全返回 false，初始化后自动联动）
  static ValueListenable<bool> get hasActiveEntitlement => _entitlementNotifier;

  /// 主动向商店同步当前本地已核验权益状态
  static Future<bool> syncActiveEntitlement() async =>
      _instance == null ? false : _impl.syncActiveEntitlement();

  /// 资产可能发生变动的全局回调 (购买成功/恢复成功/渠道后台推送；支持在 initialize 前预先注册)
  static VoidCallback? get onEntitlementsChanged => _onEntitlementsChanged;
  static set onEntitlementsChanged(VoidCallback? callback) {
    _onEntitlementsChanged = callback;
    _instance?.onEntitlementsChanged = callback;
  }

  static void _detachCurrentServiceListener() {
    final current = _instance;
    final listener = _serviceEntitlementListener;
    if (current != null && listener != null && !current.isDisposed) {
      current.hasActiveEntitlement.removeListener(listener);
    }
    _serviceEntitlementListener = null;
  }

  static void _attachServiceListener(BasePayService service) {
    void listener() {
      final val = service.hasActiveEntitlement.value;
      if (_entitlementNotifier.value != val) {
        _entitlementNotifier.value = val;
      }
    }

    _serviceEntitlementListener = listener;
    service.hasActiveEntitlement.addListener(listener);
    listener();
  }

  /// 初始化全局支付单例（需传入具体的渠道实现 [service]；先完成新实例初始化再原子替换，失败回滚释放）
  ///
  /// [preloadProducts] 默认为 `true`：初始化完成后自动在后台静默预加载商品目录与商店本地化价格。
  static Future<void> initialize({
    required BasePayService service,
    required String apiKey,
    bool preloadProducts = true,
  }) async {
    final previousInit = _pendingInit;
    final future = _doInitialize(
      previousInit: previousInit,
      service: service,
      apiKey: apiKey,
      preloadProducts: preloadProducts,
    );
    _pendingInit = future;
    try {
      await future;
    } finally {
      if (identical(_pendingInit, future)) {
        _pendingInit = null;
      }
    }
  }

  static Future<void> _doInitialize({
    required Future<void>? previousInit,
    required BasePayService service,
    required String apiKey,
    required bool preloadProducts,
  }) async {
    if (previousInit != null) {
      try {
        await previousInit;
      } catch (_) {}
    }

    if (_onEntitlementsChanged != null) {
      service.onEntitlementsChanged = _onEntitlementsChanged;
    }

    try {
      await service.initialize(apiKey: apiKey);
    } catch (_) {
      service.dispose();
      rethrow;
    }

    final previous = _instance;
    _detachCurrentServiceListener();
    _instance = service;
    _attachServiceListener(service);

    if (previous != null && !identical(previous, service)) {
      previous.dispose();
    }

    if (preloadProducts) {
      unawaited(service.preloadProducts());
    }
  }

  /// 是否已初始化
  static bool get isInitialized => _instance != null;

  /// 内存商品缓存是否新鲜有效
  static bool get isProductCacheFresh =>
      _instance != null && _instance!.isProductCacheFresh;

  /// 同步获取最佳可用商品缓存（未初始化前也可安全读取 [configureProductCache] 注入的持久化快照）。
  static List<ProductInfo> getCachedProducts({String? group}) {
    if (_instance != null) {
      return _instance!.getCachedProducts(group: group);
    }
    return BasePayService.readPersistedProducts(
      _productCacheStorage,
      group: group,
    );
  }

  /// 静默预加载商品与商店本地化价格（内置并发去重；未初始化时安全返回空列表）。
  static Future<List<ProductInfo>> preloadProducts({bool force = false}) {
    if (_instance == null) return Future.value(const []);
    return _instance!.preloadProducts(force: force);
  }

  /// 获取商品列表 (支持按业务分组 [group] 过滤，默认命中新鲜缓存；传 `forceRefresh: true` 强制刷新)
  static Future<List<ProductInfo>> fetchProducts({
    String? group,
    bool forceRefresh = false,
  }) =>
      _impl.fetchProducts(group: group, forceRefresh: forceRefresh);

  /// 唤起购买指定商品
  static Future<PayResult> purchase(ProductInfo product) =>
      _impl.purchase(product);

  /// 恢复购买记录
  static Future<PayResult> restorePurchases() => _impl.restorePurchases();

  /// 释放支付服务资源
  static void dispose() {
    _detachCurrentServiceListener();
    _instance?.dispose();
    _instance = null;
    if (_entitlementNotifier.value) {
      _entitlementNotifier.value = false;
    }
  }
}
