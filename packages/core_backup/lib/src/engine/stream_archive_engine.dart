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
      var encoderClosed = false;
      try {
        await encoder.addDirectory(
          sourceDir,
          includeDirName: false,
          followLinks: false,
          filter: (entity, _) {
            final ep = entity.path;
            if (ep == targetZipPath || ep == tempZipPath) {
              return ZipFileOperation.skip;
            }
            return ZipFileOperation.include;
          },
        );
        await encoder.close();
        encoderClosed = true;

        final finalZip = await tempZipFile.rename(targetZipPath);

        // Stream-compute SHA-256 without loading the archive into memory.
        final digest = await finalZip.openRead().transform(sha256).first;
        final sizeBytes = await finalZip.length();

        return (sha256Hex: digest.toString(), sizeBytes: sizeBytes);
      } catch (e) {
        if (!encoderClosed) {
          try {
            await encoder.close();
          } catch (_) {}
        }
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
  /// enforces Zip Slip / symlink / Zip Bomb limits, validates `manifest.json` & [expectedAppId],
  /// and checks [maxSchemaVersion].
  static Future<BackupManifest> unpackAndVerify({
    required File zipFile,
    required Directory targetDir,
    required int maxSchemaVersion,
    String? expectedSha256,
    String? expectedAppId,
    int maxEntries = 10000,
    int maxTotalUncompressedBytes = 512 * 1024 * 1024,
  }) async {
    if (!zipFile.existsSync()) {
      throw const BackupException(
        BackupErrorCode.corruptArchive,
        'Backup archive file does not exist.',
      );
    }

    final zipPath = zipFile.path;
    final targetPath = targetDir.path;

    final unpackedResult = await Isolate.run(() async {
      final f = File(zipPath);

      final actualDigest = await f.openRead().transform(sha256).first;
      final actualSha256 = actualDigest.toString();
      final actualSizeBytes = await f.length();

      if (expectedSha256 != null && expectedSha256.isNotEmpty) {
        if (actualSha256.toLowerCase() != expectedSha256.toLowerCase()) {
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
      Archive? archive;
      try {
        // 必须开启 verify: true，确保 CRC32 校验与损坏流不被静默吞没
        archive = ZipDecoder().decodeStream(inputStream, verify: true);
        var entryCount = 0;
        var totalWrittenBytes = 0;

        for (final entry in archive) {
          if (entry.isSymbolicLink) {
            throw BackupException(
              BackupErrorCode.corruptArchive,
              'Symbolic links are not allowed in backup archives: ${entry.name}',
            );
          }

          final normalized = entry.name.replaceAll('\\', '/');
          // 跳过良性根目录占位符 '.' / './'
          if (normalized == '.' || normalized == './') {
            continue;
          }
          if (normalized.isEmpty ||
              normalized.startsWith('/') ||
              normalized.contains(':')) {
            throw BackupException(
              BackupErrorCode.corruptArchive,
              'Unsafe path in archive: ${entry.name}',
            );
          }

          final segments =
              normalized.split('/').where((s) => s.isNotEmpty).toList();
          if (segments.isEmpty) continue;
          if (segments.any((s) => s == '..')) {
            throw BackupException(
              BackupErrorCode.corruptArchive,
              'Unsafe path in archive: ${entry.name}',
            );
          }

          final outPath = p.normalize(p.join(canonicalDest, normalized));
          if (outPath != canonicalDest && !p.isWithin(canonicalDest, outPath)) {
            throw BackupException(
              BackupErrorCode.corruptArchive,
              'Archive entry escapes target directory: ${entry.name}',
            );
          }
          if (outPath == canonicalDest) continue;

          if (entry.isFile) {
            entryCount++;
            if (entryCount > maxEntries) {
              throw BackupException(
                BackupErrorCode.corruptArchive,
                'Archive exceeds maximum entry limit ($maxEntries).',
              );
            }
            if (entry.size < 0 ||
                totalWrittenBytes + entry.size > maxTotalUncompressedBytes) {
              throw BackupException(
                BackupErrorCode.corruptArchive,
                'Archive exceeds maximum uncompressed size limit.',
              );
            }

            final outFile = File(outPath);
            if (!outFile.parent.existsSync()) {
              await outFile.parent.create(recursive: true);
            }
            final outputStream = OutputFileStream(outPath);
            try {
              entry.writeContent(outputStream, freeMemory: true);
            } finally {
              await outputStream.close();
            }

            final written = outFile.existsSync() ? outFile.lengthSync() : 0;
            totalWrittenBytes += written;
            if (totalWrittenBytes > maxTotalUncompressedBytes) {
              try {
                await outFile.delete();
              } catch (_) {}
              throw const BackupException(
                BackupErrorCode.corruptArchive,
                'Archive exceeds maximum uncompressed size limit.',
              );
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
        if (archive != null) {
          await archive.clear();
        }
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
        if (decoded['appId'] is! String ||
            (decoded['appId'] as String).trim().isEmpty ||
            decoded['schemaVersion'] is! num ||
            (decoded['schemaVersion'] as num).toInt() < 1) {
          throw const FormatException(
            'manifest.json is missing valid appId or schemaVersion',
          );
        }
        return (
          manifestMap: decoded,
          sha256Hex: actualSha256,
          sizeBytes: actualSizeBytes,
        );
      } catch (e) {
        throw BackupException(
          BackupErrorCode.corruptArchive,
          'Invalid manifest.json in backup archive: $e',
          cause: e,
        );
      }
    });

    final BackupManifest parsed;
    try {
      parsed = BackupManifest.fromJson(unpackedResult.manifestMap).copyWith(
        sha256: unpackedResult.sha256Hex,
        sizeBytes: unpackedResult.sizeBytes,
      );
    } catch (e) {
      throw BackupException(
        BackupErrorCode.corruptArchive,
        'Malformed manifest.json fields: $e',
        cause: e,
      );
    }

    if (expectedAppId != null &&
        expectedAppId.isNotEmpty &&
        parsed.appId != expectedAppId) {
      throw BackupException(
        BackupErrorCode.corruptArchive,
        'Backup appId "${parsed.appId}" does not match current app "$expectedAppId".',
      );
    }

    if (parsed.schemaVersion > maxSchemaVersion) {
      throw BackupException(
        BackupErrorCode.incompatibleSchema,
        'Backup schema v${parsed.schemaVersion} exceeds supported v$maxSchemaVersion.',
      );
    }

    return parsed;
  }
}
