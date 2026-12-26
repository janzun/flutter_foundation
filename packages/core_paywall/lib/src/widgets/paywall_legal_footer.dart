import 'package:flutter/material.dart';

import '../model/paywall_plan.dart';
import '../model/paywall_strings.dart';
import '../model/paywall_theme.dart';

/// 独立合规页脚小组件（可单独拆出给自绘付费墙使用）。
class PaywallLegalFooter extends StatelessWidget {
  final String disclaimer;
  final PaywallStrings strings;
  final PaywallLinks links;
  final PaywallTheme theme;
  final bool showRestore;
  final bool isRestoring;
  final VoidCallback? onRestore;

  const PaywallLegalFooter({
    super.key,
    required this.disclaimer,
    required this.strings,
    required this.links,
    this.theme = const PaywallTheme(),
    this.showRestore = false,
    this.isRestoring = false,
    this.onRestore,
  });

  @override
  Widget build(BuildContext context) {
    final secondaryColor = theme.resolveSecondaryText(context);
    final linkStyle = theme.resolveFooterLinkStyle(context);
    final disclaimerStyle = theme.resolveDisclaimerStyle(context);
    final hasTerms = links.onOpenTerms != null ||
        (links.termsUrl != null && links.onOpenUrl != null);
    final hasPrivacy = links.onOpenPrivacy != null ||
        (links.privacyUrl != null && links.onOpenUrl != null);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          disclaimer,
          textAlign: TextAlign.center,
          style: disclaimerStyle,
        ),
        const SizedBox(height: 4),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            if (showRestore && onRestore != null) ...[
              if (isRestoring)
                _RestoringIndicator(
                  style: linkStyle,
                  color: linkStyle.color ?? secondaryColor,
                )
              else
                _FooterLink(
                  label: strings.restoreText,
                  style: linkStyle,
                  onTap: onRestore,
                ),
              if (hasTerms || hasPrivacy) _DotDivider(color: secondaryColor),
            ],
            if (hasTerms) ...[
              _FooterLink(
                label: strings.termsText,
                style: linkStyle,
                onTap: () {
                  if (links.onOpenTerms != null) {
                    links.onOpenTerms!();
                  } else if (links.termsUrl != null) {
                    links.onOpenUrl?.call(links.termsUrl!);
                  }
                },
              ),
              if (hasPrivacy) _DotDivider(color: secondaryColor),
            ],
            if (hasPrivacy)
              _FooterLink(
                label: strings.privacyText,
                style: linkStyle,
                onTap: () {
                  if (links.onOpenPrivacy != null) {
                    links.onOpenPrivacy!();
                  } else if (links.privacyUrl != null) {
                    links.onOpenUrl?.call(links.privacyUrl!);
                  }
                },
              ),
          ],
        ),
      ],
    );
  }
}

class _FooterLink extends StatelessWidget {
  final String label;
  final TextStyle style;
  final VoidCallback? onTap;

  const _FooterLink({
    required this.label,
    required this.style,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Text(
            label,
            style: style,
          ),
        ),
      ),
    );
  }
}

class _RestoringIndicator extends StatelessWidget {
  final TextStyle style;
  final Color color;

  const _RestoringIndicator({
    required this.style,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.maybeLocaleOf(context);
    final isZh = locale?.languageCode.toLowerCase().startsWith('zh') ?? false;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 11,
            height: 11,
            child: CircularProgressIndicator(
              strokeWidth: 1.6,
              color: color,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            isZh ? '恢复中...' : 'Restoring...',
            style: style.copyWith(decoration: TextDecoration.none),
          ),
        ],
      ),
    );
  }
}

class _DotDivider extends StatelessWidget {
  final Color color;

  const _DotDivider({required this.color});

  @override
  Widget build(BuildContext context) {
    return Text(
      '·',
      style: TextStyle(fontSize: 12, color: color),
    );
  }
}
