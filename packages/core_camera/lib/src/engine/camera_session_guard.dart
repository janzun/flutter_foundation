import 'dart:async';
import 'package:flutter/services.dart';
import '../model/camera_types.dart';

const MethodChannel _kSessionChannel = MethodChannel('com.core.camera/methods');

/// 单会话全局互斥锁与权限状态机
///
/// 核心职责：
/// 1. 串行化所有硬件会话切换（initialize / dispose / switchCamera），杜绝双会话黑屏与崩溃
/// 2. 提供跨端统一的权限检测、请求与跳转系统设置页引导
class CameraSessionGuard {
  CameraSessionGuard._();

  static final CameraSessionGuard instance = CameraSessionGuard._();

  Future<void> _serialQueue = Future<void>.value();
  Future<void> Function()? _activeDisposer;
  Object? _activeToken;

  /// 当前是否有活跃会话
  bool get hasActiveSession => _activeToken != null;

  /// 将硬件会话操作排入全局串行互斥队列
  Future<T> runExclusive<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serialQueue = _serialQueue.catchError((_) {}).then((_) async {
      try {
        final result = await action();
        if (!completer.isCompleted) {
          completer.complete(result);
        }
      } catch (e, st) {
        if (!completer.isCompleted) {
          completer.completeError(e, st);
        }
      }
    });
    return completer.future;
  }

  /// 抢占并初始化新会话：若存在旧会话则先串行释放，再执行新会话初始化
  Future<T> acquireAndInitialize<T>({
    required Object token,
    required Future<T> Function() onInitialize,
    required Future<void> Function() onDispose,
  }) {
    return runExclusive(() async {
      if (_activeDisposer != null && !identical(_activeToken, token)) {
        try {
          await _activeDisposer!();
        } catch (_) {}
        _activeDisposer = null;
        _activeToken = null;
      }

      final result = await onInitialize();
      _activeToken = token;
      _activeDisposer = onDispose;
      return result;
    });
  }

  /// 串行释放指定会话（仅释放仍持有活跃所有权的会话，防止被抢占的旧页面误杀新会话）
  Future<void> releaseSession({
    required Object token,
    required Future<void> Function() onDispose,
  }) {
    return runExclusive(() async {
      if (!identical(_activeToken, token)) {
        return;
      }
      try {
        await onDispose();
      } finally {
        if (identical(_activeToken, token)) {
          _activeToken = null;
          _activeDisposer = null;
        }
      }
    });
  }

  /// 检测当前相机权限状态
  static Future<CameraPermissionStatus> checkPermission() async {
    try {
      final raw = await _kSessionChannel.invokeMethod<String>('checkPermission');
      return CameraPermissionStatus.fromString(raw);
    } on PlatformException catch (e) {
      throw CameraException(e.code, e.message);
    }
  }

  /// 请求相机权限
  static Future<CameraPermissionStatus> requestPermission() async {
    try {
      final raw = await _kSessionChannel.invokeMethod<String>('requestPermission');
      return CameraPermissionStatus.fromString(raw);
    } on PlatformException catch (e) {
      throw CameraException(e.code, e.message);
    }
  }

  /// 跳转系统应用权限设置页
  static Future<bool> openAppSettings() async {
    try {
      final ok = await _kSessionChannel.invokeMethod<bool>('openAppSettings');
      return ok ?? false;
    } on PlatformException {
      return false;
    }
  }
}
