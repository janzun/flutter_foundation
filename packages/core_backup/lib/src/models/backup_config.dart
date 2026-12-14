import 'dart:async';
import '../contracts/backup_cloud_provider.dart';

/// Configuration for initializing the [Backup] facade.
class BackupConfig {
  /// Unique application identifier stored in the backup manifest.
  final String appId;

  /// Current local data schema version used for compatibility checks on restore.
  final int schemaVersion;

  /// Optional application version string (e.g., `1.0.0+1`).
  final String? appVersion;

  /// Optional human-readable device name stored in the manifest.
  final String? deviceName;

  /// iCloud container identifier required on iOS/macOS (e.g., `iCloud.com.example.app`).
  final String? iCloudContainerId;

  /// Minimum cooldown interval between automatic background backups.
  final Duration debounceDuration;

  /// Delay after [Backup.markDirty] before attempting a foreground silent backup.
  final Duration foregroundDebounceDelay;

  /// Whether automatic backups require a Wi-Fi (or Ethernet) connection.
  final bool wifiOnly;

  /// Whether to automatically exclude local data paths from iOS/macOS system backup when Pro is active.
  final bool excludeFromSystemBackupWhenPro;

  /// Async callback returning whether the current user has Pro/cloud backup entitlement.
  final FutureOr<bool> Function() isPro;

  /// Optional custom [BackupCloudProvider]. When null, the platform default is selected.
  final BackupCloudProvider? cloudProvider;

  const BackupConfig({
    required this.appId,
    required this.isPro,
    this.schemaVersion = 1,
    this.appVersion,
    this.deviceName,
    this.iCloudContainerId,
    this.debounceDuration = const Duration(minutes: 5),
    this.foregroundDebounceDelay = const Duration(seconds: 30),
    this.wifiOnly = false,
    this.excludeFromSystemBackupWhenPro = true,
    this.cloudProvider,
  });
}
