# core_arch

工业级 Flutter 基础架构核心底座，涵盖单向数据流 MVVM 架构、网络防御客户端、0 敏感权限安全沙盒文件管理、合规评分引导、响应式布局及通用扩展。（*云端与整包备份能力已独立沉淀至 [`core_backup`](../core_backup)*）

## 🏷️ 最新版本 Tag 与支持平台

- **最新 Tag**：`arch@1.6.0`
- **支持平台**：`iOS / Android / macOS / Windows / Web`
  - ⚠️ **局部平台限制**：`FileUtil`、`PathUtil`、`FileDownloader` 依赖 `dart:io`，**仅支持 Native 端，Web 端严禁调用**；`BaseViewModel`、`Result`、`DioClient`、`SpUtil`、`ToastUtil`、`AdaptiveScaffold` 等支持全平台。

## 📦 接入方式 (Installation)

```yaml
dependencies:
  core_arch:
    git:
      url: git@github.com:janzun/flutter_foundation.git
      path: packages/core_arch
      ref: arch@1.6.0
```

## ⚙️ 必要配置 (Configuration)

纯 Dart 与应用沙盒内部读写，**零敏感系统权限**。

---

## 🧩 标准使用约束与极简接线范例 (Usage Contract)

### 1. Screen 路由自注册与 `start()` 唯一入口 + `ViewModel` 生命周期接线
```dart
class ExampleScreen extends StatefulWidget {
  const ExampleScreen({super.key, required this.id});
  final String id;

  static const String routePath = '/example';
  static Future<T?> start<T>(BuildContext context, {required String id, bool replace = false}) =>
      replace ? (context.go('$routePath?id=$id'), Future.value(null)).$2 : context.push<T>('$routePath?id=$id');

  static GoRoute route() => GoRoute(
    path: routePath,
    builder: (_, state) => ChangeNotifierProvider(
      create: (_) => ExampleViewModel(),
      child: ExampleScreen(id: state.uri.queryParameters['id'] ?? ''),
    ),
  );
  // initState 中绑定: vm.listenEvent(_onEvent);
  // WidgetsBinding.instance.addPostFrameCallback((_) => vm.load(widget.id));
  @override State<ExampleScreen> createState() => _ExampleScreenState();
}
```

### 2. 自定义 Dialog 静态 `show()` 入口
```dart
class ConfirmSheetDialog extends StatelessWidget {
  const ConfirmSheetDialog({super.key});
  static Future<bool?> show(BuildContext context) =>
      showModalBottomSheet<bool>(context: context, isScrollControlled: true, builder: (_) => const ConfirmSheetDialog());
  @override Widget build(BuildContext context) => const SizedBox.shrink();
}
```

### 3. `BaseViewModel<S, E>`、`@freezed` `BaseUiState` 与 `Result<T>.fold`
```dart
@freezed
class ExampleUiState extends BaseUiState with _$ExampleUiState {
  const ExampleUiState._();
  const factory ExampleUiState({@Default(ViewState.idle) ViewState viewState, Data? data}) = _ExampleUiState;
}

final res = await _repo.fetchData();
res.fold(
  (data) => updateUiState((s) => s.copyWith(viewState: ViewState.success, data: data)),
  (err) => sendUiEvent(ShowToastEvent(err.message)),
);
```

---

## 📚 完整 API 列表 (API Reference)

### 1. MVVM 与架构核心

```dart
/// 单向数据流 (UDF) 状态基类与瞬时事件基类（BaseUiState 强制子类使用 @freezed 生成 == / hashCode / toString，严禁手写）
@immutable
abstract class BaseUiState { const BaseUiState(); }
abstract class BaseUiEvent { const BaseUiEvent(); }

/// 视图模型基类 (内部自动托管事件订阅生命周期，防内存泄漏)
abstract class BaseViewModel<S extends BaseUiState, E extends BaseUiEvent> extends ChangeNotifier {
  BaseViewModel(S initialState);
  S get uiState;
  bool get isDisposed;
  void listenEvent(void Function(E event) onEvent);
  void updateUiState(S Function(S state) transform); // 原子函数式更新并通知 UI
  void sendUiEvent(E event);                         // 下发单次副作用事件 (Toast/跳转)
}

/// 工业级无异常逃逸结果对象
class Result<T> {
  const Result.ok(T value);
  const Result.err(AppException error);
  bool get isOk;
  bool get isErr;
  T? get valueOrNull;
  AppException? get errorOrNull;
  R fold<R>(R Function(T value) onOk, R Function(AppException error) onErr);
  R when<R>({required R Function(T value) ok, required R Function(AppException error) err});
  Result<R> map<R>(R Function(T value) transform);
}

/// 统一业务与网络异常包装
class AppException implements Exception {
  final String code;
  final String message;
  final int? statusCode;
  final Object? originalError;
}

/// 标准视图状态枚举
enum ViewState { idle, loading, empty, error, success }
```

### 2. 存储与沙盒文件工具

```dart
/// 安全沙盒文件管理 (全量支持流式 Zip，防 OOM 峰值)
class FileUtil {
  static Future<Directory> createDirIfNotExists(String dirPath);
  static Future<Directory> getDocSubDir(String subDirName);
  static Future<Directory> getCacheSubDir(String subDirName);
  static Future<File> writeBytes(String filePath, Uint8List bytes, {bool atomic = true});
  static Future<File> writeString(String filePath, String content, {bool atomic = true});
  static Future<File> copyFile(String sourcePath, String targetPath);
  static Future<String?> readString(String filePath);
  static Future<Uint8List?> readBytes(String filePath);
  static bool exists(String path);
  static Future<bool> deleteFile(String filePath);
  static Future<bool> deleteDir(String dirPath, {bool recursive = true});
  static int getFileSize(String filePath);
  static Future<int> getDirSizeBytes(Directory dir);
  static Future<String> getAppCacheSizeString();
  static Future<bool> clearAppCache();

  /// 磁盘流式打 Zip 包 (支持多目录与相对路径映射)
  static Future<File> zipFiles({required List<File> files, required String targetZipPath, Map<String, String>? pathInZipMap});
  static Future<File> zipDirectory({required Directory sourceDir, required String targetZipPath});
  static Future<Directory> unzipFile({required File zipFile, required String targetDirPath, int maxTotalBytes = 512 * 1024 * 1024, int maxFileCount = 10000});
}

/// 轻量级键值存储工具 (支持全量导出/导入闭环)
class SpUtil {
  static Future<void> init();
  static String getString(String key, {String defaultValue = ''});
  static bool getBool(String key, {bool defaultValue = false});
  static int getInt(String key, {int defaultValue = 0});
  static double getDouble(String key, {double defaultValue = 0.0});
  static List<String> getStringList(String key, {List<String> defaultValue = const []});
  static bool containsKey(String key);
  static Future<bool> setString(String key, String value);
  static Future<bool> setBool(String key, bool value);
  static Future<bool> setInt(String key, int value);
  static Future<bool> setDouble(String key, double value);
  static Future<bool> setStringList(String key, List<String> value);
  static Future<bool> remove(String key);
  static Future<bool> clear();

  /// 导出全部配置
  static Map<String, dynamic> exportAll({Set<String>? excludeKeys});

  /// 从字典一键导入恢复配置 (自动处理 JSON List<dynamic> 类型擦除)
  static Future<bool> importAll(Map<String, dynamic> data, {bool clearBefore = false});
}

/// 沙盒目录定位工具
class PathUtil {
  static Future<Directory> get appDocumentsDirectory;
  static Future<Directory> get appCacheDirectory;
  static Future<Directory> get temporaryDirectory;
  static Future<Directory> get appSupportDirectory;
}
```

### 3. 网络与传输

```dart
/// 工业级 Dio 客户端 (内置 401 节流防重入锁与标准异常转换)
class DioClient {
  factory DioClient({
    required String baseUrl,
    Duration connectTimeout,
    Duration receiveTimeout,
    Duration sendTimeout,
    FutureOr<String?> Function()? tokenProvider,
    Map<String, dynamic> Function()? headerProvider,
    void Function()? onUnauthorized,
    List<Interceptor>? interceptors,
  });

  /// 异步请求卫士 (自动捕获 Dio/业务异常并转换为 Result<T>)
  static Future<Result<T>> guard<T>(Future<T> Function() request);

  Future<Response<T>> get<T>(String path, {Map<String, dynamic>? queryParameters, Options? options, CancelToken? cancelToken});
  Future<Response<T>> post<T>(String path, {dynamic data, Map<String, dynamic>? queryParameters, Options? options, CancelToken? cancelToken});
  Future<Response<T>> put<T>(String path, {dynamic data, Map<String, dynamic>? queryParameters, Options? options, CancelToken? cancelToken});
  Future<Response<T>> delete<T>(String path, {dynamic data, Map<String, dynamic>? queryParameters, Options? options, CancelToken? cancelToken});
}

/// 大文件分块下载工具
class FileDownloader {
  static Future<Result<File>> downloadFile({
    required String urlPath,
    required String savePath,
    void Function(int received, int total)? onReceiveProgress,
    CancelToken? cancelToken,
    bool deleteOnError = true,
    Duration timeout,
  });
}

/// S3 / Cloudflare R2 预签名直传工具
class R2Uploader {
  static Future<Result<void>> uploadBytes({
    required String presignedPutUrl,
    required Uint8List bytes,
    required String contentType,
    void Function(int sent, int total)? onSendProgress,
    Duration timeout,
  });
}

/// 网络连通状态感知工具（支持全局同步读与 ValueListenable 订阅）
class NetworkConnectivity {
  static bool get isOnline;
  static ValueListenable<bool> get isOnlineNotifier;
  static Future<void> initialize();
  static Future<bool> get isConnected;
  static Future<List<ConnectivityResult>> get currentStatus;
  static Stream<bool> get onConnectivityChanged;
  static Future<void> dispose();
}
```

### 4. UI 辅助与事件驱动

```dart
/// 全局顶层 Overlay Toast（支持 App 级自定义配置）与精准 Loading
class ToastUtil {
  static final GlobalKey<ScaffoldMessengerState> messengerKey;
  static final GlobalKey<NavigatorState> navigatorKey;
  static void configure(ToastConfig config);
  static void show(String message, {ToastType? type, bool isError = false, Duration? duration, ToastPosition? position, IconData? icon, String? actionLabel, VoidCallback? onAction});
  static void info(String message);
  static void success(String message);
  static void warning(String message);
  static void error(String message);
  static void dismiss();
  static void showLoading({String message = '加载中...'});
  static void hideLoading();
}

/// 类型安全全局事件总线 (支持销毁后自动重建)
class EventBus {
  static void emit<T>(T event);
  static Stream<T> on<T>();
  static Future<void> destroy();
}
```

### 5. 应用评分引导 (`RateAppUtil`)

合规设计：无情绪分流（Google Play / Apple 禁止按态度筛选评分），门槛达标后直接唤起系统原生评分。依赖 `SpUtil.init()`。

```dart
class RateAppUtil {
  /// 业务高光点调用：计数 +1，满足 [事件次数/首次记录天数/冷却期/当前版本未唤起] 后唤起系统评分；返回是否发起请求
  static Future<bool> trigger({required String eventKey, int minEvents = 3, int minDays = 2, int coolDownDays = 60});

  /// 设置页主动评分：直接跳转商店详情评价页（不受系统配额限制，iOS 需 appStoreId）
  static Future<void> openStoreListing({String? appStoreId});
}
```


### 6. 客服邮件与网页浏览 (`SupportEmailUtil` / `BrowserUtil`)

```dart
/// 跨 App 复用的客服邮件唤起与诊断信息预填工具（自动采集版本/设备/系统信息，无邮件客户端时弹窗复制兜底）
class SupportEmailUtil {
  static const String defaultSupportEmail = 'support@janzun.com';

  static Future<void> send({
    required BuildContext context,
    required String appName,
    String supportEmail = defaultSupportEmail,
    String category = 'Support',
    String? planStatus,
    String? userId,
    Map<String, String>? extraDiagnostics,
    String fallbackDialogTitle = 'Contact Support',
  });
}

/// 跨平台网页链接打开工具（移动端默认应用内浏览器 SFSafariViewController / Chrome Custom Tabs，Web/桌面端外部打开）
class BrowserUtil {
  static Future<bool> open(String url, {bool inApp = true});
}
```

### 7. 响应式布局、多方位弹窗、四态与流畅微动效组件 (全平台可用)

```dart
/// 语义化 80/15/5 色彩 Token 扩展基类 (零默认审美绑定，与 02_APP_DESIGN.md 1:1 对齐)
class AppColorTokens extends ThemeExtension<AppColorTokens> {
  const AppColorTokens({
    required Color canvas, required Color surface, required Color surfaceElevated,
    required Color borderSubtle, required Color accent, required Color textPrimary,
    required Color textMuted, required Color success, required Color warning, required Color error,
  });
}
extension AppColorTokensContext on BuildContext { AppColorTokens get tokens; }

/// 标准 3 档断点 (Material 3: compact < 600, medium 600~839 折叠屏展开/平板, expanded >= 840)
enum ScreenType { compact, medium, expanded; bool get isMobile; bool get isTablet; bool get isDesktop; }

/// BuildContext 响应式扩展
extension ResponsiveContext on BuildContext {
  double get screenWidth;
  ScreenType get screenType;
  T responsiveValue<T>({required T compact, T? medium, T? expanded});
}

/// 跨端三态响应式布局构建器
class ResponsiveLayout extends StatelessWidget {
  const ResponsiveLayout({super.key, required WidgetBuilder compact, WidgetBuilder? medium, WidgetBuilder? expanded});
}

/// 自适应导航脚手架 (Compact 底部导航 / Medium 导航轨 / Expanded 展开侧栏，支持桌面/Web 头尾插槽)
class AdaptiveDestination { const AdaptiveDestination({required IconData icon, IconData? selectedIcon, required String label}); }
class AdaptiveScaffold extends StatelessWidget {
  const AdaptiveScaffold({
    super.key, required int selectedIndex, required ValueChanged<int> onDestinationSelected,
    required List<AdaptiveDestination> destinations, required Widget body,
    PreferredSizeWidget? appBar, Widget? floatingActionButton, Widget? drawer,
    Widget? railLeading, Widget? railTrailing, Color? railBackgroundColor, bool showRailDivider = true,
  });
}

/// 宽屏居中限宽容器 (防折叠屏/桌面端过度拉伸)
class ContentMaxWidth extends StatelessWidget { const ContentMaxWidth({super.key, required Widget child, double maxWidth = 1200}); }

/// 5 方位物理弹性弹窗工具 (支持免 Context 唤起)
enum DialogPosition { center, bottom, top, right, left }
class DialogUtil {
  static Future<T?> show<T>({BuildContext? context, required WidgetBuilder builder, DialogPosition position = DialogPosition.center, bool barrierDismissible = true, Color barrierColor, Duration duration});
  static Future<bool> confirm({BuildContext? context, required String title, required String content, String confirmText, String cancelText, bool isDestructive = false});
}

/// 无头四态结构分发容器 (UI 应由宿主 App 通过 loadingBuilder/emptyBuilder/errorBuilder 注入)
class StateLoadWidget extends StatelessWidget {
  const StateLoadWidget({
    super.key, required ViewState viewState, required WidgetBuilder contentBuilder,
    WidgetBuilder? loadingBuilder, WidgetBuilder? emptyBuilder, WidgetBuilder? errorBuilder,
    Widget? loadingWidget, Widget? emptyWidget, Widget? errorWidget,
    String? emptyText, String? errorText, VoidCallback? onRetry,
  });
}

/// 路由转场与高频交互微动效组件
class AppTransitions {
  static CustomTransitionPage<T> slideHorizontal<T>({required Widget child, ...});
  static CustomTransitionPage<T> slideUp<T>({required Widget child, ...});
  static CustomTransitionPage<T> fade<T>({required Widget child, ...});
  static CustomTransitionPage<T> adaptive<T>({required BuildContext context, required Widget child, ...});
}
class BouncingTap extends StatefulWidget { const BouncingTap({super.key, required Widget child, required VoidCallback? onTap, double scaleLowerLimit = 0.96, Duration duration = const Duration(milliseconds: 100), bool enableFeedback = true}); }
class DebounceTap extends StatefulWidget { const DebounceTap({super.key, required Widget child, required VoidCallback? onTap, Duration duration = const Duration(milliseconds: 500)}); }
class DebounceButton extends StatefulWidget { const DebounceButton({super.key, required Widget child, required VoidCallback? onPressed, Duration debounceDuration = const Duration(milliseconds: 500), ButtonStyle? style, bool enableFeedback = true}); }
class HideKeyboardTap extends StatelessWidget { const HideKeyboardTap({super.key, required Widget child}); }
class AppScrollBehavior extends MaterialScrollBehavior { const AppScrollBehavior(); }
```
