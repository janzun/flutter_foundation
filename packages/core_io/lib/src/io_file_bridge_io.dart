import 'dart:io';
import 'dart:typed_data';

Future<bool> ioFileExists(String path) => File(path).exists();

Future<Uint8List> ioReadFileBytes(String path) => File(path).readAsBytes();

Stream<Uint8List> ioOpenFileRead(String path, [int? start, int? end]) =>
    File(path).openRead(start, end).map(
          (chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
        );

Future<String> ioCopyOrWriteToPath({
  required String targetFilePath,
  String? sourcePath,
  Future<Uint8List> Function()? readBytesFallback,
}) async {
  final target = File(targetFilePath);
  await target.parent.create(recursive: true);
  if (sourcePath != null) {
    final copied = await File(sourcePath).copy(targetFilePath);
    return copied.path;
  }
  final bytes = await readBytesFallback!();
  final written = await target.writeAsBytes(bytes, flush: true);
  return written.path;
}
