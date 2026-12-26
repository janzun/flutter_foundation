import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 全局免 Context 轻提示与加载遮罩工具类
class ToastUtil {
  ToastUtil._();

  /// 供 MaterialApp.router 挂载的 ScaffoldMessengerKey
  static final GlobalKey<ScaffoldMessengerState> messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  /// 供 MaterialApp.router 挂载的 NavigatorKey（用于弹窗与阻塞式 Loading）
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  static Route<void>? _loadingRoute;
  static NavigatorState? _loadingNavigator;

  /// 展示悬浮 SnackBar 轻提示
  ///
  /// - [message]: 提示文案
  /// - [isError]: 是否为错误提醒（控制背景主色）
  /// - [duration]: 停留时长，默认 2 秒
  static void show(
    String message, {
    bool isError = false,
    Duration duration = const Duration(seconds: 2),
  }) {
    final state = messengerKey.currentState;
    if (state == null) return;

    // 轻微触觉反馈
    HapticFeedback.lightImpact();

    // 移除已有 SnackBar 防重叠堆积
    state.removeCurrentSnackBar();

    state.showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
        behavior: SnackBarBehavior.floating,
        backgroundColor: isError ? Colors.redAccent.shade700 : Colors.black87,
        duration: duration,
        elevation: 4,
        margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
    );
  }

  /// 成功轻提示
  static void success(String message) {
    show(message, isError: false);
  }

  /// 错误轻提示
  static void error(String message) {
    show(message, isError: true);
  }

  /// 显示全屏阻塞式 Loading
  static void showLoading({String message = '加载中...'}) {
    final navigator = navigatorKey.currentState;
    if (navigator == null || _loadingRoute != null) return;

    final route = DialogRoute<void>(
      context: navigator.context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 24,
                vertical: 20,
              ),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 32,
                    height: 32,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  ),
                  if (message.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      message,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );

    _loadingRoute = route;
    _loadingNavigator = navigator;
    navigator.push(route);

    route.popped.whenComplete(() {
      if (identical(_loadingRoute, route)) {
        _loadingRoute = null;
        _loadingNavigator = null;
      }
    });
  }

  /// 关闭全屏阻塞式 Loading（精准移除 Loading 路由本身，杜绝同帧竞态与误关业务弹窗）
  static void hideLoading() {
    final route = _loadingRoute;
    final navigator = _loadingNavigator;
    _loadingRoute = null;
    _loadingNavigator = null;

    if (route != null && navigator != null && navigator.mounted && route.isActive) {
      navigator.removeRoute(route);
    }
  }
}
