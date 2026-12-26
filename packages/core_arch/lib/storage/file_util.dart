import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import '../extensions/num_extension.dart';
import 'path_util.dart';

/// 工业级跨平台本地文件安全读写与缓存管理工具
class FileUtil {
  FileUtil._();

  static int _tempSeq = 0;

  static String _uniqueTempPath(String basePath, String suffix) {
    return '$basePath.${DateTime.now().microsecondsSinceEpoch}.${_tempSeq++}.$suffix';
  }

  /// 安全将临时文件移动至目标路径（支持跨文件系统 EXDEV 降级，全程不预先删除旧目标文件）
  static Future<File> _moveFileSafely(File tempFile, String targetPath) async {
    final targetFile = File(targetPath);
    await createDirIfNotExists(targetFile.parent.path);
    try {
      return await tempFile.rename(targetPath);
    } on FileSystemException {
      // 跨盘符/跨挂载点 (EXDEV)：先拷贝到目标同目录的唯一临时文件，再同盘原子替换
      final stagedPath = _uniqueTempPath(targetPath, 'stage_tmp');
      final stagedFile = File(stagedPath);
      try {
        await tempFile.copy(stagedPath);
        final result = await stagedFile.rename(targetPath);
        try {
          if (tempFile.existsSync()) await tempFile.delete();
        } catch (_) {}
        return result;
      } catch (_) {
        if (stagedFile.existsSync()) {
          try {
            await stagedFile.delete();
          } catch (_) {}
        }
        rethrow;
      }
    }
  }

  // === 1. 目录创建与安全定位 ===

  /// 检查并递归创建目录（若已存在则直接返回，杜绝抛 PathNotFoundException）
  static Future<Directory> createDirIfNotExists(String dirPath) async {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) {
      return await dir.create(recursive: true);
    }
    return dir;
  }

  /// 便捷获取文档目录下的子文件夹（例如 'images', 'audios', 'pdf'）
  ///
  /// 自动保证该子目录在本地文件系统中物理存在
  static Future<Directory> getDocSubDir(String subDirName) async {
    final docDir = await PathUtil.appDocumentsDirectory;
    final targetPath = '${docDir.path}/$subDirName';
    return await createDirIfNotExists(targetPath);
  }

  /// 便捷获取应用缓存目录下的子文件夹（例如 'temp_crops', 'downloads'）
  ///
  /// 自动保证该子目录在本地文件系统中物理存在
  static Future<Directory> getCacheSubDir(String subDirName) async {
    final cacheDir = await PathUtil.appCacheDirectory;
    final targetPath = '${cacheDir.path}/$subDirName';
    return await createDirIfNotExists(targetPath);
  }

  // === 2. 安全写入操作（支持原子写入防损坏） ===

  /// 安全写入二进制字节流（头像、图片、音频、PDF 等）
  ///
  /// - [filePath]: 目标绝对路径
  /// - [bytes]: 二进制字节数据
  /// - [atomic]: 是否开启原子写入（默认 true）。先写入 .tmp 临时文件，写完后通过原子重命名替换，防止写入中途进程被杀损坏旧文件。
  static Future<File> writeBytes(
    String filePath,
    Uint8List bytes, {
    bool atomic = true,
  }) async {
    final targetFile = File(filePath);
    await createDirIfNotExists(targetFile.parent.path);

    if (!atomic) {
      return await targetFile.writeAsBytes(bytes, flush: true);
    }

    final tempFilePath = _uniqueTempPath(filePath, 'file_tmp');
    final tempFile = File(tempFilePath);

    try {
      await tempFile.writeAsBytes(bytes, flush: true);
      return await tempFile.rename(filePath);
    } catch (e) {
      if (tempFile.existsSync()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// 安全写入文本字符串
  ///
  /// - [filePath]: 目标绝对路径
  /// - [content]: 文本内容
  /// - [atomic]: 是否开启原子写入（默认 true）
  static Future<File> writeString(
    String filePath,
    String content, {
    bool atomic = true,
  }) async {
    final targetFile = File(filePath);
    await createDirIfNotExists(targetFile.parent.path);

    if (!atomic) {
      return await targetFile.writeAsString(content, flush: true);
    }

    final tempFilePath = _uniqueTempPath(filePath, 'file_tmp');
    final tempFile = File(tempFilePath);

    try {
      await tempFile.writeAsString(content, flush: true);
      return await tempFile.rename(filePath);
    } catch (e) {
      if (tempFile.existsSync()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// 安全拷贝文件
  static Future<File> copyFile(String sourcePath, String targetPath) async {
    final source = File(sourcePath);
    if (!source.existsSync()) {
      throw PathNotFoundException(sourcePath, const OSError(), '源文件不存在');
    }
    final target = File(targetPath);
    await createDirIfNotExists(target.parent.path);
    return await source.copy(targetPath);
  }

  // === 3. 极速与安全读取（杜绝因文件不存在而崩溃） ===

  /// 安全读取文本内容（若文件不存在或读取失败返回 null，不抛异常）
  static Future<String?> readString(String filePath) async {
    try {
      final file = File(filePath);
      if (!file.existsSync()) return null;
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  /// 安全读取二进制字节数组（若文件不存在返回 null）
  static Future<Uint8List?> readBytes(String filePath) async {
    try {
      final file = File(filePath);
      if (!file.existsSync()) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  /// 判断文件或目录是否存在
  static bool exists(String path) {
    return File(path).existsSync() || Directory(path).existsSync();
  }

  // === 4. 安全删除与大小统计 ===

  /// 安全删除单个文件（若文件不存在静默返回 true）
  static Future<bool> deleteFile(String filePath) async {
    try {
      final file = File(filePath);
      if (file.existsSync()) {
        await file.delete();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 安全清空/删除目录
  static Future<bool> deleteDir(String dirPath, {bool recursive = true}) async {
    try {
      final dir = Directory(dirPath);
      if (dir.existsSync()) {
        await dir.delete(recursive: recursive);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 获取单个文件的字节大小（若文件不存在返回 0）
  static int getFileSize(String filePath) {
    try {
      final file = File(filePath);
      if (!file.existsSync()) return 0;
      return file.lengthSync();
    } catch (_) {
      return 0;
    }
  }

  /// 递归统计目录占用的真实物理总字节数
  static Future<int> getDirSizeBytes(Directory dir) async {
    if (!dir.existsSync()) return 0;
    var totalSize = 0;
    try {
      final List<FileSystemEntity> entities =
          await dir.list(recursive: true, followLinks: false).toList();
      for (final entity in entities) {
        if (entity is File) {
          totalSize += await entity.length();
        }
      }
    } catch (_) {}
    return totalSize;
  }

  // === 5. 存储统计与一键清理缓存 (出海 App 设置页标配) ===

  /// 统计应用缓存目录占用的总大小，直接输出出海国际化格式（例如 "12.4 MB", "520 KB"）
  static Future<String> getAppCacheSizeString() async {
    final cacheDir = await PathUtil.appCacheDirectory;
    final totalBytes = await getDirSizeBytes(cacheDir);
    return totalBytes.toByteSizeString();
  }

  /// 一键清空应用临时缓存目录下的所有文件（设置页【清除缓存】专用）
  static Future<bool> clearAppCache() async {
    try {
      final cacheDir = await PathUtil.appCacheDirectory;
      if (!cacheDir.existsSync()) return true;

      final List<FileSystemEntity> entities =
          await cacheDir.list(recursive: false).toList();
      for (final entity in entities) {
        if (entity is File) {
          await entity.delete();
        } else if (entity is Directory) {
          await entity.delete(recursive: true);
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  // === 6. 通用 Zip 压缩与解压能力 (基于流式 I/O，杜绝内存 OOM) ===

  /// 将离散文件集合流式打包为单一 .zip 文件
  ///
  /// - [files]: 待打包文件列表
  /// - [targetZipPath]: 生成的目标 .zip 路径
  /// - [pathInZipMap]: 可选的文件在压缩包内部的相对路径映射（如 `{file.path: 'attachments/images/1.jpg'}`）
  static Future<File> zipFiles({
    required List<File> files,
    required String targetZipPath,
    Map<String, String>? pathInZipMap,
  }) async {
    final targetFile = File(targetZipPath);
    await createDirIfNotExists(targetFile.parent.path);

    // 采用独立系统临时文件，写完后安全原子替换（支持跨文件系统降级），防止写入中断损坏
    final tempZipFile = File(
      _uniqueTempPath('${Directory.systemTemp.path}/zip_files', 'zip'),
    );

    final encoder = ZipFileEncoder();
    encoder.create(tempZipFile.path);
    var encoderClosed = false;

    try {
      for (final file in files) {
        if (!file.existsSync()) continue;
        final nameInZip = pathInZipMap?[file.path] ?? file.uri.pathSegments.last;
        await encoder.addFile(file, nameInZip);
      }
      await encoder.close();
      encoderClosed = true;

      return await _moveFileSafely(tempZipFile, targetZipPath);
    } catch (e) {
      if (!encoderClosed) {
        try {
          await encoder.close();
        } catch (_) {}
      }
      if (tempZipFile.existsSync()) {
        try {
          await tempZipFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// 将整个文件夹目录流式递归打包压缩为单一 .zip 文件（不将全量数据读入内存，极低内存峰值）
  static Future<File> zipDirectory({
    required Directory sourceDir,
    required String targetZipPath,
  }) async {
    if (!sourceDir.existsSync()) {
      throw FileSystemException('待压缩的源目录不存在', sourceDir.path);
    }

    final targetFile = File(targetZipPath);
    await createDirIfNotExists(targetFile.parent.path);

    // 若目标 zip 位于待压缩的 sourceDir 内部，为防止将正在写入的临时文件自身编入压缩包造成死循环或冲突，
    // 将临时文件放置在系统临时目录中，写完后再安全原子移动到目标路径
    final tempZipFile = File(
      _uniqueTempPath('${Directory.systemTemp.path}/zip_dir', 'zip'),
    );

    final encoder = ZipFileEncoder();
    encoder.create(tempZipFile.path);
    var encoderClosed = false;

    try {
      final canonicalTarget = targetFile.existsSync()
          ? targetFile.resolveSymbolicLinksSync()
          : targetFile.path;
      await encoder.addDirectory(
        sourceDir,
        includeDirName: false,
        filter: (entity, progress) {
          // 过滤掉目标 zip 文件自身，避免自我嵌套死循环
          final entityPath = entity.path;
          if (entityPath == targetZipPath || entityPath == canonicalTarget) {
            return ZipFileOperation.skip;
          }
          return ZipFileOperation.include;
        },
      );
      await encoder.close();
      encoderClosed = true;

      return await _moveFileSafely(tempZipFile, targetZipPath);
    } catch (e) {
      if (!encoderClosed) {
        try {
          await encoder.close();
        } catch (_) {}
      }
      if (tempZipFile.existsSync()) {
        try {
          await tempZipFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// 解压 .zip 文件到指定目录（流式解压 + 严格 Zip Slip / 软链 / Zip Bomb 防御）
  static Future<Directory> unzipFile({
    required File zipFile,
    required String targetDirPath,
    int maxTotalBytes = 512 * 1024 * 1024,
    int maxFileCount = 10000,
  }) async {
    if (!zipFile.existsSync()) {
      throw FileSystemException('待解压的 Zip 文件不存在', zipFile.path);
    }

    final targetDir = await createDirIfNotExists(targetDirPath);
    final targetCanonical = targetDir.resolveSymbolicLinksSync();
    final targetPrefix = targetCanonical.endsWith(Platform.pathSeparator)
        ? targetCanonical
        : '$targetCanonical${Platform.pathSeparator}';

    final inputStream = InputFileStream(zipFile.path);
    Archive? archive;
    try {
      archive = ZipDecoder().decodeStream(inputStream);

      var fileCount = 0;
      var totalExtractedBytes = 0;

      for (final file in archive) {
        // 严禁解压符号链接，彻底杜绝软链穿透攻击
        if (file.isSymbolicLink) continue;

        final normalized = file.name.replaceAll('\\', '/');
        if (normalized.isEmpty ||
            normalized.startsWith('/') ||
            normalized.contains(':')) {
          continue;
        }

        final segments = normalized.split('/').where((s) => s.isNotEmpty).toList();
        if (segments.isEmpty || segments.any((s) => s == '.' || s == '..')) {
          continue;
        }

        final outPath =
            '$targetCanonical${Platform.pathSeparator}${segments.join(Platform.pathSeparator)}';

        // 校验最深已存在祖先目录的规范化路径，严防前缀绕过与预置软链穿越
        var checkDir = File(outPath).parent;
        while (!checkDir.existsSync()) {
          final parent = checkDir.parent;
          if (parent.path == checkDir.path) break;
          checkDir = parent;
        }
        final ancestorCanonical = checkDir.resolveSymbolicLinksSync();
        if (ancestorCanonical != targetCanonical &&
            !ancestorCanonical.startsWith(targetPrefix)) {
          continue;
        }

        // 校验中间路径组件及目标本身不得为已存在的符号链接
        var currentPath = targetCanonical;
        var hasSymlinkComponent = false;
        for (final seg in segments) {
          currentPath = '$currentPath${Platform.pathSeparator}$seg';
          if (Link(currentPath).existsSync()) {
            hasSymlinkComponent = true;
            break;
          }
        }
        if (hasSymlinkComponent) continue;

        if (file.isFile) {
          fileCount++;
          if (fileCount > maxFileCount) {
            throw FileSystemException(
              'Zip archive exceeds maximum file count ($maxFileCount)',
              zipFile.path,
            );
          }

          if (file.size < 0 || totalExtractedBytes + file.size > maxTotalBytes) {
            throw FileSystemException(
              'Zip archive exceeds maximum uncompressed size ($maxTotalBytes bytes)',
              zipFile.path,
            );
          }

          final outFile = File(outPath);
          await createDirIfNotExists(outFile.parent.path);
          final parentCanonical = outFile.parent.resolveSymbolicLinksSync();
          if (parentCanonical != targetCanonical &&
              !parentCanonical.startsWith(targetPrefix)) {
            continue;
          }

          final output = OutputFileStream(outPath);
          try {
            file.writeContent(output, freeMemory: true);
          } finally {
            await output.close();
          }

          final writtenBytes = outFile.existsSync() ? outFile.lengthSync() : 0;
          totalExtractedBytes += writtenBytes;
          if (totalExtractedBytes > maxTotalBytes) {
            try {
              await outFile.delete();
            } catch (_) {}
            throw FileSystemException(
              'Zip archive exceeds maximum uncompressed size ($maxTotalBytes bytes)',
              zipFile.path,
            );
          }
        } else {
          await createDirIfNotExists(outPath);
        }
      }
    } finally {
      if (archive != null) {
        await archive.clear();
      }
      await inputStream.close();
    }

    return targetDir;
  }
}
