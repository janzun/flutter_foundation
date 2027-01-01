import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

/// 零外部依赖的通用付费墙商品缓存器（内存 TTL + 可选本地持久化 + 并发去重）。
///
/// 适用场景：启动时静默 `preload()` 预热商店商品与本地化价格，
/// 用户点击转化点时通过 `getCachedSync()` 0ms 秒开收银台，
/// 缓存过期时再走 stale-while-revalidate 后台刷新。
class PaywallProductCache<T> {
  final Future<List<T>> Function() fetcher;
  final Duration ttl;
  final Map<String, dynamic> Function(T item)? toJson;
  final T Function(Map<String, dynamic> json)? fromJson;
  final String? Function()? readRaw;
  final void Function(String raw)? writeRaw;
  final int Function()? readUpdatedAtMs;
  final void Function(int ms)? writeUpdatedAtMs;

  List<T>? _memoryItems;
  int _memoryUpdatedAtMs = 0;
  Future<List<T>>? _inflight;

  PaywallProductCache({
    required this.fetcher,
    this.ttl = const Duration(minutes: 30),
    this.toJson,
    this.fromJson,
    this.readRaw,
    this.writeRaw,
    this.readUpdatedAtMs,
    this.writeUpdatedAtMs,
  });

  bool get isFresh {
    if (_memoryItems == null || _memoryItems!.isEmpty) return false;
    final ageMs = DateTime.now().millisecondsSinceEpoch - _memoryUpdatedAtMs;
    return ageMs >= 0 && ageMs < ttl.inMilliseconds;
  }

  /// 同步读取最佳可用缓存（内存优先，其次本地持久化快照），用于 0ms 秒开收银台。
  List<T> getCachedSync() {
    if (_memoryItems != null && _memoryItems!.isNotEmpty) {
      return _memoryItems!;
    }
    if (readRaw == null || fromJson == null) return const [];
    try {
      final raw = readRaw!();
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final parsed = decoded
          .whereType<Map>()
          .map((e) => fromJson!(Map<String, dynamic>.from(e)))
          .toList();
      if (parsed.isNotEmpty) {
        _memoryItems = parsed;
        _memoryUpdatedAtMs = readUpdatedAtMs?.call() ?? 0;
      }
      return parsed;
    } catch (e) {
      debugPrint('PaywallProductCache.getCachedSync failed: $e');
      return const [];
    }
  }

  /// 预加载或强制刷新商品列表（内置并发去重，同时调用共享同一次网络请求）。
  Future<List<T>> preload({bool force = false}) {
    if (!force && isFresh) {
      return Future.value(_memoryItems!);
    }
    if (_inflight != null) return _inflight!;
    _inflight = _fetchAndSave().whenComplete(() {
      _inflight = null;
    });
    return _inflight!;
  }

  /// 清空内存缓存（单测或切换账号/环境时使用）。
  void clearMemory() {
    _memoryItems = null;
    _memoryUpdatedAtMs = 0;
  }

  Future<List<T>> _fetchAndSave() async {
    try {
      final items = await fetcher();
      if (items.isNotEmpty) {
        _save(items);
      }
      return items;
    } catch (e) {
      debugPrint('PaywallProductCache.preload failed: $e');
      return const [];
    }
  }

  void _save(List<T> items) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _memoryItems = items;
    _memoryUpdatedAtMs = nowMs;
    if (writeRaw == null || toJson == null) return;
    try {
      final encoded = jsonEncode(items.map((e) => toJson!(e)).toList());
      writeRaw!(encoded);
      writeUpdatedAtMs?.call(nowMs);
    } catch (e) {
      debugPrint('PaywallProductCache._save failed: $e');
    }
  }
}
