import 'package:flutter/material.dart';

import '../controller/paywall_controller.dart';
import '../model/paywall_enums.dart';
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
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header bar
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(width: 44),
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
              if (heroBuilder != null) ...[
                const SizedBox(height: 12),
                heroBuilder!(context),
              ],
              // Shared feature pills
              if (features.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 10, 0, 14),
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
                              Flexible(
                                child: Text(
                                  f.text,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: textColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                )
              else
                const SizedBox(height: 12),
              // Responsive 3-column / vertical plan grid
              if (controller.isLoadingPlans)
                PaywallPlansSkeleton(theme: theme, count: 3)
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
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isWide = constraints.maxWidth >= 720 &&
                        controller.plans.length >= 2;
                    if (isWide) {
                      // 每行最多展示 3 列，避免 4+ 个方案横向过度挤压
                      final rows = <Widget>[];
                      for (int start = 0;
                          start < controller.plans.length;
                          start += 3) {
                        final end = (start + 3 < controller.plans.length)
                            ? start + 3
                            : controller.plans.length;
                        final chunk = controller.plans.sublist(start, end);
                        if (start > 0) rows.add(const SizedBox(height: 14));
                        rows.add(
                          IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (int i = 0; i < chunk.length; i++) ...[
                                  if (i > 0) const SizedBox(width: 14),
                                  Expanded(
                                    child: _HorizontalPlanCard(
                                      plan: chunk[i],
                                      isSelected: selected?.id == chunk[i].id,
                                      isBusy: controller.isBusy,
                                      isPurchasingThis:
                                          controller.isPurchasing &&
                                              selected?.id == chunk[i].id,
                                      expandToFill: true,
                                      ctaLabel:
                                          _ctaForPlan(chunk[i], controller),
                                      theme: theme,
                                      onSelect: () =>
                                          controller.selectPlan(chunk[i]),
                                      onPurchase: () {
                                        controller.selectPlan(chunk[i]);
                                        onPurchase(overridePlan: chunk[i]);
                                      },
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      }
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: rows,
                      );
                    }
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (int i = 0; i < controller.plans.length; i++) ...[
                          if (i > 0) const SizedBox(height: 12),
                          _HorizontalPlanCard(
                            plan: controller.plans[i],
                            isSelected:
                                selected?.id == controller.plans[i].id,
                            isBusy: controller.isBusy,
                            isPurchasingThis: controller.isPurchasing &&
                                selected?.id == controller.plans[i].id,
                            expandToFill: false,
                            ctaLabel:
                                _ctaForPlan(controller.plans[i], controller),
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
                isLoadError: controller.isLoadError,
              ),
              PaywallLegalFooter(
                disclaimer: _resolvedMultiCardDisclaimer(controller),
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
    );
  }

  /// 多卡均可一键直购：若页面含任何自动续费方案且当前选中项非自动续费，仍需追加自动续费合规披露
  String _resolvedMultiCardDisclaimer(PaywallController ctrl) {
    final base = ctrl.resolvedLegalDisclaimer;
    final selected = ctrl.selectedPlan;
    final hasAnyAutoRenew = ctrl.plans
        .any((p) => p.billingType == PlanBillingType.autoRenewable);
    if (hasAnyAutoRenew &&
        selected != null &&
        selected.billingType != PlanBillingType.autoRenewable) {
      return '$base ${ctrl.strings.autoRenewDisclaimer}';
    }
    return base;
  }

  String _ctaForPlan(PaywallPlan plan, PaywallController ctrl) {
    if (plan.ctaText != null && plan.ctaText!.isNotEmpty) {
      return plan.ctaText!;
    }
    switch (plan.billingType) {
      case PlanBillingType.autoRenewable:
        if (plan.hasTrial) {
          return ctrl.strings.freeTrialCtaTemplate
              .replaceAll('{days}', '${plan.trialDays}');
        }
        return '${ctrl.strings.subscribeCtaPrefix} ${plan.title}';
      case PlanBillingType.nonRenewing:
        return '${ctrl.strings.nonRenewingCtaPrefix} ${plan.title}';
      case PlanBillingType.lifetime:
        return '${ctrl.strings.lifetimeCtaPrefix} · ${plan.localizedPrice}';
      case PlanBillingType.consumable:
        return '${ctrl.strings.consumableCtaPrefix} · ${plan.localizedPrice}';
    }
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
            // Badge row (使用 minHeight 避免大字号裁切)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 24),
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
            // Price row (Wrap 防窄卡或大字号横向溢出)
            Wrap(
              spacing: 8,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  plan.localizedPrice,
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: isSelected ? primary : textColor,
                  ),
                ),
                if (plan.originalPrice != null &&
                    plan.originalPrice!.isNotEmpty)
                  Text(
                    plan.originalPrice!,
                    style: TextStyle(
                      fontSize: 13,
                      decoration: TextDecoration.lineThrough,
                      color: secondaryColor,
                    ),
                  ),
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
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 42),
              child: isSelected
                  ? FilledButton(
                      onPressed: isBusy ? null : onPurchase,
                      style: FilledButton.styleFrom(
                        backgroundColor: primary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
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
                              textAlign: TextAlign.center,
                              maxLines: 2,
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
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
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
                        textAlign: TextAlign.center,
                        maxLines: 2,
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
