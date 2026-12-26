import 'dart:io';
import 'dart:typed_data';

int _copyTempSeq = 0;

Future<bool> ioFileExists(String path) => File(path).exists();

Future<Uint8List> ioReadFileBytes(String path) => File(path).readAsBytes();

Stream<Uint8List> ioOpenFileRead(String path, [int? start, int? end]) =>
    File(path).openRead(start, end).map(
          (chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
        );

Future<String> ioCopyOrWriteToPath({
  required String targetFilePath,
  String? sourcePath,
  Stream<Uint8List> Function()? streamFallback,
}) async {
  final target = File(targetFilePath);
  await target.parent.create(recursive: true);

  // 同路径保护：避免 File.copy 截断破坏源文件
  if (sourcePath != null && await File(sourcePath).exists()) {
    try {
      final srcCanonical = await File(sourcePath).resolveSymbolicLinks();
      if (await target.exists()) {
        final dstCanonical = await target.resolveSymbolicLinks();
        if (srcCanonical == dstCanonical) {
          return target.path;
        }
      }
    } catch (_) {
      if (sourcePath == targetFilePath) {
        return target.path;
      }
    }
  }

  final tempPath =
      '$targetFilePath.${DateTime.now().microsecondsSinceEpoch}.${_copyTempSeq++}.io_tmp';
  final tempFile = File(tempPath);

  try {
    if (sourcePath != null) {
      await File(sourcePath).copy(tempPath);
    } else if (streamFallback != null) {
      final sink = tempFile.openWrite();
      try {
        await for (final chunk in streamFallback()) {
          sink.add(chunk);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
    } else {
      throw StateError('No source path or stream available to copy.');
    }

    final renamed = await tempFile.rename(targetFilePath);
    return renamed.path;
  } catch (_) {
    if (await tempFile.exists()) {
      try {
        await tempFile.delete();
      } catch (_) {}
    }
    rethrow;
  }
}
