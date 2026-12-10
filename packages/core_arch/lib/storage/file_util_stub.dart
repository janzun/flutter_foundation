/// Web 端占位实现（`FileUtil` 依赖本地文件系统，仅支持 Native 端）。
class FileUtil {
  FileUtil._();

  static Never _unsupported() =>
      throw UnsupportedError('FileUtil is only supported on Native platforms.');

  static Future<Never> createDirIfNotExists(String dirPath) async => _unsupported();
  static Future<Never> getDocSubDir(String subDirName) async => _unsupported();
  static Future<Never> getCacheSubDir(String subDirName) async => _unsupported();
  static Future<Never> writeBytes(String filePath, Object bytes, {bool atomic = true}) async => _unsupported();
  static Future<Never> writeString(String filePath, String content, {bool atomic = true}) async => _unsupported();
  static Future<Never> copyFile(String sourcePath, String targetPath) async => _unsupported();
  static Future<String?> readString(String filePath) async => _unsupported();
  static Future<Never> readBytes(String filePath) async => _unsupported();
  static bool exists(String path) => _unsupported();
  static Future<bool> deleteFile(String filePath) async => _unsupported();
  static Future<bool> deleteDir(String dirPath, {bool recursive = true}) async => _unsupported();
  static int getFileSize(String filePath) => _unsupported();
  static Future<String> getAppCacheSizeString() async => _unsupported();
  static Future<bool> clearAppCache() async => _unsupported();
}
