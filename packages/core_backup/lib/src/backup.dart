import 'dart:io';
import 'package:flutter/foundation.dart';
import 'contracts/backup_cloud_provider.dart';
import 'contracts/backup_data_source.dart';
import 'engine/backup_coordinator.dart';
import 'models/backup_config.dart';
import 'models/backup_manifest.dart';
import 'models/backup_result.dart';
import 'models/backup_state.dart';
import 'providers/gdrive_backup_provider.dart';
import 'providers/icloud_backup_provider.dart';
import 'providers/noop_cloud_provider.dart';

/// Unified static facade for local-first & private cloud backup and restore.
class Backup {
  Backup._();

  static BackupCoordinator? _coordinator;

  static BackupCoordinator get _requireCoordinator {
    final c = _coordinator;
    if (c == null) {
      throw const BackupException(
        BackupErrorCode.notInitialized,
        'Backup.init() must be called before using Backup.',
      );
    }
    return c;
  }

  /// Initializes the global [Backup] facade with [config] and [dataSource].
  static Future<void> init({
    required BackupConfig config,
    required BackupDataSource dataSource,
  }) async {
    final previous = _coordinator;
    _coordinator = null;
    await previous?.dispose();

    final provider = config.cloudProvider ?? _resolveDefaultProvider(config);
    final coordinator = BackupCoordinator(
      config: config,
      dataSource: dataSource,
      provider: provider,
    );
    try {
      await coordinator.initialize();
      _coordinator = coordinator;
    } catch (_) {
      await coordinator.dispose();
      rethrow;
    }
  }

  /// Disposes the active coordinator (primarily for testing or teardown).
  static Future<void> dispose() async {
    await _coordinator?.dispose();
    _coordinator = null;
  }

  /// Reactive [ValueListenable] of the current [BackupState].
  static ValueListenable<BackupState> get stateListenable =>
      _requireCoordinator.stateNotifier;

  /// Broadcast stream of [BackupState] transitions.
  static Stream<BackupState> get stateStream => _requireCoordinator.stateStream;

  /// Most recent successfully synced/restored/exported [BackupManifest], if any.
  static BackupManifest? get lastSuccessfulManifest =>
      _coordinator?.lastSuccessfulManifest;

  /// Marks local data as dirty and schedules a debounced silent backup (when Pro).
  static Future<void> markDirty() async {
    await _coordinator?.markDirty();
  }

  /// Immediately runs a backup to the configured private cloud.
  static Future<BackupResult<BackupManifest>> syncNow({
    bool allowInteractiveAuth = true,
  }) async {
    final c = _coordinator;
    if (c == null) {
      return const BackupResult.err(
        BackupErrorCode.notInitialized,
        'Backup.init() has not been called.',
      );
    }
    return c.syncNow(allowInteractiveAuth: allowInteractiveAuth);
  }

  /// Probes the remote cloud for an existing backup manifest without downloading the archive.
  static Future<BackupResult<RemoteBackupProbe>> checkRemoteBackup({
    bool silentAuthOnly = true,
  }) async {
    final c = _coordinator;
    if (c == null) {
      return const BackupResult.err(
        BackupErrorCode.notInitialized,
        'Backup.init() has not been called.',
      );
    }
    return c.checkRemoteBackup(silentAuthOnly: silentAuthOnly);
  }

  /// Downloads, verifies SHA-256 & schema, and restores the remote backup.
  static Future<BackupResult<BackupManifest>> restoreFromCloud({
    bool allowInteractiveAuth = true,
  }) async {
    final c = _coordinator;
    if (c == null) {
      return const BackupResult.err(
        BackupErrorCode.notInitialized,
        'Backup.init() has not been called.',
      );
    }
    return c.restoreFromCloud(allowInteractiveAuth: allowInteractiveAuth);
  }

  /// Exports all app data into a local `.zip` archive in the temporary directory.
  static Future<BackupResult<File>> exportLocalZip({
    String? customFileName,
  }) async {
    final c = _coordinator;
    if (c == null) {
      return const BackupResult.err(
        BackupErrorCode.notInitialized,
        'Backup.init() has not been called.',
      );
    }
    return c.exportLocalZip(customFileName: customFileName);
  }

  /// Verifies and restores app data from a user-selected local `.zip` file.
  static Future<BackupResult<BackupManifest>> importLocalZip(
    File zipFile,
  ) async {
    final c = _coordinator;
    if (c == null) {
      return const BackupResult.err(
        BackupErrorCode.notInitialized,
        'Backup.init() has not been called.',
      );
    }
    return c.importLocalZip(zipFile);
  }

  /// Initiates interactive cloud authorization (e.g., `Connect Google Drive`).
  static Future<BackupResult<bool>> connectCloud() async {
    final c = _coordinator;
    if (c == null) {
      return const BackupResult.err(
        BackupErrorCode.notInitialized,
        'Backup.init() has not been called.',
      );
    }
    return c.connectCloud();
  }

  /// Disconnects/signs out of the active cloud provider.
  static Future<void> disconnectCloud() async {
    await _coordinator?.disconnectCloud();
  }

  /// Sets iOS/macOS `NSURLIsExcludedFromBackupKey` on paths provided by [BackupDataSource].
  static Future<void> setSystemBackupExcluded(bool excluded) async {
    await _coordinator?.setSystemBackupExcluded(excluded);
  }

  static BackupCloudProvider _resolveDefaultProvider(BackupConfig config) {
    if (Platform.isIOS || Platform.isMacOS) {
      final containerId = config.iCloudContainerId;
      if (containerId != null && containerId.trim().isNotEmpty) {
        return ICloudBackupProvider(containerId: containerId);
      }
      return const NoopCloudProvider();
    }
    if (Platform.isAndroid) {
      return GoogleDriveBackupProvider();
    }
    return const NoopCloudProvider();
  }
}
