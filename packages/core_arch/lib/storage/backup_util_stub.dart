/// Web 端占位实现（`BackupUtil` 依赖本地文件系统，仅支持 Native 端）。
class BackupUtil {
  BackupUtil._();

  static Future<Never> createBackup({
    required String targetBackupFilePath,
    Object? databaseFile,
    List<Object>? attachmentDirs,
    Map<String, dynamic>? kvData,
    int schemaVersion = 1,
    String? appVersion,
    Map<String, dynamic>? extraMeta,
  }) {
    throw UnsupportedError('BackupUtil is only supported on Native platforms.');
  }

  static Future<Never> extractBackup({
    required Object backupFile,
    required String targetExtractDir,
    int? expectedMaxSchemaVersion,
  }) {
    throw UnsupportedError('BackupUtil is only supported on Native platforms.');
  }
}
