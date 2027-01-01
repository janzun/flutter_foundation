# Flutter Foundation

现代化 Flutter 商业级独立多模块底座代码库（Monorepo），专注于高性能、极低耦合、0 敏感权限架构与多端抹平。

---

## 📦 模块矩阵 (Packages)

| Package (`pubspec` 依赖名) | 职责介绍 | 最新 Tag | 支持平台与特性 |
| :--- | :--- | :--- | :--- |
| **[`core_arch`](packages/core_arch)** | 架构基建：UDF MVVM、网络防御、0 权限沙盒 I/O、合规评分引导、客服邮件与浏览器 | `arch@1.5.3` | 全平台 *(注：`FileUtil`/`PathUtil` 仅 Native，Web 禁调)* |
| **[`core_backup`](packages/core_backup)** | 云端与本地备份：Isolate 流式 `.zip` + SHA-256、iCloud / Google Drive (`drive.appdata`) 双云同步、`isPro` 门禁、iOS 整机备份排除 | `backup@1.0.1` | iOS / Android / macOS *(不支持 Web)* |
| **[`core_database`](packages/core_database)** | 结构化存储：基于 `isar_community` 的 NoSQL、代码优先 (Code-First)、跨表原子事务、防毁库安全快照还原 | `database@2.0.1` | iOS / Android / macOS / Windows *(不支持 Web)* |
| **[`core_io`](packages/core_io)** | 跨端资产交互：原生相册选取/拍摄、文件另存为/下载、跨端流式 PickedFile | `io@1.0.2` | 全平台 (Mobile / Desktop / Web) |
| **[`core_auth_base`](packages/core_auth_base)** | 统一身份底座：内置匿名登录、邮箱 OTP 登录与中台档案同步，提供 `Auth` 门面与 `BaseAuthService` | `auth_base@1.3.1` | 全平台 *(不含 Apple/Google 原生登录)* |
| **[`core_auth_apple`](packages/core_auth_apple)** (`core_auth`) | Apple 渠道登录复用：iOS/macOS 原生 Apple 授权，全量透传 `core_auth_base` | `auth_apple@1.2.1` | iOS / macOS *(真实依赖名 `core_auth`)* |
| **[`core_auth_google`](packages/core_auth_google)** (`core_auth`) | Google 渠道登录复用：移动端原生 Google 授权 + Web 端 Supabase OAuth，全量透传 `core_auth_base` | `auth_google@1.3.1` | Android / iOS / Web *(真实依赖名 `core_auth`)* |
| **[`core_pay_base`](packages/core_pay_base)** | 统一支付基础抽象：`ProductInfo`、`Pay` 门面、`BasePayService` 与内置商品双层缓存/预加载（**禁 App 直连**） | `pay_base@1.5.0` | 全平台 *(纯抽象契约 / 禁直连)* |
| **[`core_pay_revenuecat`](packages/core_pay_revenuecat)** | 支付实现：RevenueCat Purchases SDK 适配器、并发 StoreProduct 本地化价格补齐与自动预加载 | `pay_revenuecat@1.5.0` | iOS / Android / macOS *(Web/Windows 待补充)* |
| **[`core_pay_web`](packages/core_pay_web)** | Web 支付实现：基于 `dart:js_interop` 同时支持 Creem & Paddle 顶层弹窗收银台与权益轮询 | `pay_web@1.0.1` | Web *(其他端可安全编译 stub 兜底)* |
| **[`core_paywall`](packages/core_paywall)** | 变现转化套件：6 套高转化模板 + `Paywall.custom` 积木原语 + `PaywallProductCache` 预加载缓存 | `paywall@1.5.1` | 全平台 *(零包间依赖 / 纯 UI 引擎)* |
| **[`core_analytics`](packages/core_analytics)** | 高性能埋点：统一网关协议 POST /v1/events、全自动路由停留统计、批量异步微任务队列 | `analytics@1.0.3` | 全平台 *(零第三方云 SDK 依赖)* |
| **[`core_camera`](packages/core_camera)** | 原生极速相机：ZSL 双轨抓拍、原生媒体/水印流水线、防变形预览、零拷贝人脸/条码分析 | `camera@2.1.3` | iOS / Android |
| **[`core_llm`](packages/core_llm)** | 统一大模型：Gemini 与 OpenAI Compatible 双适配器、真 SSE 流式输出、纪要提炼 SummaryHelper | `llm@1.0.1` | 全平台 |

---

## 🚀 外部工程接入规范 (Usage)

在具体业务 App 的 `pubspec.yaml` 中，通过 Git Path + Tag 锁定所需底座模块（注意 `core_auth_apple` / `core_auth_google` 的真实依赖名均为 `core_auth`）：

```yaml
dependencies:
  core_arch:
    git:
      url: git@github.com:janzun/flutter_foundation.git
      path: packages/core_arch
      ref: arch@1.5.3

  core_backup:
    git:
      url: git@github.com:janzun/flutter_foundation.git
      path: packages/core_backup
      ref: backup@1.0.1

  core_analytics:
    git:
      url: git@github.com:janzun/flutter_foundation.git
      path: packages/core_analytics
      ref: analytics@1.0.3

  core_paywall:
    git:
      url: git@github.com:janzun/flutter_foundation.git
      path: packages/core_paywall
      ref: paywall@1.5.1

  core_auth:
    git:
      url: git@github.com:janzun/flutter_foundation.git
      path: packages/core_auth_apple # 或 packages/core_auth_google
      ref: auth_apple@1.2.1        # 或 auth_google@1.3.1
```

---

## 🤖 AI Agent 发版与维护铁律

所有在此仓库进行代码迭代的 Agent 必须严格遵循 [`.agents/rules/package_release_rules.md`](.agents/rules/package_release_rules.md) 中定义的 SOP 规范：

1. **质量门禁**：发版前须在仓库根目录执行 `flutter pub get`（验证 Pub Workspace 下全量模块零 `dependency_overrides` 联合解析通过；若涉及 `core_auth_base` / `core_auth_google` 需额外在 `packages/core_auth_google` 单独验证），并执行 `flutter analyze` 保持 0 issues，相关单测 100% 通过。
2. **版本号递增**：改动受影响 package 的 `pubspec.yaml` 版本号（遵循 SemVer 规范）。
3. **双层 README 同步**：更新受影响 package `README.md`（严格遵循标准 **6 段式** 结构：介绍、最新 Tag 与支持平台、接入方式、必要配置、标准使用约束与极简接线范例、完整 API 列表），并同步更新本根 `README.md` 总表。
4. **Git 打标发布**：每次版本发布必须打上 `<short_name>@<version>` 格式的 Git Tag 并推送到远程。
5. **与 `app_dev_flow` 跨仓联动**：本仓库为 `app_dev_flow` 编码 Agent（`s_flutter` / `s_arch`）的唯一底座 API 事实来源；新增包或发新 Tag 后请同步更新 `app_dev_flow/.agents/rules/base_capabilities.md`。
