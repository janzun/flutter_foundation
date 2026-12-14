import 'dart:io';
import 'package:core_backup/core_backup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('StreamArchiveEngine', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('stream_archive_test_');
    });

    tearDown(() async {
      if (tempRoot.existsSync()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('packs directory, computes SHA-256, and unpacks cleanly', () async {
      final stagingDir = Directory(p.join(tempRoot.path, 'staging'));
      await Directory(p.join(stagingDir.path, 'attachments')).create(recursive: true);
      await File(p.join(stagingDir.path, 'db.bin')).writeAsString('ISAR_SNAPSHOT');
      await File(p.join(stagingDir.path, 'attachments', 'photo.dat'))
          .writeAsString('PHOTO_BYTES');

      final zipPath = p.join(tempRoot.path, 'backup.zip');
      final baseManifest = BackupManifest(
        appId: 'test_app',
        schemaVersion: 2,
        appVersion: '1.0.0',
        deviceName: 'TestDevice',
        createdAtMs: 1700000000000,
        sha256: '',
        summary: const {'notes': 42},
      );

      final packed = await StreamArchiveEngine.packDirectory(
        stagingDir: stagingDir,
        targetZipPath: zipPath,
        baseManifest: baseManifest,
      );

      expect(packed.sha256, isNotEmpty);
      expect(packed.sha256.length, 64);
      expect(packed.sizeBytes, greaterThan(0));
      expect(File(zipPath).existsSync(), isTrue);

      final restoreDir = Directory(p.join(tempRoot.path, 'restore'));
      final unpacked = await StreamArchiveEngine.unpackAndVerify(
        zipFile: File(zipPath),
        targetDir: restoreDir,
        maxSchemaVersion: 2,
        expectedSha256: packed.sha256,
      );

      expect(unpacked.appId, 'test_app');
      expect(unpacked.schemaVersion, 2);
      expect(unpacked.summary['notes'], 42);
      expect(
        await File(p.join(restoreDir.path, 'db.bin')).readAsString(),
        'ISAR_SNAPSHOT',
      );
      expect(
        await File(p.join(restoreDir.path, 'attachments', 'photo.dat'))
            .readAsString(),
        'PHOTO_BYTES',
      );
    });

    test('rejects tampered archive when SHA-256 mismatches', () async {
      final stagingDir = Directory(p.join(tempRoot.path, 'staging'));
      await stagingDir.create(recursive: true);
      await File(p.join(stagingDir.path, 'data.txt')).writeAsString('HELLO');

      final zipPath = p.join(tempRoot.path, 'tamper.zip');
      final packed = await StreamArchiveEngine.packDirectory(
        stagingDir: stagingDir,
        targetZipPath: zipPath,
        baseManifest: const BackupManifest(
          appId: 'test_app',
          schemaVersion: 1,
          createdAtMs: 1700000000000,
          sha256: '',
        ),
      );

      // Flip a byte at the end of the zip file.
      final zipFile = File(zipPath);
      final bytes = await zipFile.readAsBytes();
      bytes[bytes.length - 1] = bytes[bytes.length - 1] ^ 0xFF;
      await zipFile.writeAsBytes(bytes, flush: true);

      await expectLater(
        StreamArchiveEngine.unpackAndVerify(
          zipFile: zipFile,
          targetDir: Directory(p.join(tempRoot.path, 'out')),
          maxSchemaVersion: 1,
          expectedSha256: packed.sha256,
        ),
        throwsA(
          isA<BackupException>().having(
            (e) => e.code,
            'code',
            BackupErrorCode.corruptArchive,
          ),
        ),
      );
    });

    test('rejects archive with higher schemaVersion', () async {
      final stagingDir = Directory(p.join(tempRoot.path, 'staging'));
      await stagingDir.create(recursive: true);
      await File(p.join(stagingDir.path, 'data.txt')).writeAsString('V5');

      final zipPath = p.join(tempRoot.path, 'v5.zip');
      final packed = await StreamArchiveEngine.packDirectory(
        stagingDir: stagingDir,
        targetZipPath: zipPath,
        baseManifest: const BackupManifest(
          appId: 'test_app',
          schemaVersion: 5,
          createdAtMs: 1700000000000,
          sha256: '',
        ),
      );

      await expectLater(
        StreamArchiveEngine.unpackAndVerify(
          zipFile: File(zipPath),
          targetDir: Directory(p.join(tempRoot.path, 'out')),
          maxSchemaVersion: 3,
          expectedSha256: packed.sha256,
        ),
        throwsA(
          isA<BackupException>().having(
            (e) => e.code,
            'code',
            BackupErrorCode.incompatibleSchema,
          ),
        ),
      );
    });
  });
}
