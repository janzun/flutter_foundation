import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:icloud_storage/icloud_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../contracts/backup_cloud_provider.dart';
import '../models/backup_manifest.dart';
import '../models/backup_result.dart';
import '../models/backup_state.dart';

/// iOS / macOS private iCloud container adapter using `icloud_storage`.
class ICloudBackupProvider implements BackupCloudProvider {
  ICloudBackupProvider({
    required this.containerId,
    this.transferTimeout = const Duration(minutes: 3),
  });

  final String containerId;
  final Duration transferTimeout;

  static const String _manifestRelativePath = 'backups/manifest.json';
  static const String _archiveRelativePath = 'backups/latest_backup.zip';

  @override
  String get providerId => 'icloud';

  @override
  Future<bool> ensureAuthorized({bool silentOnly = true}) async {
    if (containerId.trim().isEmpty) {
      throw const BackupException(
        BackupErrorCode.icloudUnavailable,
        'iCloud containerId is not configured.',
      );
    }
    try {
      await ICloudStorage.gather(containerId: containerId);
      return true;
    } on PlatformException catch (e) {
      if (e.code == PlatformExceptionCode.iCloudConnectionOrPermission) {
        return false;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> disconnect() async {
    // iCloud relies on the OS Apple ID session; nothing to sign out locally.
  }

  @override
  Future<BackupManifest?> fetchRemoteManifest() async {
    final files = await _safeGather();
    final hasManifest =
        files.any((f) => f.relativePath == _manifestRelativePath);
    if (!hasManifest) return null;

    final tempDir = await getTemporaryDirectory();
    final localManifest = File(
      p.join(
        tempDir.path,
        'icloud_manifest_${DateTime.now().microsecondsSinceEpoch}.json',
      ),
    );
    try {
      await _downloadAndAwait(
        relativePath: _manifestRelativePath,
        destinationPath: localManifest.path,
      );
      if (!localManifest.existsSync()) return null;
      try {
        final decoded = jsonDecode(await localManifest.readAsString());
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('iCloud manifest is not a JSON object');
        }
        return BackupManifest.fromJson(decoded);
      } catch (e) {
        throw BackupException(
          BackupErrorCode.corruptArchive,
          'Invalid iCloud manifest.json: $e',
          cause: e,
        );
      }
    } on PlatformException catch (e) {
      if (e.code == PlatformExceptionCode.fileNotFound) return null;
      throw BackupException(
        BackupErrorCode.providerError,
        'Failed to fetch iCloud manifest: ${e.message}',
        cause: e,
      );
    } finally {
      if (localManifest.existsSync()) {
        try {
          await localManifest.delete();
        } catch (_) {}
      }
    }
  }

  @override
  Future<void> uploadPackage({
    required File archiveFile,
    required BackupManifest manifest,
    void Function(double progress)? onProgress,
  }) async {
    final tempDir = await getTemporaryDirectory();
    final tempManifestFile = File(
      p.join(
        tempDir.path,
        'icloud_upload_manifest_${DateTime.now().microsecondsSinceEpoch}.json',
      ),
    );
    try {
      await tempManifestFile.writeAsString(jsonEncode(manifest.toJson()));

      await _uploadAndAwait(
        filePath: archiveFile.path,
        destinationRelativePath: _archiveRelativePath,
        onProgress: onProgress,
      );
      await _uploadAndAwait(
        filePath: tempManifestFile.path,
        destinationRelativePath: _manifestRelativePath,
      );
    } on PlatformException catch (e) {
      throw BackupException(
        e.code == PlatformExceptionCode.iCloudConnectionOrPermission
            ? BackupErrorCode.icloudUnavailable
            : BackupErrorCode.providerError,
        'iCloud upload failed: ${e.message}',
        cause: e,
      );
    } finally {
      if (tempManifestFile.existsSync()) {
        try {
          await tempManifestFile.delete();
        } catch (_) {}
      }
    }
  }

  @override
  Future<void> downloadPackage({
    required File targetFile,
    void Function(double progress)? onProgress,
  }) async {
    // 前置检查远端归档是否存在，避免 icloud_storage 对不存在文件映射为 E_NAT 或无限挂起
    final files = await _safeGather();
    final hasArchive = files.any((f) => f.relativePath == _archiveRelativePath);
    if (!hasArchive) {
      throw const BackupException(
        BackupErrorCode.remoteNotFound,
        'No backup archive found in iCloud.',
      );
    }

    if (!targetFile.parent.existsSync()) {
      await targetFile.parent.create(recursive: true);
    }
    try {
      await _downloadAndAwait(
        relativePath: _archiveRelativePath,
        destinationPath: targetFile.path,
        onProgress: onProgress,
      );
    } on PlatformException catch (e) {
      if (e.code == PlatformExceptionCode.fileNotFound) {
        throw const BackupException(
          BackupErrorCode.remoteNotFound,
          'No backup archive found in iCloud.',
        );
      }
      throw BackupException(
        e.code == PlatformExceptionCode.iCloudConnectionOrPermission
            ? BackupErrorCode.icloudUnavailable
            : BackupErrorCode.providerError,
        'iCloud download failed: ${e.message}',
        cause: e,
      );
    }
  }

  Future<List<ICloudFile>> _safeGather() async {
    try {
      return await ICloudStorage.gather(containerId: containerId);
    } on PlatformException catch (e) {
      if (e.code == PlatformExceptionCode.iCloudConnectionOrPermission) {
        throw const BackupException(
          BackupErrorCode.icloudUnavailable,
          'iCloud container is unavailable or user is not signed in.',
        );
      }
      rethrow;
    }
  }

  Future<void> _uploadAndAwait({
    required String filePath,
    required String destinationRelativePath,
    void Function(double progress)? onProgress,
  }) async {
    final completer = Completer<void>();
    StreamSubscription<double>? sub;

    try {
      await ICloudStorage.upload(
        containerId: containerId,
        filePath: filePath,
        destinationRelativePath: destinationRelativePath,
        onProgress: (stream) {
          sub = stream.listen(
            (pct) => onProgress?.call((pct / 100.0).clamp(0.0, 1.0)),
            onError: (Object err, StackTrace st) {
              if (!completer.isCompleted) completer.completeError(err, st);
            },
            onDone: () {
              if (!completer.isCompleted) completer.complete();
            },
            cancelOnError: true,
          );
        },
      );

      await completer.future.timeout(
        transferTimeout,
        onTimeout: () => throw const BackupException(
          BackupErrorCode.providerError,
          'iCloud upload timed out waiting for transfer completion.',
        ),
      );
    } finally {
      await sub?.cancel();
    }
  }

  Future<void> _downloadAndAwait({
    required String relativePath,
    required String destinationPath,
    void Function(double progress)? onProgress,
  }) async {
    final completer = Completer<void>();
    StreamSubscription<double>? sub;

    try {
      await ICloudStorage.download(
        containerId: containerId,
        relativePath: relativePath,
        destinationFilePath: destinationPath,
        onProgress: (stream) {
          sub = stream.listen(
            (pct) => onProgress?.call((pct / 100.0).clamp(0.0, 1.0)),
            onError: (Object err, StackTrace st) {
              if (!completer.isCompleted) completer.completeError(err, st);
            },
            onDone: () {
              if (!completer.isCompleted) completer.complete();
            },
            cancelOnError: true,
          );
        },
      );

      await completer.future.timeout(
        transferTimeout,
        onTimeout: () => throw const BackupException(
          BackupErrorCode.providerError,
          'iCloud download timed out waiting for transfer completion.',
        ),
      );
    } finally {
      await sub?.cancel();
    }
  }
}
