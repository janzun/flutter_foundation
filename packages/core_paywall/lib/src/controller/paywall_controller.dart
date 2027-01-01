import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/paywall_enums.dart';
import '../model/paywall_event.dart';
import '../model/paywall_plan.dart';
import '../model/paywall_result.dart';
import '../model/paywall_strings.dart';

typedef PaywallPurchaseHandler = Future<PaywallPurchaseResult> Function(
  PaywallPlan plan,
);
typedef PaywallRestoreHandler = Future<PaywallPurchaseResult> Function();
typedef PaywallBeforePurchaseHook = Future<bool> Function(PaywallPlan plan);
typedef PaywallEventCallback = void Function(PaywallEvent event);

/// 付费墙状态、SKU 联动与合规逻辑控制器（可独立于 UI 使用）。
class PaywallController extends ChangeNotifier {
  final String placement;
  final PaywallTemplate template;
  List<PaywallPlan> _plans = const [];
  final PaywallStrings strings;
  final PaywallPurchaseHandler onPurchase;
  final PaywallRestoreHandler? onRestore;
  final PaywallBeforePurchaseHook? onBeforePurchase;
  final PaywallEventCallback? onEvent;
  final RetentionConfig? retentionConfig;

  PaywallPlan? _selectedPlan;
  bool _isLoadingPlans = false;
  bool _isPurchasing = false;
  bool _isRestoring = false;
  bool _disposed = false;
  String? _errorMessage;
  bool _isRestoreError = false;
  bool _isLoadError = false;
  bool _retentionShown = false;

  PaywallController({
    required this.placement,
    required this.template,
    required FutureOr<List<PaywallPlan>> plans,
    required this.strings,
    required this.onPurchase,
    this.onRestore,
    this.onBeforePurchase,
    this.onEvent,
    this.retentionConfig,
    String? initialSelectedPlanId,
  }) {
    if (plans is List<PaywallPlan>) {
      _applyPlans(plans, initialSelectedPlanId: initialSelectedPlanId);
    } else {
      _isLoadingPlans = true;
      plans.then((loaded) {
        if (_disposed) return;
        _isLoadingPlans = false;
        _isLoadError = false;
        _applyPlans(loaded, initialSelectedPlanId: initialSelectedPlanId);
        notifyListeners();
      }).catchError((Object error) {
        if (_disposed) return;
        _isLoadingPlans = false;
        _isLoadError = true;
        _isRestoreError = false;
        _errorMessage = error.toString();
        notifyListeners();
      });
    }
  }

  void _applyPlans(
    List<PaywallPlan> loaded, {
    String? initialSelectedPlanId,
  }) {
    _plans = loaded;
    if (_plans.isNotEmpty) {
      if (initialSelectedPlanId != null) {
        _selectedPlan = _plans.cast<PaywallPlan?>().firstWhere(
              (p) => p?.id == initialSelectedPlanId,
              orElse: () => _plans.first,
            );
      } else {
        _selectedPlan = _plans.first;
      }
    }
  }

  List<PaywallPlan> get plans => _plans;
  PaywallPlan? get selectedPlan => _selectedPlan;
  bool get isLoadingPlans => _isLoadingPlans;
  bool get isPurchasing => _isPurchasing;
  bool get isRestoring => _isRestoring;
  bool get isBusy => _isPurchasing || _isRestoring;
  String? get errorMessage => _errorMessage;
  bool get isRestoreError => _isRestoreError;
  bool get isLoadError => _isLoadError;
  bool get hasRetentionShown => _retentionShown;
  bool get isDisposed => _disposed;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    super.dispose();
  }

  /// 是否应当显示恢复购买按钮（页面级能力：只要提供了 onRestore 即展示，与当前选中 SKU 无关）
  bool get shouldShowRestore => onRestore != null;

  /// 是否允许在关闭时触发挽留弹窗（每个生命周期最多 1 次，且必须存在可购买方案）
  bool get canTriggerRetention =>
      !_retentionShown &&
      retentionConfig != null &&
      !isBusy &&
      (retentionConfig!.offerPlan != null || _selectedPlan != null);

  /// 根据指定 [plan] 自动推导 CTA 按钮文案
  String ctaTextForPlan(PaywallPlan? plan) {
    if (plan == null) return strings.subscribeCtaPrefix;
    if (plan.ctaText != null && plan.ctaText!.isNotEmpty) {
      return plan.ctaText!;
    }
    switch (plan.billingType) {
      case PlanBillingType.autoRenewable:
        if (plan.hasTrial) {
          return strings.freeTrialCtaTemplate
              .replaceAll('{days}', '${plan.trialDays}');
        }
        return '${strings.subscribeCtaPrefix} · ${plan.localizedPrice}';
      case PlanBillingType.nonRenewing:
        return '${strings.nonRenewingCtaPrefix} · ${plan.localizedPrice}';
      case PlanBillingType.lifetime:
        return '${strings.lifetimeCtaPrefix} · ${plan.localizedPrice}';
      case PlanBillingType.consumable:
        return '${strings.consumableCtaPrefix} · ${plan.localizedPrice}';
    }
  }

  /// 根据当前选中 SKU 自动推导 CTA 按钮文案
  String get resolvedCtaText => ctaTextForPlan(_selectedPlan);

  /// 根据指定 [plan] 自动推导合规免责声明
  String disclaimerForPlan(PaywallPlan? plan) {
    if (plan == null) return strings.autoRenewDisclaimer;
    switch (plan.billingType) {
      case PlanBillingType.autoRenewable:
        if (plan.hasTrial) {
          return strings.trialDisclaimerTemplate
              .replaceAll('{days}', '${plan.trialDays}')
              .replaceAll('{price}', plan.localizedPrice);
        }
        if (plan.localizedPrice.isNotEmpty) {
          return strings.autoRenewPriceDisclaimerTemplate
              .replaceAll('{price}', plan.localizedPrice);
        }
        return strings.autoRenewDisclaimer;
      case PlanBillingType.nonRenewing:
        return strings.nonRenewingDisclaimer;
      case PlanBillingType.lifetime:
        return strings.lifetimeDisclaimer;
      case PlanBillingType.consumable:
        return strings.consumableDisclaimer;
    }
  }

  /// 根据当前选中 SKU 自动推导底部合规免责声明
  String get resolvedLegalDisclaimer => disclaimerForPlan(_selectedPlan);

  /// 极简 1 行计费披露文案（用于粘性底栏 CTA 上方，切换套餐高度零跳动）。
  String compactBillingNoteForPlan(PaywallPlan? plan) {
    if (plan == null) return '';
    switch (plan.billingType) {
      case PlanBillingType.autoRenewable:
        if (plan.hasTrial) {
          return '${plan.trialDays} days free, then ${plan.localizedPrice} · Cancel anytime';
        }
        return plan.localizedPrice.isNotEmpty
            ? 'Billed ${plan.localizedPrice} · Cancel anytime'
            : 'Auto-renews · Cancel anytime';
      case PlanBillingType.nonRenewing:
        return plan.localizedPrice.isNotEmpty
            ? 'One-time ${plan.localizedPrice} · Does not auto-renew'
            : 'One-time purchase · Does not auto-renew';
      case PlanBillingType.lifetime:
        return plan.localizedPrice.isNotEmpty
            ? 'One-time ${plan.localizedPrice} · Lifetime access'
            : 'One-time purchase · Lifetime access';
      case PlanBillingType.consumable:
        return plan.localizedPrice.isNotEmpty
            ? 'One-time ${plan.localizedPrice} · No recurring charge'
            : 'One-time purchase · No recurring charge';
    }
  }

  /// 当前选中 SKU 的极简 1 行计费披露文案
  String get resolvedCompactBillingNote =>
      compactBillingNoteForPlan(_selectedPlan);

  void notifyShown() {
    if (_disposed) return;
    _emit(PaywallEventType.paywallShown, planId: _selectedPlan?.id);
  }

  void selectPlan(PaywallPlan plan) {
    if (_disposed || isBusy || _selectedPlan?.id == plan.id) return;
    _selectedPlan = plan;
    _errorMessage = null;
    _isLoadError = false;
    notifyListeners();
    _emit(PaywallEventType.planSelected, planId: plan.id);
  }

  void clearError() {
    if (_disposed) return;
    if (_errorMessage == null && !_isRestoreError && !_isLoadError) return;
    _errorMessage = null;
    _isRestoreError = false;
    _isLoadError = false;
    notifyListeners();
  }

  /// 执行购买（支持指定替代方案，如挽留弹窗里的优惠 SKU）
  Future<PaywallResult?> purchase({PaywallPlan? overridePlan}) async {
    final plan = overridePlan ?? _selectedPlan;
    if (_disposed || plan == null || isBusy) return null;

    _errorMessage = null;
    _isRestoreError = false;
    _isLoadError = false;
    _isPurchasing = true;
    notifyListeners();

    try {
      _emit(PaywallEventType.purchaseClicked, planId: plan.id);

      if (onBeforePurchase != null) {
        final shouldContinue = await onBeforePurchase!(plan);
        if (_disposed || !shouldContinue) {
          return null;
        }
      }

      if (_disposed) return null;
      final res = await onPurchase(plan);
      if (_disposed) {
        return res.success
            ? PaywallResult(outcome: PaywallOutcome.purchased, plan: plan)
            : null;
      }

      if (res.success) {
        _emit(PaywallEventType.purchaseSucceeded, planId: plan.id);
        return PaywallResult(outcome: PaywallOutcome.purchased, plan: plan);
      }

      if (!res.cancelled) {
        _errorMessage = res.errorMessage ?? 'Purchase failed';
        _emit(
          PaywallEventType.purchaseFailed,
          planId: plan.id,
          errorMessage: _errorMessage,
        );
      }
      return null;
    } catch (e) {
      if (_disposed) return null;
      _errorMessage = e.toString();
      _emit(
        PaywallEventType.purchaseFailed,
        planId: plan.id,
        errorMessage: _errorMessage,
      );
      return null;
    } finally {
      _isPurchasing = false;
      notifyListeners();
    }
  }

  Future<PaywallResult?> restore() async {
    if (_disposed || onRestore == null || isBusy) return null;

    _errorMessage = null;
    _isRestoreError = true;
    _isLoadError = false;
    _isRestoring = true;
    notifyListeners();

    try {
      _emit(PaywallEventType.restoreClicked);

      final res = await onRestore!();
      if (_disposed) {
        return res.success
            ? const PaywallResult(outcome: PaywallOutcome.restored)
            : null;
      }

      if (res.success) {
        _emit(PaywallEventType.restoreSucceeded);
        return const PaywallResult(outcome: PaywallOutcome.restored);
      }
      if (!res.cancelled) {
        _errorMessage = res.errorMessage ?? 'Restore failed';
        _emit(
          PaywallEventType.restoreFailed,
          errorMessage: _errorMessage,
        );
      }
      return null;
    } catch (e) {
      if (_disposed) return null;
      _errorMessage = e.toString();
      _emit(
        PaywallEventType.restoreFailed,
        errorMessage: _errorMessage,
      );
      return null;
    } finally {
      _isRestoring = false;
      notifyListeners();
    }
  }

  void markRetentionShown() {
    if (_disposed) return;
    _retentionShown = true;
    _emit(PaywallEventType.retentionShown, planId: _selectedPlan?.id);
  }

  void notifyRetentionAccepted(PaywallPlan? offerPlan) {
    if (_disposed) return;
    _emit(PaywallEventType.retentionAccepted, planId: offerPlan?.id);
  }

  void notifyDismissed() {
    if (_disposed) return;
    _emit(PaywallEventType.paywallDismissed, planId: _selectedPlan?.id);
  }

  void _emit(
    PaywallEventType type, {
    String? planId,
    String? errorMessage,
  }) {
    if (_disposed || onEvent == null) return;
    try {
      onEvent!(
        PaywallEvent(
          type: type,
          placement: placement,
          template: template,
          planId: planId,
          errorMessage: errorMessage,
        ),
      );
    } catch (e) {
      debugPrint('PaywallController onEvent error (isolated): $e');
    }
  }
}
