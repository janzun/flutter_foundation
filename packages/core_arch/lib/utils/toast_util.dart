import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_color_tokens.dart';

/// Toast 展示位置
enum ToastPosition {
  /// 顶部安全区下方悬浮（默认，避免被底部导航栏、FAB 与软键盘遮挡）
  top,

  /// 屏幕正中悬浮
  center,

  /// 底部安全区/软键盘上方悬浮
  bottom,
}

/// Toast 语义类型
enum ToastType {
  /// 普通信息提示
  info,

  /// 成功反馈
  success,

  /// 警告提醒
  warning,

  /// 错误提示
  error,
}

/// 单个 Toast 视觉样式配置
@immutable
class ToastStyle {
  final Color backgroundColor;
  final Color foregroundColor;
  final Color? iconColor;
  final Color? borderColor;
  final double borderWidth;
  final List<BoxShadow>? shadows;
  final IconData? icon;
  final TextStyle? textStyle;
  final TextStyle? actionTextStyle;

  const ToastStyle({
    required this.backgroundColor,
    required this.foregroundColor,
    this.iconColor,
    this.borderColor,
    this.borderWidth = 1.0,
    this.shadows,
    this.icon,
    this.textStyle,
    this.actionTextStyle,
  });

  ToastStyle copyWith({
    Color? backgroundColor,
    Color? foregroundColor,
    Color? iconColor,
    Color? borderColor,
    double? borderWidth,
    List<BoxShadow>? shadows,
    IconData? icon,
    TextStyle? textStyle,
    TextStyle? actionTextStyle,
  }) {
    return ToastStyle(
      backgroundColor: backgroundColor ?? this.backgroundColor,
      foregroundColor: foregroundColor ?? this.foregroundColor,
      iconColor: iconColor ?? this.iconColor,
      borderColor: borderColor ?? this.borderColor,
      borderWidth: borderWidth ?? this.borderWidth,
      shadows: shadows ?? this.shadows,
      icon: icon ?? this.icon,
      textStyle: textStyle ?? this.textStyle,
      actionTextStyle: actionTextStyle ?? this.actionTextStyle,
    );
  }
}

/// 传递给自定义 [ToastWidgetBuilder] 的载荷数据
@immutable
class ToastPayload {
  final String message;
  final ToastType type;
  final ToastPosition position;
  final IconData? icon;
  final bool showIcon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final ToastStyle style;

  const ToastPayload({
    required this.message,
    required this.type,
    required this.position,
    required this.showIcon,
    required this.style,
    this.icon,
    this.actionLabel,
    this.onAction,
  });
}

/// 根据当前上下文与语义类型解析 Toast 样式
typedef ToastStyleResolver = ToastStyle Function(
  BuildContext context,
  ToastType type,
);

/// 完全自定义 Toast 外观的构建器（仍复用 ToastUtil 的顶层 Overlay、动效与定时管理）
typedef ToastWidgetBuilder = Widget Function(
  BuildContext context,
  ToastPayload payload,
  VoidCallback dismiss,
);

/// 全局可复用的 Toast 配置项，供宿主 App 在启动时通过 [ToastUtil.configure] 定制
@immutable
class ToastConfig {
  /// 默认展示位置（默认 [ToastPosition.top]）
  final ToastPosition position;

  /// 普通/成功/警告 Toast 默认停留时长
  final Duration defaultDuration;

  /// 错误 Toast 默认停留时长（略长于普通提示，便于阅读）
  final Duration errorDuration;

  /// 入场/退场动画时长
  final Duration animationDuration;

  /// 距离屏幕安全区边缘的外边距
  final EdgeInsets margin;

  /// 胶囊内容内边距
  final EdgeInsets padding;

  /// 平板/桌面端下的最大宽度，避免横跨整屏
  final double maxWidth;

  /// 圆角半径（默认 14，兼顾单行与多行文案；需要全胶囊可设为 999）
  final double borderRadius;

  /// 是否显示前置语义图标
  final bool showIcon;

  /// 是否在展示时触发轻触觉反馈
  final bool enableHaptics;

  /// 是否允许点击或滑动提前关闭
  final bool dismissible;

  /// 文案最大行数
  final int maxLines;

  /// 可选样式解析器；不传时自动读取 [AppColorTokens] 或 [ThemeData.colorScheme]
  final ToastStyleResolver? styleResolver;

  /// 可选自定义 Widget 构建器，用于深度定制品牌视觉
  final ToastWidgetBuilder? builder;

  const ToastConfig({
    this.position = ToastPosition.top,
    this.defaultDuration = const Duration(milliseconds: 2400),
    this.errorDuration = const Duration(milliseconds: 3500),
    this.animationDuration = const Duration(milliseconds: 220),
    this.margin = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    this.maxWidth = 420.0,
    this.borderRadius = 14.0,
    this.showIcon = true,
    this.enableHaptics = true,
    this.dismissible = true,
    this.maxLines = 3,
    this.styleResolver,
    this.builder,
  });

  ToastConfig copyWith({
    ToastPosition? position,
    Duration? defaultDuration,
    Duration? errorDuration,
    Duration? animationDuration,
    EdgeInsets? margin,
    EdgeInsets? padding,
    double? maxWidth,
    double? borderRadius,
    bool? showIcon,
    bool? enableHaptics,
    bool? dismissible,
    int? maxLines,
    ToastStyleResolver? styleResolver,
    ToastWidgetBuilder? builder,
  }) {
    return ToastConfig(
      position: position ?? this.position,
      defaultDuration: defaultDuration ?? this.defaultDuration,
      errorDuration: errorDuration ?? this.errorDuration,
      animationDuration: animationDuration ?? this.animationDuration,
      margin: margin ?? this.margin,
      padding: padding ?? this.padding,
      maxWidth: maxWidth ?? this.maxWidth,
      borderRadius: borderRadius ?? this.borderRadius,
      showIcon: showIcon ?? this.showIcon,
      enableHaptics: enableHaptics ?? this.enableHaptics,
      dismissible: dismissible ?? this.dismissible,
      maxLines: maxLines ?? this.maxLines,
      styleResolver: styleResolver ?? this.styleResolver,
      builder: builder ?? this.builder,
    );
  }
}

/// 全局免 Context 顶层轻提示（Root Overlay）与加载遮罩工具类
///
/// 优先渲染在 `navigatorKey.currentState?.overlay` 顶层，不会被 FAB、底部导航栏、
/// Dialog、ModalBottomSheet 或软键盘遮挡；若宿主未挂载 [navigatorKey]，自动回退
/// 到 [messengerKey] 展示 SnackBar，保持向后兼容。
class ToastUtil {
  ToastUtil._();

  /// 供 MaterialApp.router 挂载的 ScaffoldMessengerKey（兜底回退与兼容旧接入）
  static final GlobalKey<ScaffoldMessengerState> messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  /// 供 MaterialApp.router 挂载的 NavigatorKey（顶层 Overlay Toast、弹窗与阻塞式 Loading）
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  static ToastConfig _config = const ToastConfig();
  static ToastConfig get config => _config;

  static OverlayEntry? _activeEntry;
  static int _toastToken = 0;

  static Route<void>? _loadingRoute;
  static NavigatorState? _loadingNavigator;

  /// 配置全局默认 Toast 行为与样式（建议在 App 启动时调用）
  static void configure(ToastConfig config) {
    _config = config;
  }

  /// 重置为默认配置（主要用于单元测试）
  static void resetConfig() {
    _config = const ToastConfig();
  }

  /// 展示顶层悬浮轻提示
  ///
  /// - [message]: 提示文案
  /// - [type]: 语义类型（不传时按 [isError] 兼容推导为 error 或 info）
  /// - [isError]: 兼容参数，等同于 `type: ToastType.error`
  /// - [duration]: 停留时长，默认取 [ToastConfig.defaultDuration] / [ToastConfig.errorDuration]
  /// - [position]: 单次覆盖展示位置，默认取 [ToastConfig.position]
  /// - [icon]: 单次覆盖前置图标
  /// - [showIcon]: 单次覆盖是否展示图标
  /// - [actionLabel]: 可选右侧操作按钮文案（如 "Undo"）
  /// - [onAction]: 可选右侧操作回调（触发后自动关闭 Toast）
  /// - [dismissible]: 单次覆盖是否支持点击/滑动关闭
  static void show(
    String message, {
    ToastType? type,
    bool isError = false,
    Duration? duration,
    ToastPosition? position,
    IconData? icon,
    bool? showIcon,
    String? actionLabel,
    VoidCallback? onAction,
    bool? dismissible,
  }) {
    final resolvedType = type ?? (isError ? ToastType.error : ToastType.info);
    final cfg = _config;
    final resolvedDuration = duration ??
        (resolvedType == ToastType.error
            ? cfg.errorDuration
            : cfg.defaultDuration);
    final resolvedPosition = position ?? cfg.position;
    final resolvedShowIcon = showIcon ?? cfg.showIcon;
    final resolvedDismissible = dismissible ?? cfg.dismissible;

    if (cfg.enableHaptics) {
      if (resolvedType == ToastType.error) {
        HapticFeedback.mediumImpact();
      } else {
        HapticFeedback.lightImpact();
      }
    }

    final overlay = navigatorKey.currentState?.overlay;
    if (overlay == null) {
      _showFallbackSnackBar(
        message: message,
        type: resolvedType,
        duration: resolvedDuration,
        actionLabel: actionLabel,
        onAction: onAction,
      );
      return;
    }

    _removeActiveEntry();
    final token = ++_toastToken;

    late final OverlayEntry entry;
    void removeThis() {
      if (_toastToken != token) return;
      _removeActiveEntry();
    }

    entry = OverlayEntry(
      builder: (context) {
        final resolvedStyle = (cfg.styleResolver ?? _defaultStyleResolver)(
          context,
          resolvedType,
        );
        final payload = ToastPayload(
          message: message,
          type: resolvedType,
          position: resolvedPosition,
          icon: icon ?? resolvedStyle.icon,
          showIcon: resolvedShowIcon,
          actionLabel: actionLabel,
          onAction: onAction,
          style: resolvedStyle,
        );
        return _ToastOverlayItem(
          key: ValueKey<int>(token),
          config: cfg,
          payload: payload,
          duration: resolvedDuration,
          dismissible: resolvedDismissible,
          onRemove: removeThis,
        );
      },
    );

    _activeEntry = entry;
    overlay.insert(entry);
  }

  /// 普通信息轻提示
  static void info(
    String message, {
    Duration? duration,
    ToastPosition? position,
    IconData? icon,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    show(
      message,
      type: ToastType.info,
      duration: duration,
      position: position,
      icon: icon,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  /// 成功轻提示
  static void success(
    String message, {
    Duration? duration,
    ToastPosition? position,
    IconData? icon,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    show(
      message,
      type: ToastType.success,
      duration: duration,
      position: position,
      icon: icon,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  /// 警告轻提示
  static void warning(
    String message, {
    Duration? duration,
    ToastPosition? position,
    IconData? icon,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    show(
      message,
      type: ToastType.warning,
      duration: duration,
      position: position,
      icon: icon,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  /// 错误轻提示
  static void error(
    String message, {
    Duration? duration,
    ToastPosition? position,
    IconData? icon,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    show(
      message,
      type: ToastType.error,
      duration: duration,
      position: position,
      icon: icon,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  /// 主动关闭当前正在展示的 Toast
  static void dismiss() {
    _toastToken++;
    _removeActiveEntry();
    messengerKey.currentState?.removeCurrentSnackBar();
  }

  static void _removeActiveEntry() {
    final existing = _activeEntry;
    _activeEntry = null;
    if (existing != null && existing.mounted) {
      existing.remove();
    }
  }

  static ToastStyle _defaultStyleResolver(
    BuildContext context,
    ToastType type,
  ) {
    final theme = Theme.of(context);
    final tokens = theme.extension<AppColorTokens>();
    final isDark = theme.brightness == Brightness.dark;

    final Color neutralBg = isDark
        ? (tokens?.surfaceElevated ?? const Color(0xFF27272A))
        : const Color(0xFF18181B);
    final Color neutralFg = isDark
        ? (tokens?.textPrimary ?? const Color(0xFFFAF8F5))
        : Colors.white;
    final Color neutralBorder = isDark
        ? (tokens?.borderSubtle ?? Colors.white.withValues(alpha: 0.12))
        : Colors.white.withValues(alpha: 0.08);
    final List<BoxShadow> defaultShadows = [
      BoxShadow(
        color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.16),
        blurRadius: 16,
        offset: const Offset(0, 6),
      ),
    ];

    final Color successColor = tokens?.success ?? const Color(0xFF22C55E);
    final Color warningColor = tokens?.warning ?? const Color(0xFFF59E0B);
    final Color errorColor = tokens?.error ?? const Color(0xFFDC2626);

    return switch (type) {
      ToastType.info => ToastStyle(
          backgroundColor: neutralBg,
          foregroundColor: neutralFg,
          iconColor: neutralFg.withValues(alpha: 0.85),
          borderColor: neutralBorder,
          shadows: defaultShadows,
          icon: Icons.info_outline_rounded,
        ),
      ToastType.success => ToastStyle(
          backgroundColor: neutralBg,
          foregroundColor: neutralFg,
          iconColor: successColor,
          borderColor: neutralBorder,
          shadows: defaultShadows,
          icon: Icons.check_circle_rounded,
        ),
      ToastType.warning => ToastStyle(
          backgroundColor: neutralBg,
          foregroundColor: neutralFg,
          iconColor: warningColor,
          borderColor: neutralBorder,
          shadows: defaultShadows,
          icon: Icons.warning_amber_rounded,
        ),
      ToastType.error => ToastStyle(
          backgroundColor: errorColor,
          foregroundColor: Colors.white,
          iconColor: Colors.white,
          borderColor: Colors.white.withValues(alpha: 0.14),
          shadows: defaultShadows,
          icon: Icons.error_outline_rounded,
        ),
    };
  }

  static void _showFallbackSnackBar({
    required String message,
    required ToastType type,
    required Duration duration,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final state = messengerKey.currentState;
    if (state == null) return;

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
        backgroundColor:
            type == ToastType.error ? Colors.redAccent.shade700 : Colors.black87,
        duration: duration,
        elevation: 4,
        margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
        action: (actionLabel != null && onAction != null)
            ? SnackBarAction(
                label: actionLabel,
                textColor: Colors.white,
                onPressed: onAction,
              )
            : null,
      ),
    );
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

    if (route != null &&
        navigator != null &&
        navigator.mounted &&
        route.isActive) {
      navigator.removeRoute(route);
    }
  }
}

class _ToastOverlayItem extends StatefulWidget {
  final ToastConfig config;
  final ToastPayload payload;
  final Duration duration;
  final bool dismissible;
  final VoidCallback onRemove;

  const _ToastOverlayItem({
    super.key,
    required this.config,
    required this.payload,
    required this.duration,
    required this.dismissible,
    required this.onRemove,
  });

  @override
  State<_ToastOverlayItem> createState() => _ToastOverlayItemState();
}

class _ToastOverlayItemState extends State<_ToastOverlayItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _autoDismissTimer;
  bool _isDismissing = false;

  @override
  void initState() {
    super.initState();
    final animDur = widget.config.animationDuration;
    final reverseDur = Duration(
      milliseconds: (animDur.inMilliseconds * 0.8).round().clamp(100, 300),
    );
    _controller = AnimationController(
      vsync: this,
      duration: animDur,
      reverseDuration: reverseDur,
    );
    _controller.forward();
    _autoDismissTimer = Timer(widget.duration, _dismissAnimated);
  }

  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _dismissAnimated() async {
    if (_isDismissing || !mounted) return;
    _isDismissing = true;
    _autoDismissTimer?.cancel();
    try {
      if (MediaQuery.disableAnimationsOf(context)) {
        widget.onRemove();
        return;
      }
      await _controller.reverse();
    } catch (_) {
      // Ignore ticker cancellation if removed externally
    }
    if (mounted) {
      widget.onRemove();
    }
  }

  void _dismissImmediate() {
    if (_isDismissing) return;
    _isDismissing = true;
    _autoDismissTimer?.cancel();
    widget.onRemove();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final disableAnim = media.disableAnimations;
    final margin = widget.config.margin;
    final position = widget.payload.position;

    final Widget rawPill = widget.config.builder != null
        ? widget.config.builder!(context, widget.payload, _dismissAnimated)
        : _DefaultToastPill(
            config: widget.config,
            payload: widget.payload,
            onDismiss: _dismissAnimated,
          );

    Widget interactivePill = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.config.maxWidth),
      child: Material(
        color: Colors.transparent,
        child: Semantics(
          liveRegion: true,
          label: widget.payload.message,
          child: rawPill,
        ),
      ),
    );

    if (widget.dismissible) {
      final dismissDirection = switch (position) {
        ToastPosition.top => DismissDirection.up,
        ToastPosition.bottom => DismissDirection.down,
        ToastPosition.center => DismissDirection.horizontal,
      };
      interactivePill = Dismissible(
        key: ValueKey<Object>(widget.key ?? widget.payload.message),
        direction: dismissDirection,
        onDismissed: (_) => _dismissImmediate(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _dismissAnimated,
          child: interactivePill,
        ),
      );
    }

    final Widget animatedPill = disableAnim
        ? interactivePill
        : _buildTransition(position, interactivePill);

    return switch (position) {
      ToastPosition.top => Positioned(
          top: media.padding.top + margin.top,
          left: margin.left,
          right: margin.right,
          child: Align(
            alignment: Alignment.topCenter,
            child: animatedPill,
          ),
        ),
      ToastPosition.bottom => Positioned(
          bottom:
              math.max(media.padding.bottom, media.viewInsets.bottom) +
              margin.bottom,
          left: margin.left,
          right: margin.right,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: animatedPill,
          ),
        ),
      ToastPosition.center => Positioned.fill(
          child: Padding(
            padding: EdgeInsets.only(
              left: margin.left,
              right: margin.right,
              top: media.padding.top + margin.top,
              bottom:
                  math.max(media.padding.bottom, media.viewInsets.bottom) +
                  margin.bottom,
            ),
            child: Center(child: animatedPill),
          ),
        ),
    };
  }

  Widget _buildTransition(ToastPosition position, Widget child) {
    final curved = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    return switch (position) {
      ToastPosition.top => SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, -0.35),
            end: Offset.zero,
          ).animate(curved),
          child: FadeTransition(opacity: curved, child: child),
        ),
      ToastPosition.bottom => SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.35),
            end: Offset.zero,
          ).animate(curved),
          child: FadeTransition(opacity: curved, child: child),
        ),
      ToastPosition.center => ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
          child: FadeTransition(opacity: curved, child: child),
        ),
    };
  }
}

class _DefaultToastPill extends StatelessWidget {
  final ToastConfig config;
  final ToastPayload payload;
  final VoidCallback onDismiss;

  const _DefaultToastPill({
    required this.config,
    required this.payload,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final style = payload.style;
    final hasAction =
        payload.actionLabel != null &&
        payload.actionLabel!.isNotEmpty &&
        payload.onAction != null;

    return Container(
      padding: config.padding,
      decoration: BoxDecoration(
        color: style.backgroundColor,
        borderRadius: BorderRadius.circular(config.borderRadius),
        border: style.borderColor != null
            ? Border.all(
                color: style.borderColor!,
                width: style.borderWidth,
              )
            : null,
        boxShadow: style.shadows,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (payload.showIcon && payload.icon != null) ...[
            Icon(
              payload.icon,
              size: 18,
              color: style.iconColor ?? style.foregroundColor,
            ),
            const SizedBox(width: 10),
          ],
          Flexible(
            child: Text(
              payload.message,
              maxLines: config.maxLines,
              overflow: TextOverflow.ellipsis,
              style: style.textStyle ??
                  TextStyle(
                    color: style.foregroundColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    height: 1.35,
                  ),
            ),
          ),
          if (hasAction) ...[
            const SizedBox(width: 12),
            GestureDetector(
              onTap: () {
                payload.onAction?.call();
                onDismiss();
              },
              child: Text(
                payload.actionLabel!,
                style: style.actionTextStyle ??
                    TextStyle(
                      color: style.iconColor ?? style.foregroundColor,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
