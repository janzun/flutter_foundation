# 基础底座库开发、发版与文档维护铁律 (Agent Rules)

本规则是所有在此仓库进行代码开发、重构、发版与文档编写的 AI Agent 必须无条件严格遵循的最高指令。

---

## 一、代码修改与发版规范 (Versioning & Release SOP)

任何 Agent 在完成功能新增或缺陷修复后，提交代码前必须严格执行以下四步闭环：

1. **质量门禁与跨端安全核查 (Quality Gate)**:
   - **Pub Workspace 全仓联合解析门禁**：本仓库已启用 Dart Pub Workspace（`packages/core_auth_google` 因同名 `core_auth` 互斥独立维护）。发版前必须在仓库根目录执行 `flutter pub get`，确保所有 12 个工作区包在**零 `dependency_overrides`** 下联合解析通过；若改动涉及 `core_auth_base` 或 `core_auth_google`，还必须单独执行 `cd packages/core_auth_google && flutter pub get && flutter analyze`。
   - **库作者依赖约束原则**：底座属于基础库而非终端 App，针对高频公共插件（如 `package_info_plus`、`device_info_plus`、`connectivity_plus`、`go_router`、`freezed_annotation`、`intl` 等），在 API 兼容的前提下应优先声明**跨主版本兼容区间**或全仓对齐到同一主版本，严禁单包锁死旧主版本，亦严禁使用 `dependency_overrides` 掩盖主版本冲突。
   - 必须运行 `flutter analyze`，确保 0 errors、0 warnings。
   - 涉及核心逻辑改动的，必须执行对应包的 `flutter test`，确保测试 100% 通过。
   - **Web/WASM 安全铁律**：凡声明支持 Web 的 package，**严禁在顶层 `export` 链中无条件引入 `dart:io`**（必须使用 `if (dart.library.js_interop)` 条件导出/导入隔离，或使用 `kIsWeb` / `defaultTargetPlatform`）。
   - **导出与 README 100% 对齐自检**：发版前必须核对 `lib/<pkg>.dart` 导出的所有公开类/组件均已在 README 第 6 段列出，严禁漏写。
2. **版本号递增 (SemVer Bump)**:
   - 检查本次修改涉及的 package：`packages/<pkg_name>`。
   - 必须将其 `packages/<pkg_name>/pubspec.yaml` 中的 `version` 递增：
     - Bug 修复：递增 Patch 版本（如 `1.0.0` -> `1.0.1`）。
     - 新特性增加：递增 Minor 版本（如 `1.0.0` -> `1.1.0`）。
     - 破坏性改动：递增 Major 版本（如 `1.0.0` -> `2.0.0`）。
   - 未发生代码改动的 package，严禁随意变动其版本号。
3. **双层 README 与跨仓索引同步更新**:
   - 同步更新 `packages/<pkg_name>/README.md` 中的【最新版本 Tag】与平台兼容性/接线范例（Tag 格式统一为 `<short_name>@<new_version>`，去掉 `core_` 前缀，如 `arch@1.1.0`、`paywall@1.2.0`）；
   - **同步更新仓库根目录 `README.md` 模块矩阵表**中的最新 Tag 与支持平台，杜绝总表滞后；
   - **跨仓同步提醒**：若与 `app_dev_flow` 协同维护，发新 Tag 或新增 package 后同步更新 `app_dev_flow/.agents/rules/base_capabilities.md`。
4. **Git 提交与打 Tag (Commit & Tag)**:
   - Git Commit 描述必须遵循 Conventional Commits 规范，如 `fix(core_io): ...` 或 `feat(core_database): ...`。
   - 每次版本发布必须打上对应的 Git Tag，命名规则为 `<short_name>@<version>`：
     ```bash
     git tag <short_name>@<new_version>
     git push origin main --tags
     ```

---

## 二、README 文档编写标准结构 (6 段式 Documentation Rules)

为了确保既便于人类开发者快速检索，又能以最低的 Token 消耗被业务编码 Agent（`s_flutter` / `s_arch`）零幻觉消费，**所有现有及未来新增 package 的 `README.md` 必须严格遵循以下 6 大段落顺序编写**：

1. **介绍 (Overview)**:
   - 1~2 句话点明模块定位、核心职责与设计原则，语言极度凝练。
2. **最新版本 Tag 与支持平台 (Latest Tag & Platforms)**:
   - 显式声明最新稳定 Tag，统一格式 `<short_name>@<version>`（如 `arch@1.1.0`）；
   - **强制 1 行标注支持平台**（`iOS / Android / macOS / Windows / Web`），若包内存在**局部平台限制**（如某工具类依赖 `dart:io` 导致 Web 禁调），必须显式注明。
3. **接入方式 (Installation)**:
   - 给出标准的 Git Path 依赖声明代码块，锁定最新 Tag `ref`；若真实 `pubspec` 依赖名与目录名不同（如 `core_auth` 对应 `packages/core_auth_apple`），必须加注警示。
4. **必要配置 (Configuration)**:
   - 列出 iOS `Info.plist` / Android `AndroidManifest.xml` / Web / 环境变量的必要配置；若为零配置，写明“纯 Dart / 无需原生配置”。
5. **标准使用约束与极简接线范例 (Usage Contract)**:
   - 用 **≤ 20 行**的精简代码骨架锁死本模块的标准工程接线姿势（如 `core_arch` 锁死 `Screen.start()/route()`、`Dialog.show()`、`BaseViewModel<S,E>` 与 `Result.fold`；其他包锁死全局门面初始化与核心调用）；
   - **严禁粘贴大段冗余 UI 布局或业务演示代码**。
6. **完整 API 列表 (API Reference)**:
   - **100% 全量列出所有公开类与方法的完整签名**（含入参、默认值、返回类型）与一行功能注释，使编码 Agent 点读 README 即可掌握全部可用能力。
