import 'package:flutter/material.dart';

import '../controller/paywall_controller.dart';
import '../model/paywall_plan.dart';
import '../model/paywall_theme.dart';
import '../widgets/paywall_legal_footer.dart';
import '../widgets/paywall_shared_parts.dart';

/// 3 步透明试用时间轴模板（专为带试用订阅、Onboarding 结束页设计；切换至无试用 SKU 时自动收起试用文案，避免合规误导）。
class TimelinePaywallView extends StatelessWidget {
  final PaywallController controller;
  final PaywallTheme theme;
  final PaywallLinks links;
  final List<PaywallFeature> features;
  final WidgetBuilder? heroBuilder;
  final VoidCallback onClose;
  final VoidCallback onPurchase;
  final VoidCallback onRestore;

  const TimelinePaywallView({
    super.key,
    required this.controller,
    required this.theme,
    required this.links,
    this.features = const [],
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

    final showTimeline = selected != null && selected.hasTrial;
    final step3Subtitle = strings.timelineStep3SubtitleTemplate
        .replaceAll('{price}', selected?.localizedPrice ?? '');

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
                            ] else
                              const SafeArea(
                                bottom: false,
                                child: SizedBox(height: 52),
                              ),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 24),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    strings.title,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 24,
                                      fontWeight: FontWeight.w800,
                                      color: textColor,
                                    ),
                                  ),
                                  if (strings.subtitle != null) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      strings.subtitle!,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: secondaryColor,
                                      ),
                                    ),
                                  ],
                                  if (showTimeline) ...[
                                    const SizedBox(height: 24),
                                    _TimelineStep(
                                      icon: Icons.lock_open_rounded,
                                      title: strings.timelineStep1Title,
                                      subtitle: strings.timelineStep1Subtitle,
                                      theme: theme,
                                      isFirst: true,
                                    ),
                                    _TimelineStep(
                                      icon: Icons.notifications_active_rounded,
                                      title: strings.timelineStep2Title,
                                      subtitle: strings.timelineStep2Subtitle,
                                      theme: theme,
                                    ),
                                    _TimelineStep(
                                      icon: Icons.star_rounded,
                                      title: strings.timelineStep3Title,
                                      subtitle: step3Subtitle,
                                      theme: theme,
                                      isLast: true,
                                    ),
                                  ],
                                  if (features.isNotEmpty) ...[
                                    const SizedBox(height: 18),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 12,
                                      ),
                                      decoration: BoxDecoration(
                                        color: primary.withValues(alpha: 0.05),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color:
                                              primary.withValues(alpha: 0.14),
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          for (int i = 0;
                                              i < features.length;
                                              i++) ...[
                                            if (i > 0)
                                              const SizedBox(height: 8),
                                            Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Icon(
                                                  features[i].icon ??
                                                      Icons
                                                          .check_circle_rounded,
                                                  size: 16,
                                                  color: primary,
                                                ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: Text(
                                                    features[i].text,
                                                    style: TextStyle(
                                                      fontSize: 13,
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
                                  if (controller.isLoadingPlans) ...[
                                    const SizedBox(height: 20),
                                    PaywallPlansSkeleton(theme: theme, count: 2),
                                  ] else if (controller.plans.isEmpty) ...[
                                    const SizedBox(height: 20),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 16,
                                      ),
                                      child: Text(
                                        strings.emptyPlansText,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(color: secondaryColor),
                                      ),
                                    ),
                                  ] else ...[
                                    const SizedBox(height: 20),
                                    if (controller.plans.length == 2)
                                      IntrinsicHeight(
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children:
                                              controller.plans.map((plan) {
                                            final isSelected =
                                                selected?.id == plan.id;
                                            return Expanded(
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 4,
                                                ),
                                                child: _TimelinePlanChip(
                                                  plan: plan,
                                                  isSelected: isSelected,
                                                  theme: theme,
                                                  onTap: () => controller
                                                      .selectPlan(plan),
                                                ),
                                              ),
                                            );
                                          }).toList(),
                                        ),
                                      )
                                    else
                                      Column(
                                        children: [
                                          for (final plan in controller.plans)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                bottom: 10,
                                              ),
                                              child: _TimelinePlanChip(
                                                plan: plan,
                                                isSelected:
                                                    selected?.id == plan.id,
                                                theme: theme,
                                                onTap: () => controller
                                                    .selectPlan(plan),
                                              ),
                                            ),
                                        ],
                                      ),
                                  ],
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
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PaywallErrorBanner(
                            message: controller.errorMessage,
                            isRestore: controller.isRestoreError,
                            isLoadError: controller.isLoadError,
                          ),
                          PaywallCtaButton(
                            label: controller.resolvedCtaText,
                            isLoading: controller.isPurchasing,
                            enabled:
                                selected != null && !controller.isRestoring,
                            theme: theme,
                            onPressed: onPurchase,
                          ),
                          const SizedBox(height: 12),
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

class _TimelinePlanChip extends StatelessWidget {
  final PaywallPlan plan;
  final bool isSelected;
  final PaywallTheme theme;
  final VoidCallback onTap;

  const _TimelinePlanChip({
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
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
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
        child: Column(
          children: [
            if (plan.badgeText != null && plan.badgeText!.isNotEmpty) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 4),
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.resolveBadge(context),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  plan.badgeText!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: theme.resolveBadgeText(context),
                  ),
                ),
              ),
            ],
            Text(
              plan.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: textColor,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              plan.localizedPrice,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: primary,
              ),
            ),
            if (plan.pricePerUnitText != null &&
                plan.pricePerUnitText!.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                plan.pricePerUnitText!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: secondaryColor),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TimelineStep extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final PaywallTheme theme;
  final bool isFirst;
  final bool isLast;

  const _TimelineStep({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.theme,
    this.isFirst = false,
    this.isLast = false,
  });

  @override
  Widget build(BuildContext context) {
    final primary = theme.resolvePrimary(context);
    final textColor = theme.resolveText(context);
    final secondaryColor = theme.resolveSecondaryText(context);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 36,
            child: Column(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: primary.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 17, color: primary),
                ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: primary.withValues(alpha: 0.25),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 4 : 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: textColor,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 13,
                      color: secondaryColor,
                      height: 1.35,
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
