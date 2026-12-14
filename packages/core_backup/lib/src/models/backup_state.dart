import 'backup_manifest.dart';

/// Standardized error codes for backup and restore operations.
enum BackupErrorCode {
  notInitialized,
  notPro,
  authExpired,
  icloudUnavailable,
  networkUnavailable,
  wifiRequired,
  corruptArchive,
  incompatibleSchema,
  remoteNotFound,
  providerError,
  dataSourceError,
  unknown,
}

/// Active phase while [BackupSyncing] is in progress.
enum BackupSyncPhase {
  exporting,
  archiving,
  uploading,
  downloading,
  verifying,
  restoring,
}

/// Sealed state emitted by [Backup.stateListenable] and [Backup.stateStream].
sealed class BackupState {
  const BackupState();
}

/// Backup coordinator is idle.
final class BackupIdle extends BackupState {
  final BackupManifest? lastManifest;

  const BackupIdle({this.lastManifest});
}

/// A backup, restore, export, or import operation is currently running.
final class BackupSyncing extends BackupState {
  final BackupSyncPhase phase;
  final double? progress;

  const BackupSyncing({required this.phase, this.progress});
}

/// Cloud authorization is missing or expired and requires user interaction.
final class BackupAuthExpired extends BackupState {
  final String providerId;
  final String? message;

  const BackupAuthExpired(this.providerId, {this.message});
}

/// An error occurred during the last backup or restore operation.
final class BackupError extends BackupState {
  final BackupErrorCode code;
  final String message;
  final Object? cause;

  const BackupError({
    required this.code,
    required this.message,
    this.cause,
  });
}
