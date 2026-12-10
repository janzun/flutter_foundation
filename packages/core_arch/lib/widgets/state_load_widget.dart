import 'package:flutter/material.dart';
import '../mvvm/view_state.dart';

/// 配合 [ViewState] 的无头（Headless）页面四态结构分发容器。
///
/// 职责解耦：本组件仅负责状态分发结构，**所有四态 UI 应由宿主 App 通过 builder / widget 注入**，
/// 以 100% 遵循项目 `02_APP_DESIGN.md` 的骨架屏、空态与错态视觉规范，避免底座耦合具体 UI 审美或文案语言。
class StateLoadWidget extends StatelessWidget {
  /// 当前视图状态
  final ViewState viewState;

  /// 状态为 success 或 idle 时渲染的正常业务内容
  final WidgetBuilder contentBuilder;

  /// 自定义加载中构建器（推荐注入与业务卡片同构的骨架屏）
  final WidgetBuilder? loadingBuilder;

  /// 自定义空态构建器（推荐注入场景化图标底块 + 国际化文案 + CTA）
  final WidgetBuilder? emptyBuilder;

  /// 自定义错误态构建器（推荐注入内联友好提示 + 重试按钮）
  final WidgetBuilder? errorBuilder;

  /// 兼容旧版直接传 Widget 的方式
  final Widget? loadingWidget;
  final Widget? emptyWidget;
  final Widget? errorWidget;

  /// 轻量兜底文案（仅在未注入自定义 emptyBuilder/errorBuilder 时使用）
  final String? emptyText;
  final String? errorText;

  /// 错误状态下的点击重试回调
  final VoidCallback? onRetry;

  const StateLoadWidget({
    super.key,
    required this.viewState,
    required this.contentBuilder,
    this.loadingBuilder,
    this.emptyBuilder,
    this.errorBuilder,
    this.loadingWidget,
    this.emptyWidget,
    this.errorWidget,
    this.emptyText,
    this.errorText,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return switch (viewState) {
      ViewState.loading =>
        loadingBuilder?.call(context) ?? loadingWidget ?? _fallbackLoading(context),
      ViewState.empty =>
        emptyBuilder?.call(context) ?? emptyWidget ?? _fallbackEmpty(context),
      ViewState.error =>
        errorBuilder?.call(context) ?? errorWidget ?? _fallbackError(context),
      ViewState.idle || ViewState.success => contentBuilder(context),
    };
  }

  Widget _fallbackLoading(BuildContext context) {
    return const Center(child: CircularProgressIndicator.adaptive());
  }

  Widget _fallbackEmpty(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.inbox_rounded, size: 48, color: cs.onSurfaceVariant),
          if (emptyText != null && emptyText!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(emptyText!, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14)),
          ],
        ],
      ),
    );
  }

  Widget _fallbackError(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, size: 48, color: cs.error),
            if (errorText != null && errorText!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                errorText!,
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
              ),
            ],
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              IconButton.filledTonal(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
