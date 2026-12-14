import 'dart:io';
import '../models/backup_manifest.dart';

/// Cloud storage channel abstraction (e.g., iCloud, Google Drive, No-op).
abstract class BackupCloudProvider {
  /// Stable provider identifier (e.g., `'icloud'`, `'google_drive'`, `'noop'`).
  String get providerId;

  /// Ensures cloud access is authorized.
  ///
  /// When [silentOnly] is true, implementations MUST NOT show interactive UI.
  Future<bool> ensureAuthorized({bool silentOnly = true});

  /// Signs out or clears cached cloud credentials when supported.
  Future<void> disconnect();

  /// Fetches the remote `manifest.json` without downloading the full archive.
  Future<BackupManifest?> fetchRemoteManifest();

  /// Uploads [archiveFile] and its [manifest] to remote storage.
  Future<void> uploadPackage({
    required File archiveFile,
    required BackupManifest manifest,
    void Function(double progress)? onProgress,
  });

  /// Downloads the remote backup archive into [targetFile].
  Future<void> downloadPackage({
    required File targetFile,
    void Function(double progress)? onProgress,
  });
}
