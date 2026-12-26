import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// 网络连通状态感知工具
class NetworkConnectivity {
  NetworkConnectivity._();

  static final Connectivity _connectivity = Connectivity();
  static final ValueNotifier<bool> _isOnlineNotifier = ValueNotifier<bool>(true);
  static StreamSubscription<List<ConnectivityResult>>? _subscription;
  static Future<void>? _initializingFuture;
  static int _generation = 0;
  static bool _initialized = false;

  /// 同步获取当前网络状态（需先调用 [initialize]，未初始化前默认为 true）
  static bool get isOnline => _isOnlineNotifier.value;

  /// 全局只读网络状态监听（供 UI 层 ValueListenableBuilder 直接订阅）
  static ValueListenable<bool> get isOnlineNotifier => _isOnlineNotifier;

  /// 初始化并开始监听全局网络状态变化（幂等，并发与重复调用安全）
  static Future<void> initialize() {
    if (_initialized) return Future.value();
    if (_initializingFuture != null) return _initializingFuture!;

    final gen = ++_generation;
    final future = _doInitialize(gen);
    _initializingFuture = future;
    return future;
  }

  static Future<void> _doInitialize(int gen) async {
    try {
      final results = await _connectivity.checkConnectivity();
      if (gen != _generation) return;
      _updateOnline(hasValidConnection(results));
      await _subscription?.cancel();
      if (gen != _generation) return;
      _subscription = _connectivity.onConnectivityChanged.listen(
        (results) => _updateOnline(hasValidConnection(results)),
        onError: (Object error, StackTrace stackTrace) {
          if (kDebugMode) {
            debugPrint('NetworkConnectivity stream error: $error');
          }
        },
      );
      _initialized = true;
    } catch (error) {
      if (kDebugMode) {
        debugPrint('NetworkConnectivity.initialize failed: $error');
      }
      if (gen == _generation) {
        _updateOnline(true);
      }
    } finally {
      if (gen == _generation) {
        _initializingFuture = null;
      }
    }
  }

  /// 检查当前设备是否连接到可用物理网络（WiFi / 移动数据 / 以太网）
  static Future<bool> get isConnected async {
    final results = await _connectivity.checkConnectivity();
    final connected = hasValidConnection(results);
    _updateOnline(connected);
    return connected;
  }

  /// 检查当前详细连接类型列表
  static Future<List<ConnectivityResult>> get currentStatus async {
    return await _connectivity.checkConnectivity();
  }

  /// 监听网络连通性变化流（true: 有网, false: 断网，已去重）
  static Stream<bool> get onConnectivityChanged {
    return _connectivity.onConnectivityChanged
        .map(hasValidConnection)
        .distinct();
  }

  static void _updateOnline(bool online) {
    if (_isOnlineNotifier.value != online) {
      _isOnlineNotifier.value = online;
    }
  }

  /// 仅将实际承载流量的底层接口判定为在线；VPN 虚拟接口不能单独代表有网。
  @visibleForTesting
  static bool hasValidConnection(List<ConnectivityResult> results) {
    if (results.isEmpty) return false;
    for (final result in results) {
      if (result == ConnectivityResult.mobile ||
          result == ConnectivityResult.wifi ||
          result == ConnectivityResult.ethernet) {
        return true;
      }
    }
    return false;
  }

  static Future<void> dispose() async {
    _generation++;
    _initializingFuture = null;
    await _subscription?.cancel();
    _subscription = null;
    _initialized = false;
  }
}
