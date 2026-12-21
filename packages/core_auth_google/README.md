# core_auth_google

Google 渠道专用认证实现包（混合方案），全自动与 `core_auth_base` 桥接：
- **移动端（Android / iOS）**：原生 Google Sign-In 一键授权并使用 `idToken` 交换 Supabase 会话；
- **Web 端**：通过 Supabase `signInWithOAuth(OAuthProvider.google)` 重定向授权，回调后由 `BaseAuthService` 自动同步档案并合并匿名期权益。

## 🏷️ 最新版本 Tag 与支持平台

- **最新 Tag**：`auth_google@1.3.0`
- **支持平台**：`Android / iOS / Web`（真实 `pubspec` 依赖名：`core_auth`）

## 📦 接入方式 (Installation)

在 Android / Google Play、iOS 或 Web 发行包中直接接入本包（自动依赖并全量透传 `core_auth_base` 的所有模型与全局 `Auth` 门面）：

```yaml
dependencies:
  core_auth:
    git:
      url: git@github.com:janzun/flutter_foundation.git
      path: packages/core_auth_google
      ref: auth_google@1.3.0
```

## ⚙️ 必要配置 (Configuration)

### 1. Google Cloud Console 与 Supabase 配置
- **移动端（Android / iOS）**：
  - 在 Google Cloud Console 配置 Android SHA-1 指纹与包名（及 iOS URL Scheme / Client ID）；
  - 获取用于换取 `idToken` 的 **Web Client ID**（传入 `serverClientId` 或 `--dart-define=GOOGLE_SERVER_CLIENT_ID=xxx`）。
- **Web 端（Supabase OAuth）**：
  - 在 Supabase Dashboard（或自托管 GoTrue 环境变量）中启用 Google Provider 并填入 Web Client ID 与 Client Secret；
  - 在 Google Cloud Console 的「已获授权的重定向 URI」中添加 `https://<你的 Supabase 域名>/auth/v1/callback`；
  - 在 Supabase 的 `Redirect URLs` 白名单中放行你的 Web 回调地址。

### 2. 初始化
直接使用全局统一门面初始化：
```dart
import 'package:flutter/foundation.dart';
import 'package:core_auth/auth.dart';

Auth.initialize(
  client: Supabase.instance.client,
  appId: 'YOUR_APP_UUID',
  debug: kDebugMode, // 默认 kDebugMode：true 使用 common_test，false 使用 common
  serverClientId: 'YOUR_WEB_CLIENT_ID', // 移动端可选，也可通过 --dart-define=GOOGLE_SERVER_CLIENT_ID 传入
  redirectTo: 'https://your-app.example.com/', // Web 端可选，留空使用 Supabase 默认 Site URL
);
```

---

## 📚 完整 API 列表 (API Reference)

本包全量透传 `core_auth_base` 的全部 API，并提供以下专有实现：

```dart
class GoogleAuthService extends BaseAuthService {
  final String? serverClientId;
  final String? redirectTo;

  GoogleAuthService({
    required super.client,
    required super.appId,
    this.serverClientId,
    this.redirectTo,
    super.debug = kDebugMode,
  });

  /// 渠道默认登录方式 (直接触发 Google 登录)
  @override
  Future<AuthResult<UserData>> signIn();

  /// Google 登录 (移动端走原生 Google Sign-In 获取 idToken；Web 端走 Supabase OAuth 重定向)
  @override
  Future<AuthResult<UserData>> signInWithGoogle();
}
```

### 全局一键调用示例
```dart
// 1. 冷启动静默恢复已有会话 (未登录返回 unauthorized，绝不隐式新建匿名账号)
final sessionRes = await Auth.restoreSession();
if (sessionRes.isSuccess) {
  print('恢复已登录会话: ${sessionRes.data!.displayName}');
}

// 2. 触发 Google 授权登录 (直接调用渠道默认登录，或显式调用 Google 登录)
final res = await Auth.signIn(); // 或 Auth.signInWithGoogle();

if (res.isSuccess) {
  final UserData user = res.data!;
  print('登录成功: ${user.displayName}, Pro: ${user.isPro}');
} else if (res.code == AuthErrorCode.oauthPending) {
  // Web 端已发起页面重定向，等待授权回调后由 Auth.userDataStream 推送登录态
}
```
