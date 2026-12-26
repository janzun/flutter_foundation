import 'package:flutter/material.dart';

import '../controller/paywall_controller.dart';
import '../model/paywall_plan.dart';
import '../model/paywall_strings.dart';
import '../model/paywall_theme.dart';
import '../widgets/paywall_legal_footer.dart';
import '../widgets/paywall_shared_parts.dart';

/// 经典多套餐高转化模板（支持混合 SKU：订阅 + 免费试用条件时间轴 + 终身买断联动切换）。
class ClassicPaywallView extends StatelessWidget {
  final PaywallController controller;
  final PaywallTheme theme;
  final PaywallLinks links;
  final List<PaywallFeature> features;
  final WidgetBuilder? heroBuilder;
  final VoidCallback onClose;
  final VoidCallback onPurchase;
  final VoidCallback onRestore;

  const ClassicPaywallView({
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
    final primary = theme.resolvePrimary(context);
    final selected = controller.selectedPlan;
    final strings = controller.strings;

    final displayTitle =
        (selected?.headline != null && selected!.headline!.isNotEmpty)
            ? selected.headline!
            : strings.title;
    final displaySubtitle =
        (selected?.subheadline != null && selected!.subheadline!.isNotEmpty)
            ? selected.subheadline!
            : strings.subtitle;

    // 优先展示单品独有权益，否则回退全局权益列表
    final List<PaywallFeature> displayFeatures =
        (selected?.specificPerks != null && selected!.specificPerks!.isNotEmpty)
            ? selected.specificPerks!
                .map(
                  (e) => PaywallFeature(
                    icon: Icons.check_circle_rounded,
                    text: e,
                  ),
                )
                .toList()
            : features;

    final contentKey =
        '$displayTitle|${displaySubtitle ?? ''}|${displayFeatures.map((f) => f.text).join(',')}';
    final showTrialTimeline = selected != null && selected.hasTrial;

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
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 520),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (heroBuilder != null) ...[
                              heroBuilder!(context),
                              const SizedBox(height: 16),
                            ] else ...[
                              SafeArea(
                                bottom: false,
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 44),
                                  child: Center(
                                    child: Container(
                                      width: 58,
                                      height: 58,
                                      decoration: BoxDecoration(
                                        color: primary.withValues(alpha: 0.12),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        Icons.workspace_premium_rounded,
                                        size: 30,
                                        color: primary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                            ],
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  AnimatedSize(
                                    duration: const Duration(milliseconds: 200),
                                    curve: Curves.easeOutCubic,
                                    alignment: Alignment.topCenter,
                                    child: AnimatedSwitcher(
                                      duration:
                                          const Duration(milliseconds: 180),
                                      switchInCurve: Curves.easeOut,
                                      switchOutCurve: Curves.easeIn,
                                      child: Column(
                                        key: ValueKey<String>(contentKey),
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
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
                                            const SizedBox(height: 6),
                                            Text(
                                              displaySubtitle,
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                height: 1.35,
                                                color: secondaryColor,
                                              ),
                                            ),
                                          ],
                                          if (displayFeatures.isNotEmpty) ...[
                                            const SizedBox(height: 16),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 16,
                                                vertical: 12,
                                              ),
                                              decoration: BoxDecoration(
                                                color: primary.withValues(
                                                  alpha: 0.05,
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(14),
                                                border: Border.all(
                                                  color: primary.withValues(
                                                    alpha: 0.14,
                                                  ),
                                                ),
                                              ),
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  for (int i = 0;
                                                      i <
                                                          displayFeatures
                                                              .length;
                                                      i++) ...[
                                                    if (i > 0)
                                                      const SizedBox(height: 9),
                                                    Row(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Padding(
                                                          padding:
                                                              const EdgeInsets
                                                                  .only(top: 1),
                                                          child: Icon(
                                                            displayFeatures[i]
                                                                    .icon ??
                                                                Icons
                                                                    .check_circle_rounded,
                                                            size: 17,
                                                            color: primary,
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                          width: 10,
                                                        ),
                                                        Expanded(
                                                          child: Text(
                                                            displayFeatures[i]
                                                                .text,
                                                            style: TextStyle(
                                                              fontSize: 13.5,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w500,
                                                              color: textColor,
                                                              height: 1.3,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                  // 条件渲染的紧凑 3 步试用时间轴：仅选中带试用 SKU 时平滑展开
                                  AnimatedSize(
                                    duration: const Duration(milliseconds: 220),
                                    curve: Curves.easeOutCubic,
                                    alignment: Alignment.topCenter,
                                    child: showTrialTimeline
                                        ? Padding(
                                            padding:
                                                const EdgeInsets.only(top: 14),
                                            child: _CompactTrialTimeline(
                                              plan: selected,
                                              strings: strings,
                                              theme: theme,
                                            ),
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                  const SizedBox(height: 18),
                                  if (controller.isLoadingPlans)
                                    PaywallPlansSkeleton(theme: theme)
                                  else if (controller.plans.isEmpty)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 24,
                                      ),
                                      child: Text(
                                        strings.emptyPlansText,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(color: secondaryColor),
                                      ),
                                    )
                                  else
                                    ...controller.plans.map(
                                      (plan) => Padding(
                                        padding: EdgeInsets.only(
                                          top: plan.badgeText != null ? 6 : 0,
                                          bottom: 10,
                                        ),
                                        child: _PlanCard(
                                          plan: plan,
                                          isSelected: selected?.id == plan.id,
                                          theme: theme,
                                          onTap: () =>
                                              controller.selectPlan(plan),
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 4),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PaywallErrorBanner(
                            message: controller.errorMessage,
                            isRestore: controller.isRestoreError,
                            isLoadError: controller.isLoadError,
                          ),
                          if (strings.trustNote != null &&
                              strings.trustNote!.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.verified_user_outlined,
                                    size: 13.5,
                                    color: secondaryColor,
                                  ),
                                  const SizedBox(width: 5),
                                  Flexible(
                                    child: Text(
                                      strings.trustNote!,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w500,
                                        color: secondaryColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          PaywallCtaButton(
                            label: controller.resolvedCtaText,
                            isLoading: controller.isPurchasing,
                            enabled:
                                selected != null && !controller.isRestoring,
                            theme: theme,
                            onPressed: onPurchase,
                          ),
                          const SizedBox(height: 8),
                          PaywallLegalFooter(
                            disclaimer: controller.resolvedLegalDisclaimer,
                            strings: strings,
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
        ],
      ),
    );
  }
}

/// 紧凑型 3 步透明试用时间轴（仅在选中的套餐包含免费试用时展示）。
class _CompactTrialTimeline extends StatelessWidget {
  final PaywallPlan plan;
  final PaywallStrings strings;
  final PaywallTheme theme;

  const _CompactTrialTimeline({
    required this.plan,
    required this.strings,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final primary = theme.resolvePrimary(context);
    final textColor = theme.resolveText(context);
    final secondaryColor = theme.resolveSecondaryText(context);
    final step3Subtitle = strings.timelineStep3SubtitleTemplate
        .replaceAll('{price}', plan.localizedPrice);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: theme.resolveCard(context),
        borderRadius: BorderRadius.circular(theme.cardRadius),
        border: Border.all(
          color: secondaryColor.withValues(alpha: 0.16),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _CompactStepRow(
            icon: Icons.lock_open_rounded,
            title: strings.timelineStep1Title,
            subtitle: strings.timelineStep1Subtitle,
            primary: primary,
            textColor: textColor,
            secondaryColor: secondaryColor,
            showConnector: true,
          ),
          _CompactStepRow(
            icon: Icons.notifications_active_rounded,
            title: strings.timelineStep2Title,
            subtitle: strings.timelineStep2Subtitle,
            primary: primary,
            textColor: textColor,
            secondaryColor: secondaryColor,
            showConnector: true,
          ),
          _CompactStepRow(
            icon: Icons.star_rounded,
            title: strings.timelineStep3Title,
            subtitle: step3Subtitle,
            primary: primary,
            textColor: textColor,
            secondaryColor: secondaryColor,
            showConnector: false,
          ),
        ],
      ),
    );
  }
}

class _CompactStepRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color primary;
  final Color textColor;
  final Color secondaryColor;
  final bool showConnector;

  const _CompactStepRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.primary,
    required this.textColor,
    required this.secondaryColor,
    required this.showConnector,
  });

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 26,
            child: Column(
              children: [
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: primary.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 13.5, color: primary),
                ),
                if (showConnector)
                  Expanded(
                    child: Container(
                      width: 1.8,
                      margin: const EdgeInsets.symmetric(vertical: 2),
                      color: primary.withValues(alpha: 0.25),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: showConnector ? 10 : 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: textColor,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.3,
                      color: secondaryColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  final PaywallPlan plan;
  final bool isSelected;
  final PaywallTheme theme;
  final VoidCallback onTap;

  const _PlanCard({
    required this.plan,
    required this.isSelected,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final primary = theme.resolvePrimary(context);
    final textColor = theme.resolveText(context);
    final secondaryColor = theme.resolveSecondaryText(context);

    return GestureDetector(
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: isSelected
                  ? theme.resolveSelectedCard(context)
                  : theme.resolveCard(context),
              borderRadius: BorderRadius.circular(theme.cardRadius),
              border: Border.all(
                color: isSelected
                    ? primary
                    : secondaryColor.withValues(alpha: 0.2),
                width: isSelected ? 2 : 1,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  isSelected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: isSelected ? primary : secondaryColor,
                  size: 22,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        plan.title,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: textColor,
                        ),
                      ),
                      if (plan.description != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          plan.description!,
                          style: TextStyle(fontSize: 12, color: secondaryColor),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 2,
                        children: [
                          if (plan.originalPrice != null)
                            Text(
                              plan.originalPrice!,
                              style: TextStyle(
                                fontSize: 12,
                                color: secondaryColor,
                                decoration: TextDecoration.lineThrough,
                              ),
                            ),
                          Text(
                            plan.localizedPrice,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: textColor,
                            ),
                          ),
                        ],
                      ),
                      if (plan.pricePerUnitText != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          plan.pricePerUnitText!,
                          textAlign: TextAlign.end,
                          style: TextStyle(fontSize: 11, color: secondaryColor),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (plan.badgeText != null)
            Positioned(
              top: -9,
              right: 14,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: theme.resolveBadge(context),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  plan.badgeText!,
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
