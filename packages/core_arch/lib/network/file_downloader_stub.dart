/// Web 端占位实现（`FileDownloader` 依赖本地文件系统，仅支持 Native 端）。
class FileDownloader {
  FileDownloader._();

  static Future<Never> downloadFile({
    required String urlPath,
    required String savePath,
    void Function(int received, int total)? onReceiveProgress,
    Object? cancelToken,
    bool deleteOnError = true,
    Duration timeout = const Duration(minutes: 5),
  }) {
    throw UnsupportedError('FileDownloader is only supported on Native platforms.');
  }
}
