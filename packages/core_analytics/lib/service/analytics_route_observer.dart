import 'package:flutter/widgets.dart';
import '../analytics.dart';
import '../analytics_impl.dart';

/// 自动页面停留时长与路由观察器
///
/// 挂载在 MaterialApp.navigatorObservers / GoRouter.observers 中，自动感知页面流转：
/// - 维护真实 `PageRoute` 路由栈（正确处理 push / pop / remove / replace / Dialog 叠加）；
/// - 监听前后台切换：切后台时自动结算并暂停计时（不把后台时长计入停留时长），切前台重新计时；
/// - 同步当前活跃页面名至 [AnalyticsImpl]，使 `Analytics.trackAction` 等 API 自动继承 `pageName`。
class AnalyticsRouteObserver extends RouteObserver<PageRoute<dynamic>>
    with WidgetsBindingObserver {
  final String Function(Route<dynamic>)? nameExtractor;

  final List<PageRoute<dynamic>> _routeStack = [];
  String? _currentPage;
  DateTime? _pageEnterTime;
  bool _isInForeground = true;
  bool _isObserverAdded = false;

  AnalyticsRouteObserver({this.nameExtractor}) {
    WidgetsBinding.instance.addObserver(this);
    _isObserverAdded = true;
  }

  /// 当前栈顶页面名称
  String? get currentPage => _currentPage;

  String _extractName(Route<dynamic> route) {
    final custom = nameExtractor?.call(route);
    if (custom != null && custom.trim().isNotEmpty) {
      return custom.trim();
    }
    return route.settings.name ?? route.runtimeType.toString();
  }

  void _emitPageViewWithDuration() {
    if (_currentPage == null || _pageEnterTime == null) return;

    final durationMs = DateTime.now().difference(_pageEnterTime!).inMilliseconds;
    // 过滤小于 150ms 的手误抖动或重定向
    if (durationMs >= 150) {
      Analytics.trackCustom(
        EventNames.pageView,
        type: EventType.pageView,
        pageName: _currentPage,
        properties: {
          'duration_sec': (durationMs / 1000).round(),
        },
      );
    }
    _pageEnterTime = null;
  }

  void _syncTopRoute() {
    if (_routeStack.isEmpty) {
      _currentPage = null;
      _pageEnterTime = null;
      AnalyticsImpl.instance.updateCurrentPageName(null);
      return;
    }

    final topRoute = _routeStack.last;
    final topName = _extractName(topRoute);
    _currentPage = topName;
    _pageEnterTime = _isInForeground ? DateTime.now() : null;
    AnalyticsImpl.instance.updateCurrentPageName(topName);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    if (route is PageRoute<dynamic>) {
      _emitPageViewWithDuration();
      _routeStack.add(route);
      _syncTopRoute();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (route is PageRoute<dynamic>) {
      final wasTop = _routeStack.isNotEmpty && identical(_routeStack.last, route);
      if (wasTop) {
        _emitPageViewWithDuration();
      }
      _routeStack.remove(route);
      // 兜底：若 observer 在栈非空时中途挂载，利用 previousRoute 恢复栈顶
      if (_routeStack.isEmpty && previousRoute is PageRoute<dynamic>) {
        _routeStack.add(previousRoute);
      }
      if (wasTop) {
        _syncTopRoute();
      }
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    if (route is PageRoute<dynamic>) {
      final wasTop = _routeStack.isNotEmpty && identical(_routeStack.last, route);
      if (wasTop) {
        _emitPageViewWithDuration();
      }
      _routeStack.remove(route);
      if (wasTop) {
        _syncTopRoute();
      }
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    final oldIndex = oldRoute is PageRoute<dynamic>
        ? _routeStack.lastIndexWhere((r) => identical(r, oldRoute))
        : -1;
    final wasTop = oldIndex != -1 && oldIndex == _routeStack.length - 1;

    if (wasTop) {
      _emitPageViewWithDuration();
    }

    if (oldIndex != -1) {
      if (newRoute is PageRoute<dynamic>) {
        _routeStack[oldIndex] = newRoute;
      } else {
        _routeStack.removeAt(oldIndex);
      }
      if (wasTop) {
        _syncTopRoute();
      }
    } else if (newRoute is PageRoute<dynamic>) {
      // oldRoute 不在栈中（例如 observer 晚挂载替换栈顶）
      _emitPageViewWithDuration();
      _routeStack.add(newRoute);
      _syncTopRoute();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (_isInForeground) {
        _isInForeground = false;
        // 退后台立即结算当前页停留时长，防止后台挂机时长污染数据或末页丢失 page_view
        _emitPageViewWithDuration();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (!_isInForeground) {
        _isInForeground = true;
        if (_currentPage != null) {
          _pageEnterTime = DateTime.now();
        }
      }
    }
  }

  /// 释放前后台生命周期监听
  void dispose() {
    if (_isObserverAdded) {
      WidgetsBinding.instance.removeObserver(this);
      _isObserverAdded = false;
    }
    _routeStack.clear();
    _currentPage = null;
    _pageEnterTime = null;
  }
}
