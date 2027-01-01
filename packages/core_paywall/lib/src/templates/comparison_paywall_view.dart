import 'package:flutter/material.dart';

import '../controller/paywall_controller.dart';
import '../model/paywall_plan.dart';
import '../model/paywall_theme.dart';
import '../widgets/paywall_blocks.dart';
import '../widgets/paywall_legal_footer.dart';
import '../widgets/paywall_scaffold.dart';

/// Free vs. Pro 对比模板（高转化移动端布局）：
/// 由 [PaywallScaffold] + [PaywallPlanList] + [PaywallComparisonTable] +
/// [PaywallLegalFooter] 积木原语拼装而成。
/// 首屏直接露出 Hero + 套餐卡片 + 极简粘性 CTA 底栏（仅 1 行披露）；
/// 完整 Free vs. Pro 对比表与完整合规页脚置于套餐卡下方滚动区内。
class ComparisonPaywallView extends StatelessWidget {
  final PaywallController controller;
  final PaywallTheme theme;
  final PaywallLinks links;
  final List<PaywallFeature> features;
  final WidgetBuilder? heroBuilder;
  final VoidCallback onClose;
  final VoidCallback onPurchase;
  final VoidCallback onRestore;

  const ComparisonPaywallView({
    super.key,
    required this.controller,
    required this.theme,
    required this.links,
    required this.features,
    this.heroBuilder,
    required this.onClose,
    required this.onPurchase,
    required this.onRestore,
  });

  @override
  Widget build(BuildContext context) {
    final textColor = theme.resolveText(context);
    final secondaryColor = theme.resolveSecondaryText(context);

    return PaywallScaffold(
      controller: controller,
      theme: theme,
      onClose: onClose,
      onPurchase: onPurchase,
      onRestore: onRestore,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (heroBuilder != null) ...[
            heroBuilder!(context),
            const SizedBox(height: 16),
          ] else ...[
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 52, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      controller.strings.title,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: textColor,
                      ),
                    ),
                    if (controller.strings.subtitle != null &&
                        controller.strings.subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        controller.strings.subtitle!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          color: secondaryColor,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1) 首屏优先露出套餐卡片，让用户第一时间看到价格与试用
                PaywallPlanList(
                  controller: controller,
                  theme: theme,
                ),
                if (controller.strings.trustNote != null &&
                    controller.strings.trustNote!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  PaywallTrustNote(
                    text: controller.strings.trustNote!,
                    theme: theme,
                  ),
                ],
                // 2) 完整 Free vs. Pro 对比表放在套餐卡下方
                if (features.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  PaywallComparisonTable(
                    features: features,
                    freeLabel: controller.strings.comparisonFreeLabel,
                    proLabel: controller.strings.comparisonProLabel,
                    theme: theme,
                  ),
                ],
                // 3) 完整合规页脚置于滚动区底部（省出首屏高度）
                const SizedBox(height: 20),
                PaywallLegalFooter(
                  disclaimer: controller.resolvedLegalDisclaimer,
                  strings: controller.strings,
                  links: links,
                  theme: theme,
                  showRestore: controller.shouldShowRestore,
                  isRestoring: controller.isRestoring,
                  onRestore: onRestore,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
