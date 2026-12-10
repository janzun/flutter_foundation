/// Web 端占位实现（`PathUtil` 依赖本地沙盒路径，仅支持 Native 端）。
class PathUtil {
  PathUtil._();

  static Never _unsupported() =>
      throw UnsupportedError('PathUtil is only supported on Native platforms.');

  static Future<Never> get appDocumentsDirectory async => _unsupported();
  static Future<Never> get appCacheDirectory async => _unsupported();
  static Future<Never> get temporaryDirectory async => _unsupported();
  static Future<Never> get appSupportDirectory async => _unsupported();
}
