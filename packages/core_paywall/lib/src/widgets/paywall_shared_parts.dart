import 'package:flutter/material.dart';

import '../model/paywall_theme.dart';
import '../utils/paywall_error_localizer.dart';

/// 付费墙通用 CTA 大按钮（带加载锁与圆角配置）。
class PaywallCtaButton extends StatelessWidget {
  final String label;
  final bool isLoading;
  final bool enabled;
  final PaywallTheme theme;
  final VoidCallback onPressed;

  const PaywallCtaButton({
    super.key,
    required this.label,
    required this.isLoading,
    required this.enabled,
    required this.theme,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final primary = theme.resolvePrimary(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(
        minWidth: double.infinity,
        minHeight: 52,
      ),
      child: FilledButton(
        onPressed: (enabled && !isLoading) ? onPressed : null,
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(theme.buttonRadius),
          ),
        ),
        child: isLoading
            ? SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: theme.resolveBadgeText(context),
                ),
              )
            : Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: theme.resolveBadgeText(context),
                ),
              ),
      ),
    );
  }
}

/// 悬浮于页面左上角的关闭按钮（用于全屏 Hero 沉浸式布局）。
class PaywallFloatingCloseButton extends StatelessWidget {
  final PaywallTheme theme;
  final bool enabled;
  final VoidCallback onClose;

  const PaywallFloatingCloseButton({
    super.key,
    required this.theme,
    required this.enabled,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final bgColor = theme.resolveBackground(context).withValues(alpha: 0.78);
    final textColor = theme.resolveText(context);
    final borderColor = theme.resolveSecondaryText(context).withValues(alpha: 0.16);

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.only(left: 14, top: 8),
        child: Material(
          color: bgColor,
          shape: CircleBorder(side: BorderSide(color: borderColor)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? onClose : null,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Semantics(
                button: true,
                label: 'Close',
                child: Icon(
                  Icons.close_rounded,
                  size: 20,
                  color: textColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 错误提示横幅（内部自动本地化 RevenueCat / 商店原始错误信息）。
class PaywallErrorBanner extends StatelessWidget {
  final String? message;
  final bool isRestore;
  final bool isLoadError;

  const PaywallErrorBanner({
    super.key,
    this.message,
    this.isRestore = false,
    this.isLoadError = false,
  });

  @override
  Widget build(BuildContext context) {
    if (message == null || message!.isEmpty) return const SizedBox.shrink();
    final colorScheme = Theme.of(context).colorScheme;
    final localized = PaywallErrorLocalizer.localize(
      message!,
      locale: Localizations.maybeLocaleOf(context),
      isRestore: isRestore,
      isLoadError: isLoadError,
    );
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        localized,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12, color: colorScheme.onErrorContainer),
      ),
    );
  }
}

/// SKU 加载中的骨架占位列表。
class PaywallPlansSkeleton extends StatelessWidget {
  final PaywallTheme theme;
  final int count;

  const PaywallPlansSkeleton({
    super.key,
    required this.theme,
    this.count = 2,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = Theme.of(context).dividerColor;
    final fillColor = theme.resolveSecondaryText(context).withValues(alpha: 0.08);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < count; i++) ...[
          Container(
            height: 60,
            decoration: BoxDecoration(
              color: fillColor,
              borderRadius: BorderRadius.circular(theme.cardRadius),
              border: Border.all(color: borderColor),
            ),
          ),
          if (i < count - 1) const SizedBox(height: 10),
        ],
      ],
    );
  }
}
