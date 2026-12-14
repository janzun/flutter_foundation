import 'dart:io';
import '../models/backup_manifest.dart';

/// Application data adapter contract implemented by each host app.
abstract class BackupDataSource {
  /// Exports database snapshots, KV preferences, and attachments into [stagingDir].
  Future<void> exportToStaging(Directory stagingDir);

  /// Restores application data from the verified & extracted [stagingDir].
  Future<void> restoreFromStaging(
    Directory stagingDir,
    BackupManifest manifest,
  );

  /// Optional list of local file/directory paths to exclude from OS-level backups on iOS/macOS.
  Future<List<String>> getSystemBackupExcludedPaths() async => const [];

  /// Optional hook to compute lightweight summary metadata from [stagingDir].
  Future<Map<String, dynamic>> buildSummary(Directory stagingDir) async =>
      const {};
}
