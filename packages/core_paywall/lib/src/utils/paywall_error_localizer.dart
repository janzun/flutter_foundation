import 'package:flutter/widgets.dart';

/// 付费墙错误文案本地化工具（内置中文与英文，英文为缺省兜底语言）。
class PaywallErrorLocalizer {
  PaywallErrorLocalizer._();

  static final RegExp _cjkPattern = RegExp(r'[\u4e00-\u9fff]');

  /// 将 RevenueCat / 商店原始错误信息映射为用户可读的本地化短句。
  static String localize(
    String rawMessage, {
    Locale? locale,
    bool isRestore = false,
    bool isLoadError = false,
  }) {
    final trimmed = rawMessage.trim();
    if (trimmed.isEmpty) {
      return _fallback(
        isZh: _isZh(locale),
        isRestore: isRestore,
        isLoadError: isLoadError,
      );
    }

    final isZh = _isZh(locale);
    final lower = trimmed.toLowerCase();

    // 1. 无可恢复订单
    if (lower.contains('no active purchase') ||
        lower.contains('no active entitlement') ||
        lower.contains('nothing to restore')) {
      return isZh
          ? '未找到可恢复的有效购买记录'
          : 'No active purchases found.';
    }

    // 2. 网络 / 超时
    if (lower.contains('network') ||
        lower.contains('offline') ||
        lower.contains('socketexception') ||
        lower.contains('connection') ||
        lower.contains('timed out') ||
        lower.contains('timeout')) {
      return isZh
          ? '网络异常，请检查连接后重试'
          : 'Network error. Please check your connection and try again.';
    }

    // 3. 商店不可用 / 商品不可购
    if (lower.contains('storeproblem') ||
        lower.contains('store problem') ||
        lower.contains('store_problem') ||
        lower.contains('storekit') ||
        lower.contains('billing unavailable') ||
        lower.contains('service unavailable') ||
        lower.contains('not available in store') ||
        lower.contains('productnotavailable')) {
      return isZh
          ? '商店服务暂时不可用，请稍后重试'
          : 'Store service unavailable. Please try again later.';
    }

    // 4. 支付挂起 / 处理中
    if (lower.contains('paymentpending') ||
        lower.contains('payment pending') ||
        lower.contains('payment_pending') ||
        lower.contains('deferred')) {
      return isZh
          ? '付款处理中，完成后将自动生效'
          : 'Payment pending. Access will activate once confirmed.';
    }

    // 5. 重复购买
    if (lower.contains('already purchased') ||
        lower.contains('already_purchased') ||
        lower.contains('alreadyowned') ||
        lower.contains('already owned') ||
        lower.contains('product_already_purchased')) {
      return isZh
          ? '您已拥有该权益，请点击「恢复购买」'
          : 'Already purchased. Tap "Restore Purchases".';
    }

    // 6. 凭证 / 账户校验异常
    if (lower.contains('receipt') ||
        lower.contains('invalidcredentials') ||
        lower.contains('invalid credentials')) {
      return isZh
          ? '凭证校验失败，请稍后重试'
          : 'Receipt validation failed. Please try again later.';
    }

    // 7. 设备或账户限制内购
    if (lower.contains('not allowed') ||
        lower.contains('notallowed') ||
        lower.contains('purchase_not_allowed') ||
        lower.contains('restricted')) {
      return isZh
          ? '当前设备或账户暂不支持内购'
          : 'In-app purchases are not allowed on this device.';
    }

    // 8. 如果调用方已传入不含技术堆栈的中文提示，保留原文
    if (isZh &&
        _cjkPattern.hasMatch(trimmed) &&
        !lower.contains('exception') &&
        !lower.contains('errorcode')) {
      return trimmed;
    }

    // 9. 默认兜底（过滤冗长英文/技术异常栈）
    return _fallback(isZh: isZh, isRestore: isRestore, isLoadError: isLoadError);
  }

  static bool _isZh(Locale? locale) =>
      locale?.languageCode.toLowerCase().startsWith('zh') ?? false;

  static String _fallback({
    required bool isZh,
    required bool isRestore,
    required bool isLoadError,
  }) {
    if (isLoadError) {
      return isZh
          ? '加载商品方案失败，请稍后重试'
          : 'Failed to load plans. Please try again.';
    }
    if (isRestore) {
      return isZh ? '恢复购买失败，请稍后重试' : 'Restore failed. Please try again.';
    }
    return isZh
        ? '支付未完成，请稍后重试'
        : 'Purchase not completed. Please try again.';
  }
}
