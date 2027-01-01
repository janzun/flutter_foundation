import 'package:flutter/material.dart';

import '../controller/paywall_controller.dart';
import '../model/paywall_theme.dart';
import 'paywall_shared_parts.dart';

/// 极简粘性底栏（对标 RevenueCat V2 `sticky_footer`）：
/// 仅承载错误横幅（按需）、1 行紧凑计费披露文案与主 CTA 按钮，
/// 避免把长段法律条款与链接钉死在底部侵占首屏空间。
class PaywallStickyFooter extends StatelessWidget {
  final PaywallController controller;
  final PaywallTheme theme;
  final VoidCallback onPurchase;
  final String? compactNoteOverride;
  final double maxWidth;

  const PaywallStickyFooter({
    super.key,
    required this.controller,
    required this.theme,
    required this.onPurchase,
    this.compactNoteOverride,
    this.maxWidth = 520,
  });

  @override
  Widget build(BuildContext context) {
    final secondaryColor = theme.resolveSecondaryText(context);
    final selected = controller.selectedPlan;
    final compactNote =
        compactNoteOverride ?? controller.resolvedCompactBillingNote;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.resolveBackground(context),
        border: Border(
          top: BorderSide(
            color: secondaryColor.withValues(alpha: 0.12),
          ),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PaywallErrorBanner(
                  message: controller.errorMessage,
                  isRestore: controller.isRestoreError,
                  isLoadError: controller.isLoadError,
                ),
                if (compactNote.isNotEmpty) ...[
                  Text(
                    compactNote,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: secondaryColor,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                PaywallCtaButton(
                  label: controller.resolvedCtaText,
                  isLoading: controller.isPurchasing,
                  enabled: selected != null && !controller.isRestoring,
                  theme: theme,
                  onPressed: onPurchase,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 悬浮于页面右上角的轻量恢复购买按钮（与左上角关闭按钮成对）。
class PaywallFloatingRestoreButton extends StatelessWidget {
  final String label;
  final PaywallTheme theme;
  final bool enabled;
  final VoidCallback onRestore;

  const PaywallFloatingRestoreButton({
    super.key,
    required this.label,
    required this.theme,
    required this.enabled,
    required this.onRestore,
  });

  @override
  Widget build(BuildContext context) {
    final textColor = theme.resolveText(context);
    final secondaryColor = theme.resolveSecondaryText(context);

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.only(right: 14, top: 8),
        child: Material(
          color: theme.resolveBackground(context).withValues(alpha: 0.78),
          shape: StadiumBorder(
            side: BorderSide(
              color: secondaryColor.withValues(alpha: 0.16),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? onRestore : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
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

/// 通用付费墙外壳（对标 RevenueCat FooterView + V2 Sticky Footer 分离架构）：
/// 统一托管背景色、安全区、居中最大宽度、左上角悬浮关闭、右上角可选恢复按钮与极简粘性底栏，
/// 中间滚动体由调用方自由拼装。
class PaywallScaffold extends StatelessWidget {
  final PaywallController controller;
  final PaywallTheme theme;
  final Widget body;
  final Widget? stickyFooter;
  final VoidCallback onClose;
  final VoidCallback onPurchase;
  final VoidCallback onRestore;
  final bool showFloatingRestore;
  final double maxWidth;
  final EdgeInsetsGeometry scrollPadding;

  const PaywallScaffold({
    super.key,
    required this.controller,
    required this.theme,
    required this.body,
    this.stickyFooter,
    required this.onClose,
    required this.onPurchase,
    required this.onRestore,
    this.showFloatingRestore = true,
    this.maxWidth = 520,
    this.scrollPadding = const EdgeInsets.only(bottom: 16),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: theme.resolveBackground(context),
      child: Stack(
        children: [
          SafeArea(
            top: false,
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: scrollPadding,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: maxWidth),
                        child: body,
                      ),
                    ),
                  ),
                ),
                stickyFooter ??
                    PaywallStickyFooter(
                      controller: controller,
                      theme: theme,
                      onPurchase: onPurchase,
                      maxWidth: maxWidth,
                    ),
              ],
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            child: PaywallFloatingCloseButton(
              theme: theme,
              enabled: !controller.isBusy,
              onClose: onClose,
            ),
          ),
          if (showFloatingRestore && controller.shouldShowRestore)
            Positioned(
              top: 0,
              right: 0,
              child: PaywallFloatingRestoreButton(
                label: controller.strings.restoreText,
                theme: theme,
                enabled: !controller.isBusy,
                onRestore: onRestore,
              ),
            ),
        ],
      ),
    );
  }
}
