import 'package:flutter/foundation.dart';
import '../src/io_file_bridge.dart';

/// 抹平 6 端物理差异的已选文件实体。
///
/// 核心特性：
/// 1. 屏蔽 Web 端 `path == null` 的空安全陷阱。
/// 2. 原生端（Native）优先保持惰性读取，不将全量字节强行加载入内存，避免大视频和大文件 OOM。
/// 3. 支持小文件快速全量读取 [readBytes]，大文件/分块上传流式读取 [openRead]。
class PickedFile {
  /// 文件名（包含扩展名，如 "avatar.png", "sample.mp4"）。
  final String name;

  /// 文件大小（单位：字节 Bytes）。
  final int size;

  /// 文件扩展名（已转换为小写，且不包含开头的点，如 "png", "mp4", "pdf"）。
  final String extension;

  /// 本地物理绝对路径。
  ///
  /// - 移动端 / 桌面端：有有效绝对路径。
  /// - Web 端：浏览器沙盒安全限制，恒为 null。
  final String? path;

  /// MIME 类型（如 "image/png", "video/mp4"），可能为 null。
  final String? mimeType;

  /// Web 端或内存来源预载的二进制字节（原生端按需惰性读取，此处通常为 null）。
  final Uint8List? _memoryBytes;

  /// 惰性读取字节的回调（若由上层提供）。
  final Future<Uint8List> Function()? _bytesLoader;

  /// 惰性流读取回调。
  final Stream<Uint8List> Function([int? start, int? end])? _streamLoader;

  PickedFile({
    required this.name,
    required this.size,
    required this.extension,
    this.path,
    this.mimeType,
    Uint8List? memoryBytes,
    Future<Uint8List> Function()? bytesLoader,
    Stream<Uint8List> Function([int? start, int? end])? streamLoader,
  })  : _memoryBytes = memoryBytes,
        _bytesLoader = bytesLoader,
        _streamLoader = streamLoader;

  /// 当前是否运行在 Web 平台。
  bool get isWeb => kIsWeb;

  /// 是否具备本地物理文件路径（Android SAF / Web / 内存文件为 false）。
  bool get hasLocalPath => path != null && path!.isNotEmpty;

  /// 人类可读格式的大小字符串（如 "1.2 MB", "450 KB", "32 B"）。
  String get readableSize {
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
    if (size < 1024 * 1024 * 1024) {
      return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(size / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  /// 统一读取全量字节流。
  ///
  /// - Web 端：直接返回内存字节。
  /// - 原生端：按需从物理路径读取。
  Future<Uint8List> readBytes() async {
    if (_memoryBytes != null) return _memoryBytes;
    if (_bytesLoader != null) return await _bytesLoader();
    if (path != null) {
      return await ioReadFileBytes(path!);
    }
    throw StateError('Cannot read bytes: no path or loader available for $name');
  }

  /// 流式按分块读取文件内容（直接返回强类型的 [Uint8List] 分块）。
  ///
  /// 专为大体积视频、音频或备份包设计，防止一次性将几百兆文件读进内存导致 OOM。
  ///
  /// - [start]: 可选起始字节偏移量。
  /// - [end]: 可选结束字节偏移量。
  Stream<Uint8List> openRead([int? start, int? end]) {
    if (_streamLoader != null) {
      return _streamLoader(start, end);
    }
    if (path != null) {
      return ioOpenFileRead(path!, start, end);
    }
    if (_memoryBytes != null) {
      return _sliceMemoryBytes(_memoryBytes, start, end);
    }
    if (_bytesLoader != null) {
      return Stream.fromFuture(_bytesLoader()).asyncExpand(
        (bytes) => _sliceMemoryBytes(bytes, start, end),
      );
    }
    throw StateError('Cannot open stream: no stream source available for $name');
  }

  static Stream<Uint8List> _sliceMemoryBytes(
    Uint8List bytes,
    int? start,
    int? end,
  ) {
    final len = bytes.length;
    final clampedStart = (start ?? 0).clamp(0, len);
    final clampedEnd = (end ?? len).clamp(0, len);
    if (clampedStart >= clampedEnd) {
      return const Stream<Uint8List>.empty();
    }
    if (clampedStart == 0 && clampedEnd == len) {
      return Stream.value(bytes);
    }
    return Stream.value(bytes.sublist(clampedStart, clampedEnd));
  }

  /// 将选取的外部文件拷贝到应用沙盒指定目标路径。
  ///
  /// - 原生端：执行同目录临时文件 + 原子重命名安全拷贝（无本地路径时采用流式分块写入防 OOM）。
  /// - Web 端：不支持写本地路径，将抛出 [UnsupportedError]。
  /// 返回保存后的沙盒绝对路径。
  Future<String> copyToPath(String targetFilePath) {
    return ioCopyOrWriteToPath(
      targetFilePath: targetFilePath,
      sourcePath: path,
      streamFallback: openRead,
    );
  }

  @override
  String toString() =>
      'PickedFile(name: $name, size: $readableSize, extension: $extension, path: $path)';
}
