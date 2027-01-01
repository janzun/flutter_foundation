# core_paywall

## 1. 介绍
零外部包依赖、由 SKU 商业形态驱动的高转化海外付费墙与合规套件。支持 6 套内置模板 + `Paywall.custom(...)` 自由拼装外壳（`PaywallScaffold` + 极简粘性底栏 `PaywallStickyFooter` + 独立积木原语），并内置零依赖双层商品缓存器 `PaywallProductCache<T>`、Apple/Google 合规页脚、退出挽留拦截器与全链路漏斗事件回调。

## 2. 最新版本 Tag 与支持平台
- **最新 Tag**：`paywall@1.5.1`
- **支持平台**：`iOS / Android / macOS / Windows / Web`（全平台纯 Flutter UI 引擎）

## 3. 接入方式
在项目 `pubspec.yaml` 中通过 Git 形式引入：
```yaml
dependencies:
  core_paywall:
    git:
      url: git@github.com:janzun/flutter_foundation.git
      path: packages/core_paywall
      ref: paywall@1.5.1
```

## 4. 必要配置
纯 Flutter UI 与状态逻辑层，零原生权限、零第三方支付或埋点包强依赖。由宿主 App 通过回调衔接支付执行与埋点上报。

## 5. 标准使用约束与极简接线范例 (Usage Contract)
```dart
final result = await Paywall.start(
  context,
  placement: 'unlock_pro',
  template: PaywallTemplate.classic,
  plans: plans,
  links: PaywallLinks(
    privacyUrl: 'https://example.com/privacy',
    termsUrl: 'https://example.com/terms',
    onOpenUrl: (url) => BrowserUtil.open(url),
  ),
  onBeforePurchase: (plan) async =>
      Auth.currentUser != null ? true : (await Auth.signInAnonymously()).isSuccess,
  onPurchase: (plan) async {
    final res = await Pay.purchase(plan.extra!['product'] as ProductInfo);
    if (res.isSuccess) return const PaywallPurchaseResult.success();
    if (res.isCancelled) return const PaywallPurchaseResult.cancelled();
    return PaywallPurchaseResult.failed(res.errorMessage);
  },
  onRestore: () async {
    final res = await Pay.restorePurchases();
    return res.isSuccess
        ? const PaywallPurchaseResult.success()
        : PaywallPurchaseResult.failed(res.errorMessage);
  },
  onEvent: (e) => Analytics.trackAction(e.type.name, properties: {'placement': e.placement}),
);
```

---

## 6. 完整 API 列表

### 5.1 全局门面入口 `Paywall`
```dart
typedef PaywallCustomBodyBuilder = Widget Function(
  BuildContext context,
  PaywallController controller,
  VoidCallback onRestore,
);

class Paywall {
  /// 自定义布局入口：中间滚动体由 bodyBuilder 用积木原语自由拼装，底座统一托管关闭、恢复、极简粘性底栏与交易闭环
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
  });

  /// 全屏页面模式启动付费墙，返回关闭后的结果 (purchased / restored / dismissed)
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
    WidgetBuilder? heroBuilder,
    WidgetBuilder? contentBuilder,
  });

  /// 底部弹窗模式唤起付费墙（底部弹窗不触发 retentionConfig），返回关闭后的结果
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
  });

  /// 桌面/Web 居中圆角弹窗模式唤起付费墙（默认横向 3 列模板并支持挽留弹窗）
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
  });
}
```

### 5.2 逻辑与合规控制器 `PaywallController`
```dart
class PaywallController extends ChangeNotifier {
  PaywallController({
    required String placement,
    required PaywallTemplate template,
    required List<PaywallPlan> plans,
    required PaywallStrings strings,
    required PaywallPurchaseHandler onPurchase,
    PaywallRestoreHandler? onRestore,
    PaywallBeforePurchaseHook? onBeforePurchase,
    PaywallEventCallback? onEvent,
    RetentionConfig? retentionConfig,
    String? initialSelectedPlanId,
  });

  PaywallPlan? get selectedPlan;
  bool get isPurchasing;
  bool get isRestoring;
  bool get isBusy;
  String? get errorMessage;
  bool get hasRetentionShown;
  bool get shouldShowRestore;
  bool get canTriggerRetention;
  String get resolvedCtaText;
  String get resolvedLegalDisclaimer;
  String get resolvedCompactBillingNote;
  String compactBillingNoteForPlan(PaywallPlan? plan);

  void notifyShown();
  void selectPlan(PaywallPlan plan);
  void clearError();
  Future<PaywallResult?> purchase({PaywallPlan? overridePlan});
  Future<PaywallResult?> restore();
  void markRetentionShown();
  void notifyRetentionAccepted(PaywallPlan? offerPlan);
  void notifyDismissed();
}
```

### 5.3 核心枚举与数据模型
```dart
enum PlanBillingType { autoRenewable, nonRenewing, lifetime, consumable }

enum PaywallTemplate {
  classic, timeline, consumable, singlePurchase, comparison, horizontal;
  static PaywallTemplate fromString(String? value, {PaywallTemplate fallback = PaywallTemplate.classic});
}

enum PaywallPresentation { auto, fullScreen, bottomSheet, dialog }
enum PaywallChannel { overseas, domestic } // domestic 预留

class PaywallPlan {
  final String id;
  final PlanBillingType billingType;
  final String title;
  final String localizedPrice;
  final String? originalPrice;
  final String? badgeText;
  final String? pricePerUnitText;
  final int? trialDays;
  final String? ctaText;
  final String? description;
  final List<String>? specificPerks;
  final Map<String, dynamic>? extra;
  bool get hasTrial;
}

class PaywallFeature {
  final IconData? icon;
  final String text;
}

class PaywallLinks {
  final String? termsUrl;
  final String? privacyUrl;
  final VoidCallback? onOpenTerms;
  final VoidCallback? onOpenPrivacy;
  final void Function(String url)? onOpenUrl;
}

class RetentionConfig {
  final String title;
  final String subtitle;
  final PaywallPlan? offerPlan;
  final String? acceptButtonText;
  final String dismissButtonText;
}
```

### 5.4 结果、事件与主题文案模型
```dart
enum PaywallOutcome { purchased, restored, dismissed }

class PaywallResult {
  final PaywallOutcome outcome;
  final PaywallPlan? plan;
  bool get isPurchased;
  bool get isRestored;
  bool get isDismissed;
}

class PaywallPurchaseResult {
  final bool success;
  final bool cancelled;
  final String? errorMessage;
  const PaywallPurchaseResult.success();
  const PaywallPurchaseResult.cancelled();
  const PaywallPurchaseResult.failed([String? errorMessage]);
}

enum PaywallEventType {
  paywallShown, planSelected, purchaseClicked, purchaseSucceeded, purchaseFailed,
  restoreClicked, restoreSucceeded, restoreFailed,
  retentionShown, retentionAccepted, paywallDismissed,
}

class PaywallEvent {
  final PaywallEventType type;
  final String placement;
  final PaywallTemplate template;
  final String? planId;
  final String? errorMessage;
  final Map<String, dynamic>? extra;
}

class PaywallStrings {
  factory PaywallStrings.en({String title = 'Unlock Pro Access', String? subtitle});
  factory PaywallStrings.zh({String title = '解锁 Pro 全部高级权益', String? subtitle});
}

class PaywallTheme {
  const PaywallTheme({
    Color? primaryColor, Color? backgroundColor, Color? cardColor,
    Color? selectedCardColor, Color? textColor, Color? secondaryTextColor,
    Color? badgeColor, Color? badgeTextColor,
    double cardRadius = 16.0, double buttonRadius = 14.0,
    TextStyle? footerLinkStyle, TextStyle? disclaimerStyle,
  });
}
```

### 5.5 独立积木原语、外壳与通用缓存器
```dart
/// 通用付费墙外壳（悬浮关闭 + 可选右上恢复 + 居中滚动区 + 极简粘性底栏）
class PaywallScaffold extends StatelessWidget { ... }

/// 极简粘性底栏（错误横幅 + 1 行计费披露 + 主 CTA 按钮）
class PaywallStickyFooter extends StatelessWidget { ... }

/// 悬浮关闭按钮 / 悬浮恢复按钮 / 主 CTA 按钮 / 错误横幅 / 骨架占位
class PaywallFloatingCloseButton extends StatelessWidget { ... }
class PaywallFloatingRestoreButton extends StatelessWidget { ... }
class PaywallCtaButton extends StatelessWidget { ... }
class PaywallErrorBanner extends StatelessWidget { ... }
class PaywallPlansSkeleton extends StatelessWidget { ... }

/// 可拼装业务积木：宽幅 Hero、等高套餐卡、套餐列表、安心提示、精简卖点、Free vs. Pro 对比表
class PaywallHeroBanner extends StatelessWidget { ... }
class PaywallPackageCard extends StatelessWidget { ... }
class PaywallPlanList extends StatelessWidget { ... }
class PaywallTrustNote extends StatelessWidget { ... }
class PaywallFeatureList extends StatelessWidget { ... }
class PaywallComparisonTable extends StatelessWidget { ... }

/// 零外部依赖双层商品缓存器（内存 TTL + 可选本地持久化读写钩子 + 并发去重）
class PaywallProductCache<T> {
  PaywallProductCache({
    required Future<List<T>> Function() fetcher,
    Duration ttl = const Duration(minutes: 30),
    Map<String, dynamic> Function(T item)? toJson,
    T Function(Map<String, dynamic> json)? fromJson,
    String? Function()? readRaw,
    void Function(String raw)? writeRaw,
    int Function()? readUpdatedAtMs,
    void Function(int ms)? writeUpdatedAtMs,
  });
  bool get isFresh;
  List<T> getCachedSync();
  Future<List<T>> preload({bool force = false});
  void clearMemory();
}

/// 可单独嵌入自绘付费墙的合规页脚
class PaywallLegalFooter extends StatelessWidget { ... }

/// 退出挽留弹窗
class PaywallRetentionDialog extends StatelessWidget {
  static Future<bool> show(BuildContext context, {required RetentionConfig config, PaywallTheme theme});
}
```
