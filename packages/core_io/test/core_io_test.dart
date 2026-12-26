import 'dart:io';
import 'dart:typed_data';
import 'package:core_io/core_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('IOResult Tests', () {
    test('IOResult.success returns correct state and data', () {
      const result = IOResult<String>.success('saved_path.png');
      expect(result.isSuccess, isTrue);
      expect(result.isCancelled, isFalse);
      expect(result.isFailure, isFalse);
      expect(result.data, equals('saved_path.png'));
      expect(result.status, equals(IOStatus.success));
    });

    test('IOResult.cancelled behaves correctly', () {
      const result = IOResult<String>.cancelled();
      expect(result.isSuccess, isFalse);
      expect(result.isCancelled, isTrue);
      expect(result.isFailure, isFalse);
      expect(result.data, isNull);
      expect(result.status, equals(IOStatus.cancelled));
    });

    test('IOResult.failure identifies permission denial correctly', () {
      const result = IOResult<String>.failure(
        errorMessage: 'User denied photo library access',
        errorType: IOErrorType.permissionDenied,
      );
      expect(result.isSuccess, isFalse);
      expect(result.isCancelled, isFalse);
      expect(result.isFailure, isTrue);
      expect(result.isPermissionDenied, isTrue);
      expect(result.errorType, equals(IOErrorType.permissionDenied));
    });
  });

  group('PickedFile Tests', () {
    test('readableSize formats bytes correctly across units', () {
      final fileB = PickedFile(name: 'a.txt', size: 512, extension: 'txt');
      expect(fileB.readableSize, equals('512 B'));

      final fileKB = PickedFile(
        name: 'b.png',
        size: 1536, // 1.5 KB
        extension: 'png',
      );
      expect(fileKB.readableSize, equals('1.5 KB'));

      final fileMB = PickedFile(
        name: 'c.mp4',
        size: 2621440, // 2.5 MB
        extension: 'mp4',
      );
      expect(fileMB.readableSize, equals('2.5 MB'));
    });

    test('readBytes and openRead work seamlessly with memoryBytes', () async {
      final rawData = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
      final picked = PickedFile(
        name: 'memory.bin',
        size: rawData.length,
        extension: 'bin',
        memoryBytes: rawData,
      );

      final bytes = await picked.readBytes();
      expect(bytes, equals(rawData));

      final streamChunks = await picked.openRead().toList();
      expect(streamChunks.length, equals(1));
      expect(streamChunks.first, equals(rawData));

      // Range read & end > length clamping
      final partialChunks = await picked.openRead(2, 5).toList();
      expect(partialChunks.first, equals(Uint8List.fromList([3, 4, 5])));

      final clampedChunks = await picked.openRead(6, 999).toList();
      expect(clampedChunks.first, equals(Uint8List.fromList([7, 8])));

      final emptyChunks = await picked.openRead(100, 200).toList();
      expect(emptyChunks, isEmpty);

      // Native platform with null path is NOT Web
      expect(picked.isWeb, isFalse);
      expect(picked.hasLocalPath, isFalse);
    });

    test('openRead falls back to bytesLoader when streamLoader/path/memoryBytes are absent',
        () async {
      final raw = Uint8List.fromList([9, 8, 7, 6]);
      final picked = PickedFile(
        name: 'lazy.bin',
        size: raw.length,
        extension: 'bin',
        bytesLoader: () async => raw,
      );

      final chunks = await picked.openRead(1, 3).toList();
      expect(chunks.single, equals(Uint8List.fromList([8, 7])));
    });

    test('copyToPath writes file atomically and preserves same-path file', () async {
      final tempDir = await Directory.systemTemp.createTemp('core_io_test_');
      addTearDown(() => tempDir.delete(recursive: true));
      final targetPath = '${tempDir.path}/sub/test_copied.bin';

      final rawData = Uint8List.fromList([10, 20, 30, 40]);
      final picked = PickedFile(
        name: 'source.bin',
        size: rawData.length,
        extension: 'bin',
        memoryBytes: rawData,
      );

      final savedPath = await picked.copyToPath(targetPath);
      expect(savedPath, equals(targetPath));

      final savedFile = File(savedPath);
      expect(await savedFile.exists(), isTrue);
      expect(await savedFile.readAsBytes(), equals(rawData));

      // Same-path copy must not truncate/destroy the file
      final diskPicked = PickedFile(
        name: 'test_copied.bin',
        size: rawData.length,
        extension: 'bin',
        path: targetPath,
      );
      expect(diskPicked.hasLocalPath, isTrue);
      await diskPicked.copyToPath(targetPath);
      expect(await savedFile.readAsBytes(), equals(rawData));
    });
  });

  group('SaveUtil & PickUtil Validation Tests', () {
    test('extractFileName handles mixed Windows and POSIX separators', () {
      expect(SaveUtil.extractFileName(r'C:\Users\Alex\Temp/report.pdf'), 'report.pdf');
      expect(SaveUtil.extractFileName('/var/tmp/backup.bak/'), 'backup.bak');
    });

    test('sanitizeGalleryName strips extension and traversal chars', () {
      expect(SaveUtil.sanitizeGalleryName('poster.png'), 'poster');
      expect(SaveUtil.sanitizeGalleryName('../../evil:name?.jpg'), 'evil_name_');
      expect(SaveUtil.sanitizeGalleryName(null), 'image');
    });

    test('sanitizeAlbumName strips path traversal and invalid chars', () {
      expect(SaveUtil.sanitizeAlbumName('../My:Album'), '__My_Album');
      expect(SaveUtil.sanitizeAlbumName('   '), isNull);
    });

    test('PickUtil rejects limit <= 0 upfront', () async {
      final imgRes = await PickUtil.pickMultipleImages(limit: 0);
      expect(imgRes.isFailure, isTrue);

      final vidRes = await PickUtil.pickMultipleVideos(limit: 0);
      expect(vidRes.isFailure, isTrue);
    });
  });
}
