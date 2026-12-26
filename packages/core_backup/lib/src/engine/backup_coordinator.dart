import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../contracts/backup_cloud_provider.dart';
import '../contracts/backup_data_source.dart';
import '../models/backup_config.dart';
import '../models/backup_manifest.dart';
import '../models/backup_result.dart';
import '../models/backup_state.dart';
import '../platform/system_backup_guard.dart';
import 'stream_archive_engine.dart';

/// Core orchestration engine: single-flight lock, dirty persistence,
/// lifecycle & foreground debounce scheduling, Pro gate, and staging cleanup.
class BackupCoordinator with WidgetsBindingObserver {
  BackupCoordinator({
    required this.config,
    required this.dataSource,
    required this.provider,
    SharedPreferences? prefs,
    Future<Directory> Function()? tempDirProvider,
    Future<List<ConnectivityResult>> Function()? connectivityChecker,
  })  : _prefs = prefs,
        _tempDirProvider = tempDirProvider ?? getTemporaryDirectory,
        _connectivityChecker =
            connectivityChecker ?? (() => Connectivity().checkConnectivity());

  static const String _kDirtyKeyPrefix = 'core_backup_dirty_';
  static const String _kLastBackupAtPrefix = 'core_backup_last_at_';
  static const String _kLastManifestPrefix = 'core_backup_last_manifest_';

  final BackupConfig config;
  final BackupDataSource dataSource;
  final BackupCloudProvider provider;
  SharedPreferences? _prefs;
  final Future<Directory> Function() _tempDirProvider;
  final Future<List<ConnectivityResult>> Function() _connectivityChecker;

  final ValueNotifier<BackupState> stateNotifier =
      ValueNotifier<BackupState>(const BackupIdle());
  final StreamController<BackupState> _stateController =
      StreamController<BackupState>.broadcast();

  Stream<BackupState> get stateStream => _stateController.stream;

  BackupManifest? _lastSuccessfulManifest;
  BackupManifest? get lastSuccessfulManifest => _lastSuccessfulManifest;

  bool _isRunning = false;
  bool _disposed = false;
  bool _observerAdded = false;
  int _dirtyGeneration = 0;
  Timer? _foregroundTimer;

  String get _dirtyKey => '$_kDirtyKeyPrefix${config.appId}';
  String get _lastAtKey => '$_kLastBackupAtPrefix${config.appId}';
  String get _lastManifestKey => '$_kLastManifestPrefix${config.appId}';

  BackupErrorCode _unauthorizedErrorCode() {
    if (provider.providerId == 'icloud') {
      return BackupErrorCode.icloudUnavailable;
    }
    if (provider.providerId == 'noop') {
      return BackupErrorCode.providerError;
    }
    return BackupErrorCode.authExpired;
  }

  Future<void> initialize() async {
    _prefs ??= await SharedPreferences.getInstance();
    if (_disposed) return;

    final rawManifest = _prefs!.getString(_lastManifestKey);
    if (rawManifest != null && rawManifest.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawManifest);
        if (decoded is Map<String, dynamic>) {
          _lastSuccessfulManifest = BackupManifest.fromJson(decoded);
        }
      } catch (_) {}
    }

    _emitState(BackupIdle(lastManifest: _lastSuccessfulManifest));
    if (!_observerAdded) {
      WidgetsBinding.instance.addObserver(this);
      _observerAdded = true;
    }

    if (config.excludeFromSystemBackupWhenPro) {
      bool isPro = false;
      try {
        isPro = await config.isPro();
      } catch (_) {}
      if (_disposed) return;
      if (isPro) {
        await setSystemBackupExcluded(true);
      }
    }
    if (_disposed) return;

    // Resume any interrupted dirty backup on startup.
    if (_isDirty) {
      _scheduleForegroundBackup();
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _foregroundTimer?.cancel();
    _foregroundTimer = null;
    if (_observerAdded) {
      WidgetsBinding.instance.removeObserver(this);
      _observerAdded = false;
    }
    await _stateController.close();
    stateNotifier.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if (state == AppLifecycleState.paused) {
      unawaited(_tryAutoBackup());
    } else if (state == AppLifecycleState.resumed && _isDirty) {
      _scheduleForegroundBackup();
    }
  }

  bool get _isDirty => _prefs?.getBool(_dirtyKey) ?? false;

  int get _lastBackupAtMs => _prefs?.getInt(_lastAtKey) ?? 0;

  Future<void> markDirty() async {
    if (_disposed) return;
    bool isPro = false;
    try {
      isPro = await config.isPro();
    } catch (_) {
      return;
    }
    if (_disposed || !isPro) return;

    _dirtyGeneration++;
    await _prefs?.setBool(_dirtyKey, true);
    _scheduleForegroundBackup();
  }

  void _scheduleForegroundBackup({Duration? delay}) {
    if (_disposed) return;
    _foregroundTimer?.cancel();
    final targetDelay = delay ?? config.foregroundDebounceDelay;
    if (targetDelay <= Duration.zero) return;
    _foregroundTimer = Timer(targetDelay, () {
      unawaited(_tryAutoBackup());
    });
  }

  Future<void> _tryAutoBackup() async {
    if (_disposed || !_isDirty) return;
    if (_isRunning) {
      // 若当前已有任务运行，待其结束后通过 _dirtyGeneration 机制自动补发
      return;
    }
    bool isPro = false;
    try {
      isPro = await config.isPro();
    } catch (_) {
      return;
    }
    if (_disposed || !isPro) return;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final elapsedMs = nowMs - _lastBackupAtMs;
    final debounceMs = config.debounceDuration.inMilliseconds;
    // 冷却期内自动延后重排定时，避免前台编辑被永久丢弃；时钟回拨 (elapsedMs < 0) 视作冷却到期
    if (elapsedMs >= 0 && elapsedMs < debounceMs) {
      _scheduleForegroundBackup(
        delay: Duration(milliseconds: debounceMs - elapsedMs),
      );
      return;
    }

    await syncNow(allowInteractiveAuth: false, checkNetworkForAuto: true);
  }

  Future<BackupResult<BackupManifest>> syncNow({
    bool allowInteractiveAuth = true,
    bool checkNetworkForAuto = false,
  }) async {
    // 必须在任何 await 之前同步抢占单飞锁，彻底消除 TOCTOU 并发竞态
    if (_isRunning) {
      return const BackupResult.err(
        BackupErrorCode.providerError,
        'Another backup or restore task is already running.',
      );
    }

    _isRunning = true;
    Directory? stagingDir;
    File? tempZipFile;

    try {
      if (!await config.isPro()) {
        return const BackupResult.err(
          BackupErrorCode.notPro,
          'Cloud backup requires Pro entitlement.',
        );
      }

      if (checkNetworkForAuto) {
        final netErr = await _checkNetworkEligibility();
        if (netErr != null) {
          return BackupResult.err(netErr.$1, netErr.$2);
        }
      }

      final authorized = await provider.ensureAuthorized(
        silentOnly: !allowInteractiveAuth,
      );
      if (!authorized) {
        final code = _unauthorizedErrorCode();
        if (code == BackupErrorCode.authExpired) {
          _emitState(
            BackupAuthExpired(
              provider.providerId,
              message: 'Cloud authorization required.',
            ),
          );
        } else {
          _emitState(
            BackupError(
              code: code,
              message: code == BackupErrorCode.icloudUnavailable
                  ? 'iCloud container is unavailable.'
                  : 'Cloud backup provider is not configured.',
            ),
          );
        }
        return BackupResult.err(code, 'Cloud authorization unavailable.');
      }

      // 在导出前记录脏代数，防止上传期间发生的新编辑被后续清脏覆盖丢失
      final syncDirtyGen = _dirtyGeneration;

      _emitState(const BackupSyncing(phase: BackupSyncPhase.exporting));
      final baseTemp = await _tempDirProvider();
      final ts = DateTime.now().microsecondsSinceEpoch;
      stagingDir = Directory(p.join(baseTemp.path, 'core_backup_stage_$ts'));
      await stagingDir.create(recursive: true);

      await dataSource.exportToStaging(stagingDir);
      final summary = await dataSource.buildSummary(stagingDir);

      _emitState(const BackupSyncing(phase: BackupSyncPhase.archiving));
      final zipPath = p.join(baseTemp.path, 'core_backup_pkg_$ts.zip');
      tempZipFile = File(zipPath);

      final baseManifest = BackupManifest(
        appId: config.appId,
        schemaVersion: config.schemaVersion,
        appVersion: config.appVersion,
        deviceName: config.deviceName,
        createdAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
        sha256: '',
        summary: summary,
      );

      final manifest = await StreamArchiveEngine.packDirectory(
        stagingDir: stagingDir,
        targetZipPath: zipPath,
        baseManifest: baseManifest,
      );

      _emitState(
        const BackupSyncing(phase: BackupSyncPhase.uploading, progress: 0),
      );
      await provider.uploadPackage(
        archiveFile: tempZipFile,
        manifest: manifest,
        onProgress: (progress) {
          _emitState(
            BackupSyncing(
              phase: BackupSyncPhase.uploading,
              progress: progress,
            ),
          );
        },
      );

      _lastSuccessfulManifest = manifest;
      await _prefs?.setInt(_lastAtKey, manifest.createdAtMs);
      await _prefs?.setString(_lastManifestKey, jsonEncode(manifest.toJson()));

      if (_dirtyGeneration == syncDirtyGen) {
        await _prefs?.setBool(_dirtyKey, false);
      } else {
        // 上传期间有新写入：保留脏标记并重新调度下一次自动备份
        await _prefs?.setBool(_dirtyKey, true);
        _scheduleForegroundBackup();
      }

      _emitState(BackupIdle(lastManifest: manifest));
      return BackupResult.ok(manifest);
    } on BackupException catch (e) {
      if (e.code == BackupErrorCode.authExpired) {
        _emitState(BackupAuthExpired(provider.providerId, message: e.message));
      } else {
        _emitState(BackupError(code: e.code, message: e.message, cause: e));
      }
      return BackupResult.err(e.code, e.message);
    } catch (e) {
      final msg = 'Backup failed: $e';
      _emitState(
        BackupError(code: BackupErrorCode.unknown, message: msg, cause: e),
      );
      return BackupResult.err(BackupErrorCode.unknown, msg);
    } finally {
      _isRunning = false;
      await _safeDeleteDir(stagingDir);
      await _safeDeleteFile(tempZipFile);
    }
  }

  Future<BackupResult<RemoteBackupProbe>> checkRemoteBackup({
    bool silentAuthOnly = true,
  }) async {
    try {
      final authorized =
          await provider.ensureAuthorized(silentOnly: silentAuthOnly);
      if (!authorized) {
        final code = _unauthorizedErrorCode();
        if (code == BackupErrorCode.authExpired) {
          _emitState(BackupAuthExpired(provider.providerId));
        }
        return BackupResult.err(code, 'Cloud authorization unavailable.');
      }
      final manifest = await provider.fetchRemoteManifest();
      return BackupResult.ok(
        RemoteBackupProbe(
          exists: manifest != null,
          manifest: manifest,
          providerId: provider.providerId,
        ),
      );
    } on BackupException catch (e) {
      if (e.code == BackupErrorCode.authExpired) {
        _emitState(BackupAuthExpired(provider.providerId, message: e.message));
      }
      return BackupResult.err(e.code, e.message);
    } catch (e) {
      return BackupResult.err(
        BackupErrorCode.providerError,
        'Failed to probe remote backup: $e',
      );
    }
  }

  Future<BackupResult<BackupManifest>> restoreFromCloud({
    bool allowInteractiveAuth = true,
  }) async {
    if (_isRunning) {
      return const BackupResult.err(
        BackupErrorCode.providerError,
        'Another backup or restore task is already running.',
      );
    }

    _isRunning = true;
    Directory? stagingDir;
    File? downloadedZip;

    try {
      final authorized = await provider.ensureAuthorized(
        silentOnly: !allowInteractiveAuth,
      );
      if (!authorized) {
        final code = _unauthorizedErrorCode();
        if (code == BackupErrorCode.authExpired) {
          _emitState(BackupAuthExpired(provider.providerId));
        }
        return BackupResult.err(code, 'Cloud authorization unavailable.');
      }

      final remoteManifest = await provider.fetchRemoteManifest();
      if (remoteManifest == null) {
        return const BackupResult.err(
          BackupErrorCode.remoteNotFound,
          'No remote backup found.',
        );
      }

      if (remoteManifest.appId != config.appId) {
        return BackupResult.err(
          BackupErrorCode.corruptArchive,
          'Remote backup appId "${remoteManifest.appId}" does not match "${config.appId}".',
        );
      }

      if (remoteManifest.schemaVersion > config.schemaVersion) {
        return BackupResult.err(
          BackupErrorCode.incompatibleSchema,
          'Remote schema v${remoteManifest.schemaVersion} exceeds supported v${config.schemaVersion}.',
        );
      }

      final expectedSha = remoteManifest.sha256.trim();
      if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(expectedSha)) {
        return const BackupResult.err(
          BackupErrorCode.corruptArchive,
          'Remote backup manifest is missing a valid SHA-256 checksum.',
        );
      }

      final baseTemp = await _tempDirProvider();
      final ts = DateTime.now().microsecondsSinceEpoch;
      downloadedZip = File(p.join(baseTemp.path, 'core_restore_$ts.zip'));
      stagingDir = Directory(p.join(baseTemp.path, 'core_restore_stage_$ts'));

      _emitState(
        const BackupSyncing(phase: BackupSyncPhase.downloading, progress: 0),
      );
      await provider.downloadPackage(
        targetFile: downloadedZip,
        onProgress: (progress) {
          _emitState(
            BackupSyncing(
              phase: BackupSyncPhase.downloading,
              progress: progress,
            ),
          );
        },
      );

      _emitState(const BackupSyncing(phase: BackupSyncPhase.verifying));
      final verifiedManifest = await StreamArchiveEngine.unpackAndVerify(
        zipFile: downloadedZip,
        targetDir: stagingDir,
        maxSchemaVersion: config.schemaVersion,
        expectedSha256: expectedSha,
        expectedAppId: config.appId,
      );

      _emitState(const BackupSyncing(phase: BackupSyncPhase.restoring));
      await dataSource.restoreFromStaging(stagingDir, verifiedManifest);

      _lastSuccessfulManifest = verifiedManifest;
      await _prefs?.setBool(_dirtyKey, false);
      await _prefs?.setInt(_lastAtKey, verifiedManifest.createdAtMs);
      await _prefs?.setString(
        _lastManifestKey,
        jsonEncode(verifiedManifest.toJson()),
      );
      _emitState(BackupIdle(lastManifest: verifiedManifest));
      return BackupResult.ok(verifiedManifest);
    } on BackupException catch (e) {
      if (e.code == BackupErrorCode.authExpired) {
        _emitState(BackupAuthExpired(provider.providerId, message: e.message));
      } else {
        _emitState(BackupError(code: e.code, message: e.message, cause: e));
      }
      return BackupResult.err(e.code, e.message);
    } catch (e) {
      final msg = 'Restore failed: $e';
      _emitState(
        BackupError(code: BackupErrorCode.unknown, message: msg, cause: e),
      );
      return BackupResult.err(BackupErrorCode.unknown, msg);
    } finally {
      _isRunning = false;
      await _safeDeleteDir(stagingDir);
      await _safeDeleteFile(downloadedZip);
    }
  }

  Future<BackupResult<File>> exportLocalZip({String? customFileName}) async {
    if (_isRunning) {
      return const BackupResult.err(
        BackupErrorCode.providerError,
        'Another backup or restore task is already running.',
      );
    }

    _isRunning = true;
    Directory? stagingDir;

    try {
      _emitState(const BackupSyncing(phase: BackupSyncPhase.exporting));
      final baseTemp = await _tempDirProvider();
      final ts = DateTime.now().microsecondsSinceEpoch;
      stagingDir = Directory(p.join(baseTemp.path, 'core_export_stage_$ts'));
      await stagingDir.create(recursive: true);

      await dataSource.exportToStaging(stagingDir);
      final summary = await dataSource.buildSummary(stagingDir);

      _emitState(const BackupSyncing(phase: BackupSyncPhase.archiving));
      final fileName =
          customFileName ?? '${config.appId}_backup_$ts.zip';
      final outputPath = p.join(baseTemp.path, fileName);

      final baseManifest = BackupManifest(
        appId: config.appId,
        schemaVersion: config.schemaVersion,
        appVersion: config.appVersion,
        deviceName: config.deviceName,
        createdAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
        sha256: '',
        summary: summary,
      );

      final manifest = await StreamArchiveEngine.packDirectory(
        stagingDir: stagingDir,
        targetZipPath: outputPath,
        baseManifest: baseManifest,
      );

      _lastSuccessfulManifest = manifest;
      _emitState(BackupIdle(lastManifest: manifest));
      return BackupResult.ok(File(outputPath));
    } on BackupException catch (e) {
      _emitState(BackupError(code: e.code, message: e.message, cause: e));
      return BackupResult.err(e.code, e.message);
    } catch (e) {
      final msg = 'Local export failed: $e';
      _emitState(
        BackupError(code: BackupErrorCode.unknown, message: msg, cause: e),
      );
      return BackupResult.err(BackupErrorCode.unknown, msg);
    } finally {
      _isRunning = false;
      await _safeDeleteDir(stagingDir);
    }
  }

  Future<BackupResult<BackupManifest>> importLocalZip(File zipFile) async {
    if (_isRunning) {
      return const BackupResult.err(
        BackupErrorCode.providerError,
        'Another backup or restore task is already running.',
      );
    }

    _isRunning = true;
    Directory? stagingDir;

    try {
      final baseTemp = await _tempDirProvider();
      final ts = DateTime.now().microsecondsSinceEpoch;
      stagingDir = Directory(p.join(baseTemp.path, 'core_import_stage_$ts'));

      _emitState(const BackupSyncing(phase: BackupSyncPhase.verifying));
      final manifest = await StreamArchiveEngine.unpackAndVerify(
        zipFile: zipFile,
        targetDir: stagingDir,
        maxSchemaVersion: config.schemaVersion,
        expectedAppId: config.appId,
      );

      _emitState(const BackupSyncing(phase: BackupSyncPhase.restoring));
      await dataSource.restoreFromStaging(stagingDir, manifest);

      _lastSuccessfulManifest = manifest;
      await _prefs?.setBool(_dirtyKey, false);
      await _prefs?.setInt(_lastAtKey, manifest.createdAtMs);
      await _prefs?.setString(_lastManifestKey, jsonEncode(manifest.toJson()));
      _emitState(BackupIdle(lastManifest: manifest));
      return BackupResult.ok(manifest);
    } on BackupException catch (e) {
      _emitState(BackupError(code: e.code, message: e.message, cause: e));
      return BackupResult.err(e.code, e.message);
    } catch (e) {
      final msg = 'Local import failed: $e';
      _emitState(
        BackupError(code: BackupErrorCode.unknown, message: msg, cause: e),
      );
      return BackupResult.err(BackupErrorCode.unknown, msg);
    } finally {
      _isRunning = false;
      await _safeDeleteDir(stagingDir);
    }
  }

  Future<BackupResult<bool>> connectCloud() async {
    try {
      final ok = await provider.ensureAuthorized(silentOnly: false);
      if (!ok) {
        final code = _unauthorizedErrorCode();
        if (code == BackupErrorCode.authExpired) {
          _emitState(BackupAuthExpired(provider.providerId));
        }
        return BackupResult.err(code, 'Failed to authorize cloud provider.');
      }
      _emitState(BackupIdle(lastManifest: _lastSuccessfulManifest));
      return const BackupResult.ok(true);
    } on BackupException catch (e) {
      return BackupResult.err(e.code, e.message);
    } catch (e) {
      return BackupResult.err(
        BackupErrorCode.providerError,
        'Cloud connect failed: $e',
      );
    }
  }

  Future<void> disconnectCloud() async {
    await provider.disconnect();
    _emitState(BackupIdle(lastManifest: _lastSuccessfulManifest));
  }

  Future<void> setSystemBackupExcluded(bool excluded) async {
    final paths = await dataSource.getSystemBackupExcludedPaths();
    await SystemBackupGuard.setExcludedFromBackup(
      paths: paths,
      excluded: excluded,
    );
  }

  Future<(BackupErrorCode, String)?> _checkNetworkEligibility() async {
    try {
      final results = await _connectivityChecker();
      final hasNetwork = results.any((r) => r != ConnectivityResult.none);
      if (!hasNetwork) {
        return (
          BackupErrorCode.networkUnavailable,
          'No network connection available.'
        );
      }
      if (config.wifiOnly) {
        final hasWifiOrEth = results.any(
          (r) =>
              r == ConnectivityResult.wifi || r == ConnectivityResult.ethernet,
        );
        if (!hasWifiOrEth) {
          return (
            BackupErrorCode.wifiRequired,
            'Wi-Fi connection required for automatic backup.'
          );
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  void _emitState(BackupState next) {
    if (_disposed) return;
    stateNotifier.value = next;
    if (!_stateController.isClosed) {
      _stateController.add(next);
    }
  }

  Future<void> _safeDeleteDir(Directory? dir) async {
    if (dir == null || !dir.existsSync()) return;
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  }

  Future<void> _safeDeleteFile(File? file) async {
    if (file == null || !file.existsSync()) return;
    try {
      await file.delete();
    } catch (_) {}
  }
}
