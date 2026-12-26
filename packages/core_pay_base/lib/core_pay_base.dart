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
  static Future<void> initialize({
    required BasePayService service,
    required String apiKey,
  }) async {
    final previousInit = _pendingInit;
    final future = _doInitialize(
      previousInit: previousInit,
      service: service,
      apiKey: apiKey,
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
  }

  /// 是否已初始化
  static bool get isInitialized => _instance != null;

  /// 获取商品列表 (支持按业务分组 [group] 过滤，不传则返回当前平台全部上架商品)
  static Future<List<ProductInfo>> fetchProducts({String? group}) =>
      _impl.fetchProducts(group: group);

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
