import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import '../models/backup_manifest.dart';
import '../models/backup_result.dart';
import '../models/backup_state.dart';

/// Streaming `.zip` archive & SHA-256 verification engine executed in a background isolate.
class StreamArchiveEngine {
  StreamArchiveEngine._();

  static const String manifestFileName = 'manifest.json';

  /// Packs [stagingDir] into [targetZipPath] inside a background [Isolate],
  /// embeds `manifest.json`, and returns the finalized [BackupManifest] with streaming SHA-256.
  static Future<BackupManifest> packDirectory({
    required Directory stagingDir,
    required String targetZipPath,
    required BackupManifest baseManifest,
  }) async {
    final stagingPath = stagingDir.path;
    final manifestMap = baseManifest.toJson();

    final result = await Isolate.run(() async {
      final sourceDir = Directory(stagingPath);
      if (!sourceDir.existsSync()) {
        throw const BackupException(
          BackupErrorCode.dataSourceError,
          'Staging directory does not exist.',
        );
      }

      // Write inner manifest.json into staging directory before archiving.
      final innerManifestFile = File(p.join(stagingPath, manifestFileName));
      await innerManifestFile.writeAsString(jsonEncode(manifestMap));

      final targetFile = File(targetZipPath);
      if (!targetFile.parent.existsSync()) {
        await targetFile.parent.create(recursive: true);
      }

      final tempZipPath =
          '${targetZipPath}_tmp_${DateTime.now().microsecondsSinceEpoch}.zip';
      final tempZipFile = File(tempZipPath);
      if (tempZipFile.existsSync()) {
        await tempZipFile.delete();
      }

      final encoder = ZipFileEncoder();
      encoder.create(tempZipPath);
      try {
        await encoder.addDirectory(
          sourceDir,
          includeDirName: false,
          filter: (entity, _) {
            final ep = entity.path;
            if (ep == targetZipPath || ep == tempZipPath) {
              return ZipFileOperation.skip;
            }
            return ZipFileOperation.include;
          },
        );
        await encoder.close();

        if (targetFile.existsSync()) {
          await targetFile.delete();
        }
        final finalZip = await tempZipFile.rename(targetZipPath);

        // Stream-compute SHA-256 without loading the archive into memory.
        final digest = await finalZip.openRead().transform(sha256).first;
        final sizeBytes = await finalZip.length();

        return (sha256Hex: digest.toString(), sizeBytes: sizeBytes);
      } catch (e) {
        if (tempZipFile.existsSync()) {
          try {
            await tempZipFile.delete();
          } catch (_) {}
        }
        rethrow;
      }
    });

    return baseManifest.copyWith(
      sha256: result.sha256Hex,
      sizeBytes: result.sizeBytes,
    );
  }

  /// Computes the lowercase hex SHA-256 digest of [file] using streaming I/O.
  static Future<String> computeFileSha256(File file) async {
    final filePath = file.path;
    return Isolate.run(() async {
      final f = File(filePath);
      final digest = await f.openRead().transform(sha256).first;
      return digest.toString();
    });
  }

  /// Verifies optional [expectedSha256], extracts [zipFile] into [targetDir],
  /// enforces Zip Slip path containment, validates `manifest.json`, and checks [maxSchemaVersion].
  static Future<BackupManifest> unpackAndVerify({
    required File zipFile,
    required Directory targetDir,
    required int maxSchemaVersion,
    String? expectedSha256,
  }) async {
    if (!zipFile.existsSync()) {
      throw const BackupException(
        BackupErrorCode.corruptArchive,
        'Backup archive file does not exist.',
      );
    }

    final zipPath = zipFile.path;
    final targetPath = targetDir.path;

    final manifestMap = await Isolate.run(() async {
      final f = File(zipPath);

      if (expectedSha256 != null && expectedSha256.isNotEmpty) {
        final digest = await f.openRead().transform(sha256).first;
        if (digest.toString().toLowerCase() != expectedSha256.toLowerCase()) {
          throw const BackupException(
            BackupErrorCode.corruptArchive,
            'Backup archive SHA-256 checksum mismatch.',
          );
        }
      }

      final destDir = Directory(targetPath);
      if (!destDir.existsSync()) {
        await destDir.create(recursive: true);
      }
      final canonicalDest = destDir.resolveSymbolicLinksSync();

      final inputStream = InputFileStream(zipPath);
      try {
        final archive = ZipDecoder().decodeStream(inputStream);
        for (final entry in archive) {
          final normalized = entry.name.replaceAll('\\', '/');
          if (normalized.isEmpty ||
              normalized.startsWith('/') ||
              normalized.contains('../') ||
              normalized == '..') {
            throw BackupException(
              BackupErrorCode.corruptArchive,
              'Unsafe path in archive: ${entry.name}',
            );
          }

          final outPath = p.normalize(p.join(canonicalDest, normalized));
          if (!p.isWithin(canonicalDest, outPath)) {
            throw BackupException(
              BackupErrorCode.corruptArchive,
              'Archive entry escapes target directory: ${entry.name}',
            );
          }

          if (entry.isFile) {
            final outFile = File(outPath);
            if (!outFile.parent.existsSync()) {
              await outFile.parent.create(recursive: true);
            }
            final outputStream = OutputFileStream(outPath);
            try {
              entry.writeContent(outputStream);
            } finally {
              await outputStream.close();
            }
          } else {
            final dir = Directory(outPath);
            if (!dir.existsSync()) {
              await dir.create(recursive: true);
            }
          }
        }
      } on BackupException {
        rethrow;
      } catch (e) {
        throw BackupException(
          BackupErrorCode.corruptArchive,
          'Failed to decode backup archive: $e',
          cause: e,
        );
      } finally {
        await inputStream.close();
      }

      final manifestFile = File(p.join(canonicalDest, manifestFileName));
      if (!manifestFile.existsSync()) {
        throw const BackupException(
          BackupErrorCode.corruptArchive,
          'Backup archive is missing manifest.json.',
        );
      }

      try {
        final raw = await manifestFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('manifest.json root is not an object');
        }
        return decoded;
      } catch (e) {
        throw BackupException(
          BackupErrorCode.corruptArchive,
          'Invalid manifest.json in backup archive: $e',
          cause: e,
        );
      }
    });

    final manifest = BackupManifest.fromJson(manifestMap);
    if (manifest.schemaVersion > maxSchemaVersion) {
      throw BackupException(
        BackupErrorCode.incompatibleSchema,
        'Backup schema v${manifest.schemaVersion} exceeds supported v$maxSchemaVersion.',
      );
    }

    return manifest;
  }
}
