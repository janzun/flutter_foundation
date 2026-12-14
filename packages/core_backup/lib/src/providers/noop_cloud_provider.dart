import 'dart:io';
import '../contracts/backup_cloud_provider.dart';
import '../models/backup_manifest.dart';

/// Local-only no-op cloud provider used when no cloud channel is configured.
class NoopCloudProvider implements BackupCloudProvider {
  const NoopCloudProvider();

  @override
  String get providerId => 'noop';

  @override
  Future<bool> ensureAuthorized({bool silentOnly = true}) async => false;

  @override
  Future<void> disconnect() async {}

  @override
  Future<BackupManifest?> fetchRemoteManifest() async => null;

  @override
  Future<void> uploadPackage({
    required File archiveFile,
    required BackupManifest manifest,
    void Function(double progress)? onProgress,
  }) async {}

  @override
  Future<void> downloadPackage({
    required File targetFile,
    void Function(double progress)? onProgress,
  }) async {}
}
