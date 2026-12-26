# core_backup

本地优先与用户私有云端备份底座：内置后台 Isolate 流式 `.zip` 打包/解压、SHA-256 完整性校验、前后台防抖调度、`isPro` 商业门禁、iOS 系统整机备份排除原生通道，以及 iCloud / Google Drive (`drive.appdata`) 双云存储适配器。

## 🏷️ 最新版本 Tag 与支持平台

- **最新 Tag**：`backup@1.0.1`
- **支持平台**：`iOS / Android / macOS`（⚠️ **不支持 Web**，依赖本地沙盒 `dart:io`、后台 Isolate 与原生云容器）

## 📦 接入方式 (Installation)

```yaml
dependencies:
  core_backup:
    git:
      url: git@github.com:janzun/flutter_foundation.git
      path: packages/core_backup
      ref: backup@1.0.1
```

## ⚙️ 必要配置 (Configuration)

### 1. Android (`android/app/src/main/AndroidManifest.xml` & Google Cloud Console)
* 关闭系统默认 Auto Backup，避免与本地数据库/私有云备份冲突：
```xml
<application android:allowBackup="false" ...>
```
* 在 Google Cloud Console 开启 **Google Drive API**，OAuth 同意屏幕添加 `https://www.googleapis.com/auth/drive.appdata` 范围，并配置 Debug/Release 的 **SHA-1** 指纹。

### 2. iOS / macOS (Xcode Capabilities)
* 在 Xcode `Signing & Capabilities` 中勾选 **iCloud** -> 勾选 **iCloud Documents**，并配置容器 ID（如 `iCloud.com.yourcompany.app`，与 `BackupConfig.iCloudContainerId` 一致）。
* ⚠️ **审核红线**：若在 iOS 端同时提供 Google Drive 备份入口，授权按钮文案必须使用 **`Connect Google Drive`**（禁止使用 `Sign in with Google`，以免触发 Sign in with Apple 等价审核要求）。

---

## 🧩 标准使用约束与极简接线范例 (Usage Contract)

```dart
await Backup.init(
  config: BackupConfig(
    appId: 'my_app',
    schemaVersion: 1,
    iCloudContainerId: 'iCloud.com.example.myapp',
    isPro: () => Pay.isPro,
  ),
  dataSource: MyAppBackupDataSource(), // 实现 exportToStaging / restoreFromStaging
);
// 数据变更后标记脏数据（自动防抖 + 退后台静默备份）
await Backup.markDirty();
```

---

## 📚 完整 API 列表 (API Reference)

### 1. 统一门面 `Backup`

```dart
class Backup {
  static Future<void> init({required BackupConfig config, required BackupDataSource dataSource});
  static Future<void> dispose();
  static ValueListenable<BackupState> get stateListenable;
  static Stream<BackupState> get stateStream;
  static BackupManifest? get lastSuccessfulManifest;

  static Future<void> markDirty();
  static Future<BackupResult<BackupManifest>> syncNow({bool allowInteractiveAuth = true});
  static Future<BackupResult<RemoteBackupProbe>> checkRemoteBackup({bool silentAuthOnly = true});
  static Future<BackupResult<BackupManifest>> restoreFromCloud({bool allowInteractiveAuth = true});
  static Future<BackupResult<File>> exportLocalZip({String? customFileName});
  static Future<BackupResult<BackupManifest>> importLocalZip(File zipFile);
  static Future<BackupResult<bool>> connectCloud();
  static Future<void> disconnectCloud();
  static Future<void> setSystemBackupExcluded(bool excluded);
}
```

### 2. 核心模型与状态

```dart
class BackupConfig {
  const BackupConfig({
    required String appId,
    required FutureOr<bool> Function() isPro,
    int schemaVersion = 1,
    String? appVersion,
    String? deviceName,
    String? iCloudContainerId,
    Duration debounceDuration = const Duration(minutes: 5),
    Duration foregroundDebounceDelay = const Duration(seconds: 30),
    bool wifiOnly = false,
    bool excludeFromSystemBackupWhenPro = true,
    BackupCloudProvider? cloudProvider,
  });
}

class BackupManifest {
  final String appId;
  final int schemaVersion;
  final String? appVersion;
  final String? deviceName;
  final int createdAtMs;
  final String sha256;
  final int sizeBytes;
  final Map<String, dynamic> summary;
  Map<String, dynamic> toJson();
  factory BackupManifest.fromJson(Map<String, dynamic> json);
}

enum BackupErrorCode {
  notInitialized, notPro, authExpired, icloudUnavailable,
  networkUnavailable, wifiRequired, corruptArchive, incompatibleSchema,
  remoteNotFound, providerError, dataSourceError, unknown,
}

enum BackupSyncPhase { exporting, archiving, uploading, downloading, verifying, restoring }

class BackupException implements Exception {
  final BackupErrorCode code;
  final String message;
  final Object? cause;
  const BackupException(this.code, this.message, {this.cause});
}

sealed class BackupState {}
final class BackupIdle extends BackupState { final BackupManifest? lastManifest; }
final class BackupSyncing extends BackupState { final BackupSyncPhase phase; final double? progress; }
final class BackupAuthExpired extends BackupState { final String providerId; final String? message; }
final class BackupError extends BackupState { final BackupErrorCode code; final String message; final Object? cause; }

class BackupResult<T> {
  bool get isOk;
  bool get isErr;
  T? get data;
  BackupErrorCode? get errorCode;
  String? get errorMessage;
  R fold<R>(R Function(T data) onOk, R Function(BackupErrorCode code, String message) onErr);
}

class RemoteBackupProbe {
  final bool exists;
  final BackupManifest? manifest;
  final String providerId;
}
```

### 3. 抽象契约、适配器与底层引擎

```dart
abstract class BackupDataSource {
  Future<void> exportToStaging(Directory stagingDir);
  Future<void> restoreFromStaging(Directory stagingDir, BackupManifest manifest);
  Future<List<String>> getSystemBackupExcludedPaths() async => const [];
  Future<Map<String, dynamic>> buildSummary(Directory stagingDir) async => const {};
}

abstract class BackupCloudProvider {
  String get providerId;
  Future<bool> ensureAuthorized({bool silentOnly = true});
  Future<void> disconnect();
  Future<BackupManifest?> fetchRemoteManifest();
  Future<void> uploadPackage({required File archiveFile, required BackupManifest manifest, void Function(double progress)? onProgress});
  Future<void> downloadPackage({required File targetFile, void Function(double progress)? onProgress});
}

class ICloudBackupProvider implements BackupCloudProvider { ICloudBackupProvider({required String containerId}); }
class GoogleDriveBackupProvider implements BackupCloudProvider { GoogleDriveBackupProvider({GoogleSignIn? googleSignIn, Future<drive.DriveApi?> Function()? driveApiFactory}); }
class NoopCloudProvider implements BackupCloudProvider { const NoopCloudProvider(); }

class StreamArchiveEngine {
  static Future<BackupManifest> packDirectory({required Directory stagingDir, required String targetZipPath, required BackupManifest baseManifest});
  static Future<String> computeFileSha256(File file);
  static Future<BackupManifest> unpackAndVerify({required File zipFile, required Directory targetDir, required int maxSchemaVersion, String? expectedSha256, String? expectedAppId, int maxEntries = 10000, int maxTotalUncompressedBytes = 512 * 1024 * 1024});
}

class SystemBackupGuard {
  static Future<void> setExcludedFromBackup({required List<String> paths, required bool excluded});
}
```
