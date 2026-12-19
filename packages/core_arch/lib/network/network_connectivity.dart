import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// 网络连通状态感知工具
class NetworkConnectivity {
  NetworkConnectivity._();

  static final Connectivity _connectivity = Connectivity();
  static final ValueNotifier<bool> _isOnlineNotifier = ValueNotifier<bool>(true);
  static StreamSubscription<List<ConnectivityResult>>? _subscription;
  static bool _initialized = false;

  /// 同步获取当前网络状态（需先调用 [initialize]，未初始化前默认为 true）
  static bool get isOnline => _isOnlineNotifier.value;

  /// 全局只读网络状态监听（供 UI 层 ValueListenableBuilder 直接订阅）
  static ValueListenable<bool> get isOnlineNotifier => _isOnlineNotifier;

  /// 初始化并开始监听全局网络状态变化（幂等，重复调用安全）
  static Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final results = await _connectivity.checkConnectivity();
      _updateOnline(_hasValidConnection(results));
      await _subscription?.cancel();
      _subscription = _connectivity.onConnectivityChanged.listen(
        (results) => _updateOnline(_hasValidConnection(results)),
      );
    } catch (_) {
      _updateOnline(true);
    }
  }

  /// 检查当前设备是否连接到可用网络（WiFi / 移动数据 / 以太网 / VPN）
  static Future<bool> get isConnected async {
    final results = await _connectivity.checkConnectivity();
    final connected = _hasValidConnection(results);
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
        .map(_hasValidConnection)
        .distinct();
  }

  static void _updateOnline(bool online) {
    if (_isOnlineNotifier.value != online) {
      _isOnlineNotifier.value = online;
    }
  }

  static bool _hasValidConnection(List<ConnectivityResult> results) {
    if (results.isEmpty) return false;
    for (final result in results) {
      if (result == ConnectivityResult.mobile ||
          result == ConnectivityResult.wifi ||
          result == ConnectivityResult.ethernet ||
          result == ConnectivityResult.vpn) {
        return true;
      }
    }
    return false;
  }

  static Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
    _initialized = false;
  }
}
