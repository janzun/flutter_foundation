import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../model/pay_result.dart';
import '../model/product_info.dart';

/// 可选本地持久化存储适配器（由宿主 App 通过 SpUtil / SharedPreferences 注入），
/// 让冷启动阶段在远程 SDK 初始化完成前即可 0ms 同步读出上一次商店本地化价格。
class ProductCacheStorage {
  final String? Function() readRaw;
  final void Function(String raw) writeRaw;
  final int Function()? readUpdatedAtMs;
  final void Function(int ms)? writeUpdatedAtMs;

  const ProductCacheStorage({
    required this.readRaw,
    required this.writeRaw,
    this.readUpdatedAtMs,
    this.writeUpdatedAtMs,
  });
}

/// 跨端通用支付核心服务抽象契约 (专注商品目录拉取、交易生命周期与商店交互)
abstract class BasePayService {
  /// 应用标识 UUID
  final String appId;

  /// Supabase 客户端 (用于从 common Schema 拉取商品目录)
  final SupabaseClient supabaseClient;

  /// 是否开启调试日志，默认取 [kDebugMode]（不再切换 Schema，统一读写 `common`）
  final bool debug;

  /// 可选本地持久化缓存存储
  final ProductCacheStorage? productCacheStorage;

  /// 内存商品缓存有效期（默认 30 分钟）
  final Duration productCacheTtl;

  List<ProductInfo>? _cachedProducts;
  int _cachedAtMs = 0;
  Future<List<ProductInfo>>? _inflightCatalogFetch;

  /// 当前激活的数据库 Schema（已收敛为单 `common` Schema）
  String get schema => 'common';

  /// 资产可能发生变动的全局回调 (购买成功/恢复成功/渠道后台推送)
  VoidCallback? onEntitlementsChanged;

  /// 商店本地已核验的有效非消耗/订阅权益状态通知器（供前端 0 秒即时响应）
  @protected
  final ValueNotifier<bool> activeEntitlementNotifier = ValueNotifier<bool>(false);

  bool _isDisposed = false;
  bool _isTransactionInFlight = false;

  /// 服务是否已释放
  bool get isDisposed => _isDisposed;

  /// 当前是否存在进行中的购买/恢复交易
  bool get isTransactionInFlight => _isTransactionInFlight;

  /// 安全写入权益状态（自动拦截 dispose 后的悬空写入）
  @protected
  void setActiveEntitlement(bool active) {
    if (_isDisposed) return;
    if (activeEntitlementNotifier.value != active) {
      activeEntitlementNotifier.value = active;
    }
  }

  /// 交易防重入互斥锁（防止双击 CTA 造成重复扣款或中断已打开的收银台）
  @protected
  Future<PayResult> runGuardedTransaction(
    Future<PayResult> Function() action, {
    String? productCode,
  }) async {
    if (_isDisposed) {
      return PayResult.failed('Payment service has been disposed', productCode: productCode);
    }
    if (_isTransactionInFlight) {
      return PayResult.failed(
        'Another payment transaction is already in progress',
        productCode: productCode,
      );
    }
    _isTransactionInFlight = true;
    try {
      return await action();
    } finally {
      _isTransactionInFlight = false;
    }
  }

  /// 商店本地已核验的有效非消耗/订阅权益响应式状态
  ValueListenable<bool> get hasActiveEntitlement => activeEntitlementNotifier;

  /// 主动向商店同步当前本地权益状态
  Future<bool> syncActiveEntitlement() async => activeEntitlementNotifier.value;

  BasePayService({
    required this.appId,
    required this.supabaseClient,
    this.debug = kDebugMode,
    this.productCacheStorage,
    this.productCacheTtl = const Duration(minutes: 30),
  });

  /// 内存商品缓存是否处于新鲜有效期内
  bool get isProductCacheFresh {
    if (_cachedProducts == null || _cachedProducts!.isEmpty) return false;
    final ageMs = DateTime.now().millisecondsSinceEpoch - _cachedAtMs;
    return ageMs >= 0 && ageMs < productCacheTtl.inMilliseconds;
  }

  /// 同步获取最佳可用商品缓存（内存优先，其次本地持久化快照），用于 0ms 秒开收银台。
  List<ProductInfo> getCachedProducts({String? group}) {
    List<ProductInfo> list;
    if (_cachedProducts != null && _cachedProducts!.isNotEmpty) {
      list = _cachedProducts!;
    } else {
      list = readPersistedProducts(productCacheStorage);
      if (list.isNotEmpty) {
        _cachedProducts = list;
        _cachedAtMs = productCacheStorage?.readUpdatedAtMs?.call() ?? 0;
      }
    }
    return _filterByGroup(list, group);
  }

  /// 清空内存商品缓存（切换账号/环境或单测时使用）
  void clearProductCache() {
    _cachedProducts = null;
    _cachedAtMs = 0;
  }

  /// 静默预加载全量商品与商店本地化价格（内置并发去重，失败吞吐不抛未捕获异常）。
  Future<List<ProductInfo>> preloadProducts({bool force = false}) async {
    try {
      return await fetchProducts(forceRefresh: force);
    } catch (e) {
      if (debug) {
        debugPrint('BasePayService.preloadProducts skipped: $e');
      }
      return const [];
    }
  }

  /// 静态辅助：从 [ProductCacheStorage] 同步反序列化持久化商品快照（供未初始化前冷启动秒读）。
  static List<ProductInfo> readPersistedProducts(
    ProductCacheStorage? storage, {
    String? group,
  }) {
    if (storage == null) return const [];
    try {
      final raw = storage.readRaw();
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final parsed = decoded
          .whereType<Map>()
          .map((e) => ProductInfo.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      return _filterByGroup(parsed, group);
    } catch (e) {
      debugPrint('BasePayService.readPersistedProducts failed: $e');
      return const [];
    }
  }

  static List<ProductInfo> _filterByGroup(
    List<ProductInfo> items,
    String? group,
  ) {
    if (group == null || group.isEmpty) return List.unmodifiable(items);
    return List.unmodifiable(items.where((p) => p.group == group));
  }

  void _saveProductCache(List<ProductInfo> products) {
    if (products.isEmpty) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _cachedProducts = List.unmodifiable(products);
    _cachedAtMs = nowMs;
    final storage = productCacheStorage;
    if (storage == null) return;
    try {
      storage.writeRaw(jsonEncode(products.map((p) => p.toJson()).toList()));
      storage.writeUpdatedAtMs?.call(nowMs);
    } catch (e) {
      debugPrint('BasePayService._saveProductCache failed: $e');
    }
  }

  /// 初始化支付 SDK 环境与渠道凭证
  Future<void> initialize({
    required String apiKey,
  });

  /// 获取商品配置列表 (支持按业务分组 [group] 过滤，不传则返回当前平台全部上架商品)
  ///
  /// 内置 30 分钟内存缓存与并发去重；传 `forceRefresh: true` 可强制刷新远端与商店价格。
  /// 采用模板方法：
  /// 1. 统一从 `common.products` 白名单拉取基础商品信息（不拉取服务端发权字段）；
  /// 2. 调用 [enrichStoreProducts] 钩子由具体渠道包补齐商店本地化价格。
  Future<List<ProductInfo>> fetchProducts({
    String? group,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && isProductCacheFresh) {
      return _filterByGroup(_cachedProducts!, group);
    }

    // 全量拉取（无 group）走并发去重并写双层缓存
    if (group == null || group.isEmpty) {
      if (_inflightCatalogFetch != null) {
        return _inflightCatalogFetch!;
      }
      final future = _fetchProductsFromRemote(group: null).then((list) {
        if (!_isDisposed && list.isNotEmpty) {
          _saveProductCache(list);
        }
        return list;
      });
      _inflightCatalogFetch = future.whenComplete(() {
        _inflightCatalogFetch = null;
      });
      return _inflightCatalogFetch!;
    }

    return _fetchProductsFromRemote(group: group);
  }

  Future<List<ProductInfo>> _fetchProductsFromRemote({String? group}) async {
    try {
      final platform = currentPlatform;
      var query = supabaseClient
          .schema(schema)
          .from('products')
          .select(
            'code, group, type, billing_cycle, store_product_id, store_params',
          )
          .eq('app_id', appId)
          .eq('platform', platform)
          .eq('is_active', true);

      if (group != null && group.isNotEmpty) {
        query = query.eq('group', group);
      }

      final response = await query.order('sort_order', ascending: true);
      final List<dynamic> rawList = response as List<dynamic>;
      final List<ProductInfo> products = [];

      for (final item in rawList) {
        final map = Map<String, dynamic>.from(item as Map);
        products.add(ProductInfo(
          code: (map['code'] as String).trim(),
          group: (map['group'] as String? ?? 'default').trim(),
          type: _parseProductType(map['type'] as String? ?? 'subscription'),
          billingCycle:
              _parseBillingCycle(map['billing_cycle'] as String? ?? 'one_off'),
          storeProductId: (map['store_product_id'] as String? ?? '').trim(),
          storeParams: Map<String, dynamic>.from(
            map['store_params'] as Map? ?? <String, dynamic>{},
          ),
        ));
      }

      return await enrichStoreProducts(products);
    } catch (e, stack) {
      debugPrint(
        'BasePayService.fetchProducts(appId: $appId, group: $group) failed. Error: $e\n$stack',
      );
      rethrow;
    }
  }

  /// 渠道扩展钩子：用于向应用商店（App Store / Google Play）补齐实时本地化价格
  @protected
  Future<List<ProductInfo>> enrichStoreProducts(List<ProductInfo> products) async =>
      products;

  /// 当前运行平台标识
  @protected
  String get currentPlatform {
    if (kIsWeb) return 'web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
        return 'ios';
      case TargetPlatform.android:
        return 'android';
      case TargetPlatform.macOS:
        return 'macos';
      case TargetPlatform.windows:
        return 'windows';
      default:
        return 'unknown';
    }
  }

  /// 唤起购买指定商品
  Future<PayResult> purchase(ProductInfo product);

  /// 恢复购买记录 (针对 iOS/Android 换机或重新安装)
  Future<PayResult> restorePurchases();

  /// 释放资源
  @mustCallSuper
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    activeEntitlementNotifier.dispose();
  }

  ProductType _parseProductType(String str) {
    switch (str) {
      case 'consumable':
        return ProductType.consumable;
      case 'non_consumable':
        return ProductType.nonConsumable;
      case 'subscription':
      default:
        return ProductType.subscription;
    }
  }

  BillingCycle _parseBillingCycle(String str) {
    switch (str) {
      case 'monthly':
        return BillingCycle.monthly;
      case 'annual':
        return BillingCycle.annual;
      case 'lifetime':
        return BillingCycle.lifetime;
      case 'one_off':
      default:
        return BillingCycle.oneOff;
    }
  }
}
