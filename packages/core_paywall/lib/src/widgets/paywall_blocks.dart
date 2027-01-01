import 'package:flutter/material.dart';

import '../controller/paywall_controller.dart';
import '../model/paywall_plan.dart';
import '../model/paywall_theme.dart';
import 'paywall_shared_parts.dart';

/// 宽幅顶部 Hero 横幅积木（宽幅视觉图 + 底部渐变无缝融入背景 + 居中主副标题）。
class PaywallHeroBanner extends StatelessWidget {
  final Widget media;
  final String title;
  final String? subtitle;
  final PaywallTheme theme;
  final double aspectRatio;
  final EdgeInsetsGeometry textPadding;

  const PaywallHeroBanner({
    super.key,
    required this.media,
    required this.title,
    this.subtitle,
    this.theme = const PaywallTheme(),
    this.aspectRatio = 16 / 6.8,
    this.textPadding = const EdgeInsets.symmetric(horizontal: 20),
  });

  @override
  Widget build(BuildContext context) {
    final backgroundColor = theme.resolveBackground(context);
    final textColor = theme.resolveText(context);
    final secondaryColor = theme.resolveSecondaryText(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: aspectRatio,
          child: Stack(
            fit: StackFit.expand,
            children: [
              media,
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.45, 0.82, 1.0],
                      colors: [
                        backgroundColor.withValues(alpha: 0.0),
                        backgroundColor.withValues(alpha: 0.65),
                        backgroundColor,
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: textPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  color: textColor,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.35,
                    color: secondaryColor,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 等高套餐卡片积木（默认 `minHeight: 74`，避免年付/月付卡片高度不一致）。
class PaywallPackageCard extends StatelessWidget {
  final PaywallPlan plan;
  final bool selected;
  final PaywallTheme theme;
  final VoidCallback onTap;
  final double minHeight;

  const PaywallPackageCard({
    super.key,
    required this.plan,
    required this.selected,
    required this.theme,
    required this.onTap,
    this.minHeight = 74,
  });

  @override
  Widget build(BuildContext context) {
    final primary = theme.resolvePrimary(context);
    final textColor = theme.resolveText(context);
    final secondaryColor = theme.resolveSecondaryText(context);

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        constraints: BoxConstraints(minHeight: minHeight),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: selected
              ? theme.resolveSelectedCard(context)
              : theme.resolveCard(context),
          borderRadius: BorderRadius.circular(theme.cardRadius),
          border: Border.all(
            color: selected ? primary : Theme.of(context).dividerColor,
            width: selected ? 1.8 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: selected ? primary : secondaryColor,
              size: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        plan.title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: textColor,
                        ),
                      ),
                      if (plan.badgeText != null && plan.badgeText!.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: theme.resolveBadge(context),
                            borderRadius: BorderRadius.circular(6),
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
                    ],
                  ),
                  if (plan.description != null && plan.description!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        plan.description!,
                        style: TextStyle(fontSize: 12, color: secondaryColor),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 130),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    plan.localizedPrice,
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: textColor,
                    ),
                  ),
                  if (plan.originalPrice != null &&
                      plan.originalPrice!.isNotEmpty)
                    Text(
                      plan.originalPrice!,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontSize: 11,
                        color: secondaryColor,
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                  if (plan.pricePerUnitText != null &&
                      plan.pricePerUnitText!.isNotEmpty)
                    Text(
                      plan.pricePerUnitText!,
                      textAlign: TextAlign.end,
                      style: TextStyle(fontSize: 11, color: secondaryColor),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 绑定 [PaywallController] 的套餐列表积木（自动处理加载骨架、空态与选中切换）。
class PaywallPlanList extends StatelessWidget {
  final PaywallController controller;
  final PaywallTheme theme;
  final double spacing;
  final double cardMinHeight;

  const PaywallPlanList({
    super.key,
    required this.controller,
    required this.theme,
    this.spacing = 10,
    this.cardMinHeight = 74,
  });

  @override
  Widget build(BuildContext context) {
    final secondaryColor = theme.resolveSecondaryText(context);
    final selected = controller.selectedPlan;

    if (controller.isLoadingPlans) {
      return PaywallPlansSkeleton(theme: theme);
    }
    if (controller.plans.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Text(
          controller.strings.emptyPlansText,
          textAlign: TextAlign.center,
          style: TextStyle(color: secondaryColor),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < controller.plans.length; i++) ...[
          PaywallPackageCard(
            plan: controller.plans[i],
            selected: selected?.id == controller.plans[i].id,
            theme: theme,
            minHeight: cardMinHeight,
            onTap: () => controller.selectPlan(controller.plans[i]),
          ),
          if (i < controller.plans.length - 1) SizedBox(height: spacing),
        ],
      ],
    );
  }
}

/// 单行安心提示条积木（例如 `Cancel anytime · Your local data is NEVER locked`）。
class PaywallTrustNote extends StatelessWidget {
  final String text;
  final PaywallTheme theme;
  final IconData icon;

  const PaywallTrustNote({
    super.key,
    required this.text,
    this.theme = const PaywallTheme(),
    this.icon = Icons.verified_user_outlined,
  });

  @override
  Widget build(BuildContext context) {
    final secondaryColor = theme.resolveSecondaryText(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 13.5, color: secondaryColor),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: secondaryColor,
            ),
          ),
        ),
      ],
    );
  }
}

/// 精简权益卖点列表积木（适用于首屏 3～4 条高转化卖点）。
class PaywallFeatureList extends StatelessWidget {
  final List<PaywallFeature> features;
  final PaywallTheme theme;
  final bool showContainer;

  const PaywallFeatureList({
    super.key,
    required this.features,
    this.theme = const PaywallTheme(),
    this.showContainer = true,
  });

  @override
  Widget build(BuildContext context) {
    if (features.isEmpty) return const SizedBox.shrink();
    final primary = theme.resolvePrimary(context);
    final textColor = theme.resolveText(context);

    final list = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (int i = 0; i < features.length; i++) ...[
          if (i > 0) const SizedBox(height: 9),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  features[i].icon ?? Icons.check_circle_rounded,
                  size: 17,
                  color: primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  features[i].text,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: textColor,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );

    if (!showContainer) return list;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: primary.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(theme.cardRadius),
        border: Border.all(color: primary.withValues(alpha: 0.14)),
      ),
      child: list,
    );
  }
}

/// Free vs. Pro 对比表积木。
class PaywallComparisonTable extends StatelessWidget {
  final List<PaywallFeature> features;
  final String freeLabel;
  final String proLabel;
  final PaywallTheme theme;

  const PaywallComparisonTable({
    super.key,
    required this.features,
    this.freeLabel = 'Free',
    this.proLabel = 'Pro',
    this.theme = const PaywallTheme(),
  });

  @override
  Widget build(BuildContext context) {
    if (features.isEmpty) return const SizedBox.shrink();
    final primary = theme.resolvePrimary(context);
    final textColor = theme.resolveText(context);
    final secondaryColor = theme.resolveSecondaryText(context);
    final cardColor = theme.resolveCard(context);
    final borderColor = Theme.of(context).dividerColor;

    return Container(
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(theme.cardRadius),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                const Expanded(child: SizedBox.shrink()),
                SizedBox(
                  width: 64,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      freeLabel,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: secondaryColor,
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 64,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      proLabel,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: primary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: borderColor),
          for (int i = 0; i < features.length; i++) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      features[i].text,
                      style: TextStyle(fontSize: 13, color: textColor),
                    ),
                  ),
                  SizedBox(
                    width: 64,
                    child: Center(
                      child: features[i].includedInFree
                          ? Icon(
                              Icons.check_rounded,
                              size: 18,
                              color: secondaryColor,
                            )
                          : Text(
                              '—',
                              style: TextStyle(
                                fontSize: 14,
                                color: secondaryColor,
                              ),
                            ),
                    ),
                  ),
                  SizedBox(
                    width: 64,
                    child: Center(
                      child: Icon(
                        Icons.check_circle_rounded,
                        size: 18,
                        color: primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (i < features.length - 1) Divider(height: 1, color: borderColor),
          ],
        ],
      ),
    );
  }
}
