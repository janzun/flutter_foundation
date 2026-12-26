# core_auth_base

通用跨平台用户认证与中台档案同步基础底座，基于 Supabase Auth 驱动，提供统一不可变用户档案模型 (`UserData`)、会员与积分资产解析 (`EntitlementInfo`)，以及响应式用户流 (`userDataStream`)。

## 🏷️ 最新版本 Tag 与支持平台

- **最新 Tag**：`auth_base@1.3.1`
- **支持平台**：`iOS / Android / macOS / Windows / Web`（纯 Dart + Supabase SDK，全平台可直接接入）

## 📦 接入方式 (Installation)

- **仅需匿名登录 / 邮箱 OTP 登录的业务 App**：可直接接入本包，无需引入原生 Apple / Google 依赖。
- **需要原生 Apple / Google 登录的宿主 App**：请接入对应渠道实现包 [`core_auth_apple`](../core_auth_apple)（iOS/macOS）或 [`core_auth_google`](../core_auth_google)（Android/iOS/Web），渠道包会自动依赖并全量透传本包的所有模型与门面。
- **扩展开发者**：需要扩展新渠道（如桌面端登录、微信/TikTok 登录、第三方 OAuth 适配器）时，引入本包并继承 `BaseAuthService`。

```yaml
dependencies:
  core_auth_base:
    git:
      url: git@github.com:janzun/flutter_foundation.git
      path: packages/core_auth_base
      ref: auth_base@1.3.1
```

## 🎯 能力边界说明 (Capabilities)

接入 `core_auth_base`（通过 `Auth.initialize(...)` 默认注入 `DefaultAuthService`）后，**具备与不具备的能力如下**：

- **✅ 具备的能力（开箱即用）**：
  - **匿名登录**：`Auth.signInAnonymously()` 及默认登录入口 `Auth.signIn()`（内部直接走匿名登录）。
  - **邮箱 OTP 验证码登录 / 免密注册**：`Auth.sendEmailOtp()` 发送 6 位验证码，`Auth.signInWithEmailOtp()` 完成校验与登录，并自动合并匿名期权益。
  - **会话与中台档案生命周期**：`Auth.restoreSession()` 冷启动静默恢复会话、`Auth.refreshProfile()` / `Auth.refreshProfileWithRetry()` 刷新档案与权益、`Auth.signOut()` 退出登录，以及 `Auth.currentUser` / `Auth.userDataStream` 状态订阅。
- **❌ 不具备的能力（安全降级，不会崩溃）**：
  - **不包含原生 Sign in with Apple 与 Google Sign-In 实现**：`Auth.signInWithApple()` 与 `Auth.signInWithGoogle()` 在本包中仅为待渠道包重写的虚方法。
  - **防崩溃兜底**：若在仅接入 `core_auth_base` 时调用 `Auth.signInWithApple()` 或 `Auth.signInWithGoogle()`，内部不会抛出异常或导致崩溃，而是安全返回 `AuthResult.failure(AuthErrorCode.oauthFailed, ...)`。如需这两项能力，请改接 `core_auth_apple` 或 `core_auth_google`。

## ⚙️ 必要配置 (Configuration)

纯 Dart + Supabase SDK，无需敏感原生权限。仅需在应用启动入口初始化 Supabase：
```dart
await Supabase.initialize(url: 'YOUR_SUPABASE_URL', anonKey: 'YOUR_ANON_KEY');
```

---

## 📚 完整 API 列表 (API Reference)

### 1. 全局统一认证门面 (`Auth`)

```dart
class Auth {
  /// 初始化全局认证单例 (默认自动注入 DefaultAuthService)
  ///
  /// [debug] 默认跟随 [kDebugMode]：`true` 时读写 common_test 测试架构，`false` 时读写 common 正式架构。
  static void initialize({
    required SupabaseClient client,
    required String appId,
    bool debug = kDebugMode,
  });

  /// 供渠道包注入自定义服务实现 (如 AppleAuthService / GoogleAuthService)
  static void registerService(BaseAuthService service);

  /// 释放全局认证实例与底层会话监听
  static void dispose();

  /// 是否已初始化
  static bool get isInitialized;

  /// 获取当前已登录用户的内存档案快照 (未登录为 null)
  static UserData? get currentUser;

  /// 用户业务档案响应式广播流 (登录/登出/刷新全自动推送)
  static Stream<UserData?> get userDataStream;

  /// 冷启动静默恢复已有会话 (若未登录直接返回 unauthorized，绝不隐式创建匿名账号)
  static Future<AuthResult<UserData>> restoreSession();

  /// 渠道默认一键登录 (基础包默认走匿名登录；渠道包对应 Apple/Google 原生登录)
  static Future<AuthResult<UserData>> signIn();

  /// 匿名登录 (延迟建档，仅在触发付费或云端能力时调用)
  static Future<AuthResult<UserData>> signInAnonymously();

  /// 发送邮箱 6 位 OTP 动态验证码
  static Future<AuthResult<void>> sendEmailOtp({required String email});

  /// 邮箱验证码登录 / 免密注册
  static Future<AuthResult<UserData>> signInWithEmailOtp({
    required String email,
    required String token,
  });

  /// 原生 Apple 登录 (由 core_auth_apple 实现)
  static Future<AuthResult<UserData>> signInWithApple();

  /// 原生 Google 登录 (由 core_auth_google 实现)
  static Future<AuthResult<UserData>> signInWithGoogle();

  /// 主动刷新当前用户业务档案与权益
  static Future<AuthResult<UserData>> refreshProfile();

  /// 带退避重试的档案刷新 (用于支付或恢复购买后等待 Webhook 异步落库，默认 1s -> 2s -> 4s -> 8s -> 15s 共 30s 窗口)
  static Future<AuthResult<UserData>> refreshProfileWithRetry({
    List<Duration>? delays,
  });

  /// 退出登录 (自动重置内部状态与广播)
  static Future<void> signOut();
}
```

### 2. 用户业务档案与权益模型 (`UserData` & `EntitlementInfo`)

```dart
class UserData {
  final String id;             // 用户在中台 common.users 的全局 UUID
  final bool isAnonymous;      // 是否为匿名访客
  final bool isNewUser;        // 本次是否为新注册用户
  final String? email;         // 绑定邮箱
  final String displayName;    // 展示昵称
  final String? avatarUrl;     // 头像 URL
  final List<EntitlementInfo> entitlements; // 用户当前拥有的有效权益资产列表 (默认无赠送，为空数组 [])

  // 便捷计算属性
  bool get isPro;              // 当前是否为有效 Pro 会员
  String? get proTier;         // 当前有效 Pro 等级 ('pro' / 'svip')
  DateTime? get proExpireAt;   // Pro 到期截止时间 (null 为永久)
  int get pointsBalance;       // 当前标准积分余额
  double getBalance(String code, {String type = 'quota'}); // 获取指定资产额度
}

class EntitlementInfo {
  final String type;           // 权益类别 ('membership' | 'points' | 'quota' | 自定义)
  final String code;           // 业务代码 ('vip' | 'standard_point' | 'ai_quota' | 自定义)
  final String status;         // 状态 ('active' | 'expired' | 'paused' | 'frozen')
  final String? tier;          // 会员等级 ('pro' | 'svip')
  final String? billingCycle;  // 计费周期 ('one_off' | 'monthly' | 'annual' | 'lifetime')
  final double balance;        // 余额数值 (积分或次数额度)
  final DateTime? expireAt;    // 到期时间 (null 为永久有效)
}
```

### 3. 操作结果与错误码 (`AuthResult` & `AuthErrorCode`)

```dart
class AuthResult<T> {
  final int code;
  final String message;
  final T? data;

  bool get isSuccess => code == AuthErrorCode.success;
  bool get isFailure => !isSuccess;
  factory AuthResult.success(T? data, {String message = 'ok'});
  factory AuthResult.failure(int code, String message);
}

class AuthErrorCode {
  static const int success = 0;            // 成功
  static const int unauthorized = 20001;   // 未登录 / 会话过期
  static const int userBlocked = 20002;    // 账号已被封禁或注销
  static const int appNotFound = 20003;    // 应用未注册或已停用
  static const int otpInvalid = 20004;     // 验证码错误或已过期
  static const int oauthFailed = 20005;    // 第三方账号授权或绑定失败
  static const int oauthPending = 20006;   // 第三方 OAuth 登录跳转中（Web 重定向）
  static const int oauthCanceled = 20007;  // 用户主动取消第三方授权登录
  static const int internalError = 10500;  // 服务端或系统内部异常
}
```

---

## 💡 核心设计范式：延迟匿名登录 (Just-in-Time Provisioning)

为了**避免产生海量无意义的“幽灵用户（Ghost Users）”**、节省 Supabase MAU 配额并保持中台转化率漏斗的纯净，本底座**严格推行“按需/延迟建档”原则**：

### 1. 触发时机对比

| 场景 | 推荐操作 | 严禁行为 |
| :--- | :--- | :--- |
| **App 冷启动** | 仅调用 `Auth.restoreSession()` 恢复已有会话 | ❌ **严禁**在无会话时自动无脑调用 `signInAnonymously()` |
| **首屏与纯本地功能** | 用户作为本地纯访客正常使用，`currentUser == null` | ❌ **严禁**为了获取所谓“唯一设备标识”而提前向云端建档 |
| **点击收银台付费** | **立即静默触发延迟建档**：若 `currentUser == null`，先执行 `await Auth.signInAnonymously()`，建档成功后再调起支付 | ❌ **严禁**在未向云端建档的情况下直接调用应用内支付 |
| **触发云端多端同步** | 当用户主动开启云端备份/跨端数据同步前夕按需建档 | - |

### 2. 为什么必须在“支付前夕”完成匿名建档？

1. **零成本过滤跳失访客**：下载 App 试用几秒钟即卸载的用户（通常占 80%~90%）完全停留在纯本地，不会在 `auth.users` 和 `common.users` 中留下脏数据垃圾。
2. **保障支付与权益落库的绝对确定性**：
   - 支付平台（如 RevenueCat）在发起购买与 Webhook 回调时，依赖确定性的 `appUserID`（即 Supabase 的 `supabase_uid`）。
   - 在支付动作前夕静默建档，使得发起支付、生成订单、Webhook 充值到 `common.user_entitlements` 整个链路拥有稳固的 UID 归属，杜绝“丢单”或“权益充到空白占位符”。
3. **支持后续无缝“身份转正”与全量资产自动合并**：
   - 用户在匿名状态下购买了会员、积分、次数或任意自定义权益后，在个人中心点击“Apple / Google / 邮箱 OTP 登录”时，SDK 会**自动捕获登录前的匿名 UID**；
   - 切换为正式账号后，底座自动调用服务端 `migrate_anonymous_entitlements` 函数（服务端严格校验源账号 `is_anonymous = true`），将匿名期持有的**全部有效权益（会员自动顺延、积分/次数自动累加）**无缝合并到正式账号下，并在 `entitlement_transactions` 写入双边审计流水，实现零丢失平滑转正。

### 3. 收银台标准接入代码范式

```dart
Future<void> onPayButtonClicked(BuildContext context, ProductInfo product) async {
  // 1. 延迟建档检查：若尚未登录，在支付前夕静默创建匿名账号
  if (Auth.currentUser == null) {
    final authRes = await Auth.signInAnonymously();
    if (authRes.isFailure) {
      // 匿名建档失败通常为离线断网，提示用户重试
      showErrorSnackBar('网络连接异常，请重试');
      return;
    }
  }

  // 2. 此时 Auth.currentUser 已具备确定的中台 UUID，安全调起支付
  final payResult = await Pay.purchase(product);
  
  if (payResult.isSuccess) {
    // 3. 购买成功，自动带退避重试拉取最新权益档案
    await Auth.refreshProfileWithRetry();
    showSuccessDialog('开通成功！');
  } else if (!payResult.isCancelled) {
    showErrorSnackBar(payResult.errorMessage ?? '支付失败');
  }
}
```
