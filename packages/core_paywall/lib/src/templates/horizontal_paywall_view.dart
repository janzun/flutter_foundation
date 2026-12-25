import 'package:flutter/material.dart';

import '../controller/paywall_controller.dart';
import '../model/paywall_plan.dart';
import '../model/paywall_theme.dart';
import '../widgets/paywall_legal_footer.dart';
import '../widgets/paywall_shared_parts.dart';

/// 桌面/Web 宽屏横向 3 列高转化收银台模板（窄屏 `< 720px` 自动切换竖向堆叠）。
class HorizontalPaywallView extends StatelessWidget {
  final PaywallController controller;
  final PaywallTheme theme;
  final PaywallLinks links;
  final List<PaywallFeature> features;
  final WidgetBuilder? heroBuilder;
  final VoidCallback onClose;
  final Future<void> Function({PaywallPlan? overridePlan}) onPurchase;
  final VoidCallback onRestore;

  const HorizontalPaywallView({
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
    final bgColor = theme.resolveBackground(context);
    final textColor = theme.resolveText(context);
    final secondaryColor = theme.resolveSecondaryText(context);
    final primary = theme.resolvePrimary(context);
    final selected = controller.selectedPlan;

    final displayTitle =
        (selected?.headline != null && selected!.headline!.isNotEmpty)
            ? selected.headline!
            : controller.strings.title;
    final displaySubtitle =
        (selected?.subheadline != null && selected!.subheadline!.isNotEmpty)
            ? selected.subheadline!
            : controller.strings.subtitle;

    return Container(
      color: bgColor,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header bar
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 20, 16, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (heroBuilder != null) ...[
                  heroBuilder!(context),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        displayTitle,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                          color: textColor,
                        ),
                      ),
                      if (displaySubtitle != null &&
                          displaySubtitle.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Text(
                          displaySubtitle,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: secondaryColor,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  onPressed: controller.isBusy ? null : onClose,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: secondaryColor,
                  ),
                  tooltip: 'Close',
                ),
              ],
            ),
          ),
          // Shared feature pills
          if (features.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 2, 24, 14),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final f in features)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: primary.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (f.icon != null) ...[
                            Icon(f.icon, size: 13.5, color: primary),
                            const SizedBox(width: 6),
                          ],
                          Text(
                            f.text,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: textColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          // Responsive 3-column / vertical plan grid
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (controller.isLoadingPlans)
                    PaywallPlansSkeleton(theme: theme, count: 3)
                  else
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final isWide = constraints.maxWidth >= 720 &&
                            controller.plans.length >= 2;
                        if (isWide) {
                          return IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (int i = 0;
                                    i < controller.plans.length;
                                    i++) ...[
                                  if (i > 0) const SizedBox(width: 14),
                                  Expanded(
                                    child: _HorizontalPlanCard(
                                      plan: controller.plans[i],
                                      isSelected: selected?.id ==
                                          controller.plans[i].id,
                                      isBusy: controller.isBusy,
                                      isPurchasingThis:
                                          controller.isPurchasing &&
                                              selected?.id ==
                                                  controller.plans[i].id,
                                      expandToFill: true,
                                      ctaLabel: _ctaForPlan(
                                          controller.plans[i], controller),
                                      theme: theme,
                                      onSelect: () => controller
                                          .selectPlan(controller.plans[i]),
                                      onPurchase: () {
                                        controller
                                            .selectPlan(controller.plans[i]);
                                        onPurchase(
                                          overridePlan: controller.plans[i],
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        }
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (int i = 0;
                                i < controller.plans.length;
                                i++) ...[
                              if (i > 0) const SizedBox(height: 12),
                              _HorizontalPlanCard(
                                plan: controller.plans[i],
                                isSelected:
                                    selected?.id == controller.plans[i].id,
                                isBusy: controller.isBusy,
                                isPurchasingThis: controller.isPurchasing &&
                                    selected?.id == controller.plans[i].id,
                                expandToFill: false,
                                ctaLabel: _ctaForPlan(
                                    controller.plans[i], controller),
                                theme: theme,
                                onSelect: () =>
                                    controller.selectPlan(controller.plans[i]),
                                onPurchase: () {
                                  controller.selectPlan(controller.plans[i]);
                                  onPurchase(
                                    overridePlan: controller.plans[i],
                                  );
                                },
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  const SizedBox(height: 14),
                  PaywallErrorBanner(
                    message: controller.errorMessage,
                    isRestore: controller.isRestoreError,
                  ),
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
          ),
        ],
      ),
    );
  }

  String _ctaForPlan(PaywallPlan plan, PaywallController ctrl) {
    if (plan.ctaText != null && plan.ctaText!.isNotEmpty) {
      return plan.ctaText!;
    }
    if (plan.hasTrial) {
      return ctrl.strings.freeTrialCtaTemplate
          .replaceAll('{days}', '${plan.trialDays}');
    }
    return '${ctrl.strings.subscribeCtaPrefix} ${plan.title}';
  }
}

class _HorizontalPlanCard extends StatelessWidget {
  final PaywallPlan plan;
  final bool isSelected;
  final bool isBusy;
  final bool isPurchasingThis;
  final bool expandToFill;
  final String ctaLabel;
  final PaywallTheme theme;
  final VoidCallback onSelect;
  final VoidCallback onPurchase;

  const _HorizontalPlanCard({
    required this.plan,
    required this.isSelected,
    required this.isBusy,
    required this.isPurchasingThis,
    required this.expandToFill,
    required this.ctaLabel,
    required this.theme,
    required this.onSelect,
    required this.onPurchase,
  });

  @override
  Widget build(BuildContext context) {
    final primary = theme.resolvePrimary(context);
    final textColor = theme.resolveText(context);
    final secondaryColor = theme.resolveSecondaryText(context);
    final cardBg = isSelected
        ? theme.resolveSelectedCard(context)
        : theme.resolveCard(context);
    final borderColor =
        isSelected ? primary : secondaryColor.withValues(alpha: 0.22);

    return GestureDetector(
      onTap: isBusy ? null : onSelect,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(theme.cardRadius),
          border: Border.all(
            color: borderColor,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Badge row
            SizedBox(
              height: 24,
              child: plan.badgeText != null && plan.badgeText!.isNotEmpty
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: theme.resolveBadge(context),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          plan.badgeText!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.3,
                            color: theme.resolveBadgeText(context),
                          ),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            const SizedBox(height: 8),
            Text(
              plan.title,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: textColor,
              ),
            ),
            const SizedBox(height: 8),
            // Price row
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Flexible(
                  child: Text(
                    plan.localizedPrice,
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: isSelected ? primary : textColor,
                    ),
                  ),
                ),
                if (plan.originalPrice != null &&
                    plan.originalPrice!.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    plan.originalPrice!,
                    style: TextStyle(
                      fontSize: 13,
                      decoration: TextDecoration.lineThrough,
                      color: secondaryColor,
                    ),
                  ),
                ],
              ],
            ),
            if (plan.pricePerUnitText != null &&
                plan.pricePerUnitText!.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                plan.pricePerUnitText!,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: primary,
                ),
              ),
            ],
            if (plan.description != null && plan.description!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                plan.description!,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: secondaryColor,
                ),
              ),
            ],
            if (plan.specificPerks != null &&
                plan.specificPerks!.isNotEmpty) ...[
              const SizedBox(height: 14),
              Divider(
                height: 1,
                color: secondaryColor.withValues(alpha: 0.16),
              ),
              const SizedBox(height: 12),
              for (final perk in plan.specificPerks!)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.check_circle_rounded,
                        size: 15,
                        color: primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          perk,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.35,
                            color: textColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            if (expandToFill) const Spacer(),
            const SizedBox(height: 12),
            SizedBox(
              height: 42,
              child: isSelected
                  ? FilledButton(
                      onPressed: isBusy ? null : onPurchase,
                      style: FilledButton.styleFrom(
                        backgroundColor: primary,
                        shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(theme.buttonRadius),
                        ),
                      ),
                      child: isPurchasingThis
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: theme.resolveBadgeText(context),
                              ),
                            )
                          : Text(
                              ctaLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: theme.resolveBadgeText(context),
                              ),
                            ),
                    )
                  : OutlinedButton(
                      onPressed: isBusy ? null : onPurchase,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: textColor,
                        side: BorderSide(
                          color: secondaryColor.withValues(alpha: 0.35),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(theme.buttonRadius),
                        ),
                      ),
                      child: Text(
                        ctaLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
