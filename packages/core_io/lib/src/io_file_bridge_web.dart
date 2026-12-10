import 'dart:typed_data';

Future<bool> ioFileExists(String path) async => false;

Future<Uint8List> ioReadFileBytes(String path) =>
    throw UnsupportedError('Direct local file reading is not supported on Web.');

Stream<Uint8List> ioOpenFileRead(String path, [int? start, int? end]) =>
    throw UnsupportedError('Direct local file streaming is not supported on Web.');

Future<String> ioCopyOrWriteToPath({
  required String targetFilePath,
  String? sourcePath,
  Future<Uint8List> Function()? readBytesFallback,
}) =>
    throw UnsupportedError('copyToPath is not supported on Web.');
