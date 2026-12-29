import 'dart:async';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'model/analytics_event.dart';
import 'model/device_context.dart';
import 'model/event_names.dart';
import 'model/event_type.dart';
import 'service/device_collector.dart';
import 'service/event_queue.dart';
import 'service/session_manager.dart';

/// 埋点模块核心单例调度实现
class AnalyticsImpl with WidgetsBindingObserver {
  AnalyticsImpl._();

  static final AnalyticsImpl instance = AnalyticsImpl._();

  String? _appId;
  String? _userId;
  String? _currentPageName;
  bool _isDebug = kDebugMode;
  final Map<String, dynamic> _superProperties = {};

  DeviceContext? _deviceContext;
  EventQueue? _queue;
  Future<void>? _initializingFuture;

  static const String _prefKeyHasInstalled = 'core_analytics_has_installed';
  bool _errorHandlersRegistered = false;
  bool _isObserverAdded = false;
  bool _isInForeground = true;

  static final RegExp _emailPattern =
      RegExp(r'[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}');
  static final RegExp _bearerPattern =
      RegExp(r'Bearer\s+[A-Za-z0-9\-._~+/]+=*', caseSensitive: false);
  static final RegExp _querySecretPattern =
      RegExp(r'([?&](?:token|key|api_key|secret|password|auth|code)=)[^&\s]+',
          caseSensitive: false);

  /// 当前活跃页面名（由 AnalyticsRouteObserver 自动同步）
  String? get currentPageName => _currentPageName;

  /// 由路由观察器同步当前活跃页面名
  void updateCurrentPageName(String? pageName) {
    _currentPageName = pageName;
  }

  /// 初始化埋点核心服务（幂等防并发竞态，重复初始化自动释放旧队列）
  Future<void> initialize({
    required String appId,
    bool prod = true,
    bool isDebug = kDebugMode,
    String? channel,
    Map<String, dynamic>? superProperties,
    bool autoCaptureErrors = true,
    int batchSize = 20,
    Duration flushInterval = const Duration(seconds: 15),
    http.Client? httpClient,
  }) async {
    if (_initializingFuture != null) {
      await _initializingFuture;
      return;
    }

    final future = _doInitialize(
      appId: appId,
      prod: prod,
      isDebug: isDebug,
      channel: channel,
      superProperties: superProperties,
      autoCaptureErrors: autoCaptureErrors,
      batchSize: batchSize,
      flushInterval: flushInterval,
      httpClient: httpClient,
    );
    _initializingFuture = future;
    try {
      await future;
    } finally {
      if (identical(_initializingFuture, future)) {
        _initializingFuture = null;
      }
    }
  }

  Future<void> _doInitialize({
    required String appId,
    required bool prod,
    required bool isDebug,
    String? channel,
    Map<String, dynamic>? superProperties,
    required bool autoCaptureErrors,
    required int batchSize,
    required Duration flushInterval,
    http.Client? httpClient,
  }) async {
    // 释放旧队列，防止重复初始化泄漏定时器与连接
    _queue?.dispose();
    _queue = null;

    _appId = appId.trim();
    _isDebug = isDebug;
    final resolvedEndpoint = prod
        ? 'https://api.janzun.com/v1/events'
        : 'https://test.janzun.com/v1/events';

    // 0. 预置公共属性（如已包含 user_id 会自动解析绑定）
    if (superProperties != null && superProperties.isNotEmpty) {
      setSuperProperties(superProperties);
    }

    // 1. 单例异步采集硬件并缓存
    _deviceContext = await DeviceCollector.collectOnce(channel: channel);

    // 2. 初始化 Session 会话管理器
    SessionManager.instance.init();

    // 3. 初始化并启动批量上报队列
    _queue = EventQueue(
      endpoint: resolvedEndpoint,
      batchSize: batchSize,
      flushInterval: flushInterval,
      client: httpClient,
    )..start();

    // 4. 自动注册全局未捕获异常捕获（含基础 PII 脱敏）
    if (autoCaptureErrors && !_errorHandlersRegistered) {
      _registerGlobalErrorHandlers();
    }

    // 5. 监听系统生命周期（幂等守卫，防重复注册）
    if (!_isObserverAdded) {
      WidgetsBinding.instance.addObserver(this);
      _isObserverAdded = true;
    }
    _isInForeground = true;
    await _handleLifecycleAutoTracking();
  }

  /// 释放定时器、生命周期监听与队列资源
  Future<void> dispose({bool flushBeforeDispose = false}) async {
    if (flushBeforeDispose) {
      await _queue?.flush(drainAll: true);
    }
    _queue?.dispose();
    _queue = null;
    if (_isObserverAdded) {
      WidgetsBinding.instance.removeObserver(this);
      _isObserverAdded = false;
    }
    SessionManager.instance.dispose();
    _currentPageName = null;
    _appId = null;
  }

  /// 对自动捕获的错误文案做基础 PII 脱敏（邮箱 / Bearer Token / URL 敏感查询参数）
  @visibleForTesting
  static String sanitizeErrorMessage(String raw) {
    return raw
        .replaceAll(_emailPattern, '[REDACTED_EMAIL]')
        .replaceAll(_bearerPattern, 'Bearer [REDACTED]')
        .replaceAllMapped(_querySecretPattern, (m) => '${m.group(1)}[REDACTED]');
  }

  /// 注册全局未捕获异常捕获（FlutterError + PlatformDispatcher）
  void _registerGlobalErrorHandlers() {
    _errorHandlersRegistered = true;

    // 拦截 Flutter UI / Widget 渲染错误
    final originalFlutterOnError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      originalFlutterOnError?.call(details);

      try {
        final stackLines =
            details.stack?.toString().split('\n').take(10).join('\n');
        trackError(
          EventNames.crash,
          message: sanitizeErrorMessage(details.exceptionAsString()),
          stackTrace: stackLines,
          properties: {
            if (details.context != null)
              'error_context': sanitizeErrorMessage(details.context.toString()),
            if (details.library != null) 'library': details.library,
          },
        );
      } catch (_) {}
    };

    // 拦截 Dart 异步微任务与引擎层未捕获异常（保留原有返回值，绝不吞掉未处理异常）
    final originalPlatformOnError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      final handled = originalPlatformOnError?.call(error, stack) ?? false;

      try {
        final stackLines = stack.toString().split('\n').take(10).join('\n');
        trackError(
          EventNames.crash,
          message: sanitizeErrorMessage(error.toString()),
          stackTrace: stackLines,
        );
      } catch (_) {}
      return handled;
    };
  }

  /// 设置全局公共属性（包含登录用户 ID）
  void setSuperProperties(Map<String, dynamic> props) {
    if (props.containsKey('user_id')) {
      final raw = props['user_id']?.toString().trim();
      _userId = (raw == null || raw.isEmpty) ? null : raw;
    }
    _superProperties.addAll(props);
  }

  /// 清空全局公共属性与用户绑定状态
  void clearSuperProperties() {
    _userId = null;
    _superProperties.clear();
  }

  /// 仅清除当前登录用户 ID（退出登录时使用，保留 channel 等设备公共属性）
  void clearUserId() {
    _userId = null;
    _superProperties.remove('user_id');
  }

  /// 自动生命周期处理 (app_install, app_launch)
  Future<void> _handleLifecycleAutoTracking() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final hasInstalled = prefs.getBool(_prefKeyHasInstalled) ?? false;

      if (!hasInstalled) {
        await prefs.setBool(_prefKeyHasInstalled, true);
        // 首次安装激活事件
        trackCustom(
          EventNames.appInstall,
          type: EventType.lifecycle,
          properties: {'is_first_time': true},
          isImmediate: true,
        );
      }
    } catch (e) {
      debugPrint('[Analytics] SharedPreferences unavailable for install check: $e');
    }

    // 冷启动事件
    trackCustom(
      EventNames.appLaunch,
      type: EventType.lifecycle,
      properties: {'launch_type': 'cold'},
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_isInForeground) {
        _isInForeground = true;
        // 切回前台
        trackCustom(EventNames.appShow, type: EventType.lifecycle);
      }
    } else if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      // 仅在“前台 -> 后台”首次跃迁时发射一次 app_hide，彻底杜绝 Flutter 3.13+ hidden+paused 重复与回前台误发
      if (_isInForeground) {
        _isInForeground = false;
        trackCustom(EventNames.appHide, type: EventType.lifecycle);
        unawaited(_queue?.flush(drainAll: true));
      }
    }
  }

  /// 手动交互点击打点
  void trackAction(
    String actionName, {
    String? pageName,
    Map<String, dynamic>? properties,
    bool isImmediate = false,
  }) {
    trackCustom(
      actionName,
      type: EventType.action,
      pageName: pageName,
      properties: properties,
      isImmediate: isImmediate,
    );
  }

  /// 手动曝光打点
  void trackImpression(
    String moduleName, {
    String? pageName,
    Map<String, dynamic>? properties,
    bool isImmediate = false,
  }) {
    trackCustom(
      moduleName,
      type: EventType.impression,
      pageName: pageName,
      properties: properties,
      isImmediate: isImmediate,
    );
  }

  /// 手动商业核心转化打点（默认立即直发）
  void trackConversion(
    String conversionName, {
    String? pageName,
    Map<String, dynamic>? properties,
  }) {
    trackCustom(
      conversionName,
      type: EventType.conversion,
      pageName: pageName,
      properties: properties,
      isImmediate: true,
    );
  }

  /// 手动错误监控打点（默认立即直发）
  void trackError(
    String errorName, {
    required String message,
    String? stackTrace,
    String? pageName,
    Map<String, dynamic>? properties,
  }) {
    trackCustom(
      errorName,
      type: EventType.error,
      pageName: pageName,
      properties: {
        'error_message': message,
        if (stackTrace != null) 'stack_trace': stackTrace,
        ...?properties,
      },
      isImmediate: true,
    );
  }

  /// 自定义长尾业务打点
  void trackCustom(
    String eventName, {
    EventType type = EventType.action,
    String? pageName,
    Map<String, dynamic>? properties,
    bool isImmediate = false,
  }) {
    if (_appId == null || _appId!.isEmpty || _queue == null) return;
    final trimmedName = eventName.trim();
    if (trimmedName.isEmpty) return;

    // 清洗 properties，去除 user_id 键，由顶层字段接收
    final mergedProps = Map<String, dynamic>.from(_superProperties);
    mergedProps.remove('user_id');
    if (properties != null) {
      mergedProps.addAll(properties);
      mergedProps.remove('user_id');
    }

    final resolvedPageName = (pageName != null && pageName.trim().isNotEmpty)
        ? pageName.trim()
        : _currentPageName;

    final event = AnalyticsEvent(
      appId: _appId!,
      userId: _userId,
      deviceId: _deviceContext?.deviceId,
      sessionId: SessionManager.instance.sessionId,
      eventType: type.value,
      eventName: trimmedName,
      pageName: resolvedPageName,
      properties: mergedProps,
      platform: _deviceContext?.platform,
      deviceBrand: _deviceContext?.deviceBrand,
      deviceModel: _deviceContext?.deviceModel,
      osVersion: _deviceContext?.osVersion,
      appVersion: _deviceContext?.appVersion,
      channel: _deviceContext?.channel,
      screenWidth: _deviceContext?.screenWidth,
      screenHeight: _deviceContext?.screenHeight,
      language: _deviceContext?.language,
      isDebug: _isDebug,
      occurredTime: DateTime.now().toUtc(),
    );

    _queue!.enqueue(event, isImmediate: isImmediate);
  }

  /// 立即强制清空并上报当前队列中的全部积压事件
  Future<void> flush() async {
    await _queue?.flush(drainAll: true);
  }
}
