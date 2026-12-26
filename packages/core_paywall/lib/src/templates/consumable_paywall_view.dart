import 'package:flutter/material.dart';

import '../controller/paywall_controller.dart';
import '../model/paywall_plan.dart';
import '../model/paywall_theme.dart';
import '../widgets/paywall_legal_footer.dart';
import '../widgets/paywall_shared_parts.dart';

/// 消耗型商品（积分 / 算力 / 次数包）网格弹窗模板。
class ConsumablePaywallView extends StatelessWidget {
  final PaywallController controller;
  final PaywallTheme theme;
  final PaywallLinks links;
  final String? currentBalanceText;
  final WidgetBuilder? heroBuilder;
  final bool isFullScreen;
  final VoidCallback onClose;
  final VoidCallback onPurchase;
  final VoidCallback? onRestore;

  const ConsumablePaywallView({
    super.key,
    required this.controller,
    required this.theme,
    required this.links,
    this.currentBalanceText,
    this.heroBuilder,
    this.isFullScreen = false,
    required this.onClose,
    required this.onPurchase,
    this.onRestore,
  });

  @override
  Widget build(BuildContext context) {
    final textColor = theme.resolveText(context);
    final secondaryColor = theme.resolveSecondaryText(context);
    final primary = theme.resolvePrimary(context);
    final selected = controller.selectedPlan;

    return SafeArea(
      top: isFullScreen,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const SizedBox(width: 44),
                Expanded(
                  child: Text(
                    controller.strings.title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: textColor,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: controller.isBusy ? null : onClose,
                  tooltip: 'Close',
                  icon: Icon(Icons.close_rounded, color: secondaryColor),
                ),
              ],
            ),
            if (currentBalanceText != null) ...[
              const SizedBox(height: 4),
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    controller.strings.balanceLabelTemplate
                        .replaceAll('{balance}', currentBalanceText!),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: primary,
                    ),
                  ),
                ),
              ),
            ],
            if (heroBuilder != null) ...[
              const SizedBox(height: 12),
              heroBuilder!(context),
            ],
            const SizedBox(height: 16),
            if (controller.isLoadingPlans)
              PaywallPlansSkeleton(theme: theme)
            else if (controller.plans.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  controller.strings.emptyPlansText,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: secondaryColor),
                ),
              )
            else
              _buildResponsiveGrid(context, primary, textColor, secondaryColor, selected),
            const SizedBox(height: 16),
            PaywallErrorBanner(
              message: controller.errorMessage,
              isRestore: controller.isRestoreError,
              isLoadError: controller.isLoadError,
            ),
            PaywallCtaButton(
              label: controller.resolvedCtaText,
              isLoading: controller.isPurchasing,
              enabled: selected != null && !controller.isRestoring,
              theme: theme,
              onPressed: onPurchase,
            ),
            const SizedBox(height: 10),
            PaywallLegalFooter(
              disclaimer: controller.resolvedLegalDisclaimer,
              strings: controller.strings,
              links: links,
              theme: theme,
              showRestore: controller.shouldShowRestore && onRestore != null,
              isRestoring: controller.isRestoring,
              onRestore: onRestore,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResponsiveGrid(
    BuildContext context,
    Color primary,
    Color textColor,
    Color secondaryColor,
    PaywallPlan? selected,
  ) {
    final rows = <Widget>[];
    for (int i = 0; i < controller.plans.length; i += 2) {
      final left = controller.plans[i];
      final right =
          (i + 1 < controller.plans.length) ? controller.plans[i + 1] : null;
      if (i > 0) rows.add(const SizedBox(height: 12));
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _buildPlanTile(
                  context,
                  plan: left,
                  isSelected: selected?.id == left.id,
                  primary: primary,
                  textColor: textColor,
                  secondaryColor: secondaryColor,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: right != null
                    ? _buildPlanTile(
                        context,
                        plan: right,
                        isSelected: selected?.id == right.id,
                        primary: primary,
                        textColor: textColor,
                        secondaryColor: secondaryColor,
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: rows,
      ),
    );
  }

  Widget _buildPlanTile(
    BuildContext context, {
    required PaywallPlan plan,
    required bool isSelected,
    required Color primary,
    required Color textColor,
    required Color secondaryColor,
  }) {
    return GestureDetector(
      onTap: () => controller.selectPlan(plan),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
            decoration: BoxDecoration(
              color: isSelected
                  ? theme.resolveSelectedCard(context)
                  : theme.resolveCard(context),
              borderRadius: BorderRadius.circular(theme.cardRadius),
              border: Border.all(
                color:
                    isSelected ? primary : secondaryColor.withValues(alpha: 0.2),
                width: isSelected ? 2 : 1,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  plan.title,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: textColor,
                  ),
                ),
                if (plan.description != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    plan.description!,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    plan.localizedPrice,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: textColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (plan.badgeText != null && plan.badgeText!.isNotEmpty)
            Positioned(
              top: -9,
              right: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: theme.resolveBadge(context),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  plan.badgeText!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: theme.resolveBadgeText(context),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
