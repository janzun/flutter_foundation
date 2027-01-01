import 'dart:async';

import 'package:flutter/material.dart';

import 'controller/paywall_controller.dart';
import 'model/paywall_enums.dart';
import 'model/paywall_plan.dart';
import 'model/paywall_result.dart';
import 'model/paywall_strings.dart';
import 'model/paywall_theme.dart';
import 'templates/classic_paywall_view.dart';
import 'templates/comparison_paywall_view.dart';
import 'templates/consumable_paywall_view.dart';
import 'templates/horizontal_paywall_view.dart';
import 'templates/single_purchase_sheet_view.dart';
import 'templates/timeline_paywall_view.dart';
import 'widgets/paywall_retention_dialog.dart';
import 'widgets/paywall_scaffold.dart';

/// 自定义付费墙滚动区构建器（搭配 [Paywall.custom] 使用）：
/// 由业务方使用 [PaywallHeroBanner] / [PaywallPlanList] / [PaywallComparisonTable] /
/// [PaywallLegalFooter] 等积木自由拼装滚动内容，底座统一托管关闭、恢复、粘性 CTA 与交易闭环。
typedef PaywallCustomBodyBuilder = Widget Function(
  BuildContext context,
  PaywallController controller,
  VoidCallback onRestore,
);

/// 付费墙对外唯一门面入口。
class Paywall {
  Paywall._();

  /// 自定义布局入口（对标 RevenueCat FooterView）：
  /// 中间滚动体由 [bodyBuilder] 使用积木原语自由拼装，底座自动托管全屏/弹窗呈现、
  /// 悬浮关闭、右上轻字 Restore、极简粘性 CTA 底栏、退出挽留弹窗与交易状态机。
  static Future<PaywallResult> custom(
    BuildContext context, {
    required String placement,
    required FutureOr<List<PaywallPlan>> plans,
    required PaywallLinks links,
    required PaywallPurchaseHandler onPurchase,
    required PaywallCustomBodyBuilder bodyBuilder,
    PaywallRestoreHandler? onRestore,
    PaywallBeforePurchaseHook? onBeforePurchase,
    PaywallEventCallback? onEvent,
    PaywallPresentation presentation = PaywallPresentation.fullScreen,
    PaywallChannel channel = PaywallChannel.overseas,
    PaywallStrings? strings,
    PaywallTheme theme = const PaywallTheme(),
    String? initialSelectedPlanId,
    RetentionConfig? retentionConfig,
    RetentionConfig? Function()? retentionConfigBuilder,
    bool showFloatingRestore = true,
  }) {
    return _launch(
      context,
      placement: placement,
      plans: plans,
      links: links,
      onPurchase: onPurchase,
      onRestore: onRestore,
      onBeforePurchase: onBeforePurchase,
      onEvent: onEvent,
      template: PaywallTemplate.comparison,
      presentation: presentation,
      channel: channel,
      strings: strings,
      theme: theme,
      features: const [],
      initialSelectedPlanId: initialSelectedPlanId,
      retentionConfig: retentionConfig,
      retentionConfigBuilder: retentionConfigBuilder,
      customBodyBuilder: bodyBuilder,
      showFloatingRestore: showFloatingRestore,
    );
  }

  /// 全屏页面模式启动付费墙，返回最终结果（`purchased` / `restored` / `dismissed`）。
  static Future<PaywallResult> start(
    BuildContext context, {
    required String placement,
    required FutureOr<List<PaywallPlan>> plans,
    required PaywallLinks links,
    required PaywallPurchaseHandler onPurchase,
    PaywallRestoreHandler? onRestore,
    PaywallBeforePurchaseHook? onBeforePurchase,
    PaywallEventCallback? onEvent,
    PaywallTemplate template = PaywallTemplate.classic,
    PaywallChannel channel = PaywallChannel.overseas,
    PaywallStrings? strings,
    PaywallTheme theme = const PaywallTheme(),
    List<PaywallFeature> features = const [],
    String? initialSelectedPlanId,
    String? currentBalanceText,
    RetentionConfig? retentionConfig,
    RetentionConfig? Function()? retentionConfigBuilder,
    WidgetBuilder? heroBuilder,
    WidgetBuilder? contentBuilder,
  }) {
    return _launch(
      context,
      placement: placement,
      plans: plans,
      links: links,
      onPurchase: onPurchase,
      onRestore: onRestore,
      onBeforePurchase: onBeforePurchase,
      onEvent: onEvent,
      template: template,
      presentation: PaywallPresentation.fullScreen,
      channel: channel,
      strings: strings,
      theme: theme,
      features: features,
      initialSelectedPlanId: initialSelectedPlanId,
      currentBalanceText: currentBalanceText,
      retentionConfig: retentionConfig,
      retentionConfigBuilder: retentionConfigBuilder,
      heroBuilder: heroBuilder,
      contentBuilder: contentBuilder,
    );
  }

  /// 底部弹窗模式唤起付费墙，返回最终结果（`purchased` / `restored` / `dismissed`）。
  static Future<PaywallResult> show(
    BuildContext context, {
    required String placement,
    required FutureOr<List<PaywallPlan>> plans,
    required PaywallLinks links,
    required PaywallPurchaseHandler onPurchase,
    PaywallRestoreHandler? onRestore,
    PaywallBeforePurchaseHook? onBeforePurchase,
    PaywallEventCallback? onEvent,
    PaywallTemplate template = PaywallTemplate.classic,
    PaywallChannel channel = PaywallChannel.overseas,
    PaywallStrings? strings,
    PaywallTheme theme = const PaywallTheme(),
    List<PaywallFeature> features = const [],
    String? initialSelectedPlanId,
    String? currentBalanceText,
    RetentionConfig? retentionConfig,
    WidgetBuilder? heroBuilder,
    WidgetBuilder? contentBuilder,
  }) {
    return _launch(
      context,
      placement: placement,
      plans: plans,
      links: links,
      onPurchase: onPurchase,
      onRestore: onRestore,
      onBeforePurchase: onBeforePurchase,
      onEvent: onEvent,
      template: template,
      presentation: PaywallPresentation.bottomSheet,
      channel: channel,
      strings: strings,
      theme: theme,
      features: features,
      initialSelectedPlanId: initialSelectedPlanId,
      currentBalanceText: currentBalanceText,
      retentionConfig: retentionConfig,
      heroBuilder: heroBuilder,
      contentBuilder: contentBuilder,
    );
  }

  /// 桌面/Web 居中圆角弹窗模式唤起付费墙（默认使用横向 3 列模板并保留挽留弹窗）。
  static Future<PaywallResult> showDialog(
    BuildContext context, {
    required String placement,
    required FutureOr<List<PaywallPlan>> plans,
    required PaywallLinks links,
    required PaywallPurchaseHandler onPurchase,
    PaywallRestoreHandler? onRestore,
    PaywallBeforePurchaseHook? onBeforePurchase,
    PaywallEventCallback? onEvent,
    PaywallTemplate template = PaywallTemplate.horizontal,
    PaywallChannel channel = PaywallChannel.overseas,
    PaywallStrings? strings,
    PaywallTheme theme = const PaywallTheme(),
    List<PaywallFeature> features = const [],
    String? initialSelectedPlanId,
    String? currentBalanceText,
    RetentionConfig? retentionConfig,
    WidgetBuilder? heroBuilder,
    WidgetBuilder? contentBuilder,
  }) {
    return _launch(
      context,
      placement: placement,
      plans: plans,
      links: links,
      onPurchase: onPurchase,
      onRestore: onRestore,
      onBeforePurchase: onBeforePurchase,
      onEvent: onEvent,
      template: template,
      presentation: PaywallPresentation.dialog,
      channel: channel,
      strings: strings,
      theme: theme,
      features: features,
      initialSelectedPlanId: initialSelectedPlanId,
      currentBalanceText: currentBalanceText,
      retentionConfig: retentionConfig,
      heroBuilder: heroBuilder,
      contentBuilder: contentBuilder,
    );
  }

  static Future<PaywallResult> _launch(
    BuildContext context, {
    required String placement,
    required FutureOr<List<PaywallPlan>> plans,
    required PaywallLinks links,
    required PaywallPurchaseHandler onPurchase,
    PaywallRestoreHandler? onRestore,
    PaywallBeforePurchaseHook? onBeforePurchase,
    PaywallEventCallback? onEvent,
    required PaywallTemplate template,
    required PaywallPresentation presentation,
    required PaywallChannel channel,
    PaywallStrings? strings,
    required PaywallTheme theme,
    required List<PaywallFeature> features,
    String? initialSelectedPlanId,
    String? currentBalanceText,
    RetentionConfig? retentionConfig,
    RetentionConfig? Function()? retentionConfigBuilder,
    WidgetBuilder? heroBuilder,
    WidgetBuilder? contentBuilder,
    PaywallCustomBodyBuilder? customBodyBuilder,
    bool showFloatingRestore = true,
  }) async {
    assert(
      channel == PaywallChannel.overseas,
      'PaywallChannel.domestic is reserved and not yet implemented.',
    );

    final resolvedStrings = strings ?? PaywallStrings.en();
    final bool isBottomSheet = presentation == PaywallPresentation.bottomSheet ||
        (presentation == PaywallPresentation.auto &&
            (template == PaywallTemplate.consumable ||
                template == PaywallTemplate.singlePurchase));
    final bool isDialog = presentation == PaywallPresentation.dialog;

    final controller = PaywallController(
      placement: placement,
      template: template,
      plans: plans,
      strings: resolvedStrings,
      onPurchase: onPurchase,
      onRestore: onRestore,
      onBeforePurchase: onBeforePurchase,
      onEvent: onEvent,
      retentionConfig: isBottomSheet ? null : retentionConfig,
      retentionConfigBuilder: isBottomSheet ? null : retentionConfigBuilder,
      initialSelectedPlanId: initialSelectedPlanId,
    );

    PaywallResult? result;
    var hostMounted = false;
    void markHostMounted() => hostMounted = true;
    try {
      if (isDialog) {
        result = await showGeneralDialog<PaywallResult>(
          context: context,
          barrierDismissible: false,
          barrierLabel: 'Paywall',
          barrierColor: Colors.black54,
          transitionDuration: const Duration(milliseconds: 180),
          pageBuilder: (ctx, _, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Dialog(
                insetPadding: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                backgroundColor: theme.resolveBackground(ctx),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: 960,
                    maxHeight: 740,
                  ),
                  child: _PaywallHost(
                    controller: controller,
                    theme: theme,
                    links: links,
                    features: features,
                    currentBalanceText: currentBalanceText,
                    heroBuilder: heroBuilder,
                    contentBuilder: contentBuilder,
                    customBodyBuilder: customBodyBuilder,
                    showFloatingRestore: showFloatingRestore,
                    isFullScreen: false,
                    onMounted: markHostMounted,
                  ),
                ),
              ),
            ),
          ),
        );
      } else if (isBottomSheet) {
        result = await showModalBottomSheet<PaywallResult>(
          context: context,
          isScrollControlled: true,
          enableDrag: false,
          isDismissible: false,
          backgroundColor: theme.resolveBackground(context),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          builder: (_) => _PaywallHost(
            controller: controller,
            theme: theme,
            links: links,
            features: features,
            currentBalanceText: currentBalanceText,
            heroBuilder: heroBuilder,
            contentBuilder: contentBuilder,
            customBodyBuilder: customBodyBuilder,
            showFloatingRestore: showFloatingRestore,
            isFullScreen: false,
            onMounted: markHostMounted,
          ),
        );
      } else {
        result = await Navigator.of(context, rootNavigator: true).push<PaywallResult>(
          MaterialPageRoute<PaywallResult>(
            fullscreenDialog: true,
            builder: (_) => Scaffold(
              body: _PaywallHost(
                controller: controller,
                theme: theme,
                links: links,
                features: features,
                currentBalanceText: currentBalanceText,
                heroBuilder: heroBuilder,
                contentBuilder: contentBuilder,
                customBodyBuilder: customBodyBuilder,
                showFloatingRestore: showFloatingRestore,
                isFullScreen: true,
                onMounted: markHostMounted,
              ),
            ),
          ),
        );
      }
    } catch (_) {
      if (!hostMounted) {
        controller.dispose();
      }
      rethrow;
    }

    if (!hostMounted) {
      controller.dispose();
    }

    return result ?? const PaywallResult(outcome: PaywallOutcome.dismissed);
  }
}

class _PaywallHost extends StatefulWidget {
  final PaywallController controller;
  final PaywallTheme theme;
  final PaywallLinks links;
  final List<PaywallFeature> features;
  final String? currentBalanceText;
  final WidgetBuilder? heroBuilder;
  final WidgetBuilder? contentBuilder;
  final PaywallCustomBodyBuilder? customBodyBuilder;
  final bool showFloatingRestore;
  final bool isFullScreen;
  final VoidCallback onMounted;

  const _PaywallHost({
    required this.controller,
    required this.theme,
    required this.links,
    required this.features,
    this.currentBalanceText,
    this.heroBuilder,
    this.contentBuilder,
    this.customBodyBuilder,
    this.showFloatingRestore = true,
    required this.isFullScreen,
    required this.onMounted,
  });

  @override
  State<_PaywallHost> createState() => _PaywallHostState();
}

class _PaywallHostState extends State<_PaywallHost> {
  bool _isClosing = false;
  bool _isRetentionOpen = false;
  bool _dismissedEmitted = false;

  @override
  void initState() {
    super.initState();
    widget.onMounted();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.controller.notifyShown();
    });
  }

  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  Future<void> _handlePurchase({PaywallPlan? overridePlan}) async {
    if (_isClosing) return;
    final result = await widget.controller.purchase(overridePlan: overridePlan);
    if (result != null && mounted && !_isClosing) {
      _isClosing = true;
      Navigator.of(context).pop(result);
    }
  }

  Future<void> _handleRestore() async {
    if (_isClosing) return;
    final result = await widget.controller.restore();
    if (result != null && mounted && !_isClosing) {
      _isClosing = true;
      Navigator.of(context).pop(result);
    }
  }

  Future<void> _handleClose() async {
    final ctrl = widget.controller;
    if (ctrl.isBusy || _isClosing || _isRetentionOpen) return;

    if (ctrl.canTriggerRetention) {
      final activeRetention = ctrl.resolvedRetentionConfig!;
      _isRetentionOpen = true;
      ctrl.markRetentionShown();
      final offerPlan = activeRetention.offerPlan;
      final disclaimer = offerPlan != null
          ? ctrl.disclaimerForPlan(offerPlan)
          : (ctrl.selectedPlan != null
              ? ctrl.disclaimerForPlan(ctrl.selectedPlan)
              : null);
      bool accepted = false;
      try {
        accepted = await PaywallRetentionDialog.show(
          context,
          config: activeRetention,
          theme: widget.theme,
          disclaimer: disclaimer,
        );
      } finally {
        _isRetentionOpen = false;
      }
      if (!mounted) return;
      if (accepted) {
        ctrl.notifyRetentionAccepted(offerPlan);
        await _handlePurchase(overridePlan: offerPlan);
        return;
      }
    }

    if (_isClosing) return;
    _isClosing = true;
    if (!_dismissedEmitted) {
      _dismissedEmitted = true;
      ctrl.notifyDismissed();
    }
    if (mounted) {
      Navigator.of(context).pop(
        const PaywallResult(outcome: PaywallOutcome.dismissed),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleClose();
      },
      child: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          if (widget.customBodyBuilder != null) {
            return PaywallScaffold(
              controller: widget.controller,
              theme: widget.theme,
              onClose: _handleClose,
              onPurchase: _handlePurchase,
              onRestore: _handleRestore,
              showFloatingRestore: widget.showFloatingRestore,
              body: widget.customBodyBuilder!(
                context,
                widget.controller,
                _handleRestore,
              ),
            );
          }
          switch (widget.controller.template) {
            case PaywallTemplate.classic:
              return ClassicPaywallView(
                controller: widget.controller,
                theme: widget.theme,
                links: widget.links,
                features: widget.features,
                heroBuilder: widget.heroBuilder,
                onClose: _handleClose,
                onPurchase: _handlePurchase,
                onRestore: _handleRestore,
              );
            case PaywallTemplate.comparison:
              return ComparisonPaywallView(
                controller: widget.controller,
                theme: widget.theme,
                links: widget.links,
                features: widget.features,
                heroBuilder: widget.heroBuilder,
                onClose: _handleClose,
                onPurchase: _handlePurchase,
                onRestore: _handleRestore,
              );
            case PaywallTemplate.horizontal:
              return HorizontalPaywallView(
                controller: widget.controller,
                theme: widget.theme,
                links: widget.links,
                features: widget.features,
                heroBuilder: widget.heroBuilder,
                onClose: _handleClose,
                onPurchase: _handlePurchase,
                onRestore: _handleRestore,
              );
            case PaywallTemplate.timeline:
              return TimelinePaywallView(
                controller: widget.controller,
                theme: widget.theme,
                links: widget.links,
                features: widget.features,
                heroBuilder: widget.heroBuilder,
                onClose: _handleClose,
                onPurchase: _handlePurchase,
                onRestore: _handleRestore,
              );
            case PaywallTemplate.consumable:
              return ConsumablePaywallView(
                controller: widget.controller,
                theme: widget.theme,
                links: widget.links,
                currentBalanceText: widget.currentBalanceText,
                heroBuilder: widget.heroBuilder,
                isFullScreen: widget.isFullScreen,
                onClose: _handleClose,
                onPurchase: _handlePurchase,
                onRestore: _handleRestore,
              );
            case PaywallTemplate.singlePurchase:
              return SinglePurchaseSheetView(
                controller: widget.controller,
                theme: widget.theme,
                links: widget.links,
                heroBuilder: widget.heroBuilder,
                contentBuilder: widget.contentBuilder,
                isFullScreen: widget.isFullScreen,
                onClose: _handleClose,
                onPurchase: _handlePurchase,
                onRestore: _handleRestore,
              );
          }
        },
      ),
    );
  }
}
