import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:mime/mime.dart';
import 'models/io_result.dart';
import 'src/io_file_bridge.dart';

/// 系统文件与媒体保存导出工具门面类。
///
/// 核心特性：
/// 1. 媒体存相册：
///    - 移动端（iOS / Android）存入系统原生相册（通过 [Gal] 实现，Android 10+ 存默认相册零权限，iOS 仅 AddOnly 或指定相簿需 ReadWrite 权限）。
///    - 桌面端（macOS / Windows）存入系统 Pictures/Videos 目录；Web 端 [saveImageBytesToGallery] 自动触发浏览器下载。
/// 2. 通用文件导出：
///    - 移动端/桌面端统一拉起系统原生“另存为 / 存储到文件”面板（大文件优先使用 [FilePicker.saveFileFromStream] 流式导出防 OOM）。
///    - Web 端自动触发浏览器原生文件下载。
/// 3. 支持 [Uint8List] 内存字节与沙盒物理路径 [sourceFilePath] 两种输出源。
class SaveUtil {
  SaveUtil._();

  static final RegExp _invalidFileNameChars = RegExp(r'[<>:"/\\|?*\x00-\x1F]');

  // ==========================================================
  // 1. 存入系统相册 (图片 / 视频)
  // ==========================================================

  /// 将内存图片二进制字节存入系统相册（Web 端自动触发浏览器下载）。
  ///
  /// - [bytes]: 图片二进制数据。
  /// - [name]: 建议保存的文件名（如 "poster" 或 "poster.png"；存入原生相册时自动去除扩展名避免双扩展名）。
  /// - [albumName]: 可选。系统相册中的自定义相簿名称。
  static Future<IOResult<void>> saveImageBytesToGallery({
    required Uint8List bytes,
    String? name,
    String? albumName,
  }) async {
    if (kIsWeb) {
      final downloadName = _resolveWebImageFileName(name, bytes);
      final res = await saveBytesAsFile(bytes: bytes, fileName: downloadName);
      if (res.isSuccess) return const IOResult.success(null);
      if (res.isCancelled) return const IOResult.cancelled();
      return IOResult.failure(
        errorMessage: res.errorMessage ?? 'Failed to download image on Web.',
        errorType: res.errorType,
        rawError: res.rawError,
      );
    }

    if (defaultTargetPlatform == TargetPlatform.linux) {
      return const IOResult.failure(
        errorMessage: 'Saving to photo gallery is not supported on Linux.',
        errorType: IOErrorType.unsupported,
      );
    }

    try {
      final safeName = sanitizeGalleryName(name);
      final safeAlbum = sanitizeAlbumName(albumName);

      await Gal.putImageBytes(
        bytes,
        name: safeName,
        album: safeAlbum,
      );
      return const IOResult.success(null);
    } on GalException catch (e) {
      return _handleGalException(e);
    } on MissingPluginException catch (e) {
      return _handleUnsupported(e);
    } on UnsupportedError catch (e) {
      return _handleUnsupported(e);
    } on PlatformException catch (e) {
      return _handlePlatformException(e);
    } catch (e) {
      return IOResult.failure(
        errorMessage: 'Failed to save image bytes to gallery: $e',
        rawError: e,
      );
    }
  }

  /// 将本地已有图片文件存入系统相册（仅支持原生端 Android/iOS/macOS/Windows）。
  ///
  /// - [filePath]: 本地图片文件的绝对路径。
  /// - [albumName]: 可选相簿名称。
  static Future<IOResult<void>> saveImageFileToGallery({
    required String filePath,
    String? albumName,
  }) async {
    if (kIsWeb || defaultTargetPlatform == TargetPlatform.linux) {
      return const IOResult.failure(
        errorMessage: 'Saving local image file to gallery is not supported on this platform.',
        errorType: IOErrorType.unsupported,
      );
    }

    try {
      if (!await ioFileExists(filePath)) {
        return IOResult.failure(
          errorMessage: 'Source image file does not exist: $filePath',
          errorType: IOErrorType.fileNotFound,
        );
      }

      await Gal.putImage(
        filePath,
        album: sanitizeAlbumName(albumName),
      );
      return const IOResult.success(null);
    } on GalException catch (e) {
      return _handleGalException(e);
    } on MissingPluginException catch (e) {
      return _handleUnsupported(e);
    } on UnsupportedError catch (e) {
      return _handleUnsupported(e);
    } on PlatformException catch (e) {
      return _handlePlatformException(e);
    } catch (e) {
      return IOResult.failure(
        errorMessage: 'Failed to save image file to gallery: $e',
        rawError: e,
      );
    }
  }

  /// 将本地已有视频文件存入系统相册（仅支持原生端 Android/iOS/macOS/Windows）。
  ///
  /// - [filePath]: 本地视频文件的绝对路径。
  /// - [albumName]: 可选相簿名称。
  static Future<IOResult<void>> saveVideoFileToGallery({
    required String filePath,
    String? albumName,
  }) async {
    if (kIsWeb || defaultTargetPlatform == TargetPlatform.linux) {
      return const IOResult.failure(
        errorMessage: 'Saving local video file to gallery is not supported on this platform.',
        errorType: IOErrorType.unsupported,
      );
    }

    try {
      if (!await ioFileExists(filePath)) {
        return IOResult.failure(
          errorMessage: 'Source video file does not exist: $filePath',
          errorType: IOErrorType.fileNotFound,
        );
      }

      await Gal.putVideo(
        filePath,
        album: sanitizeAlbumName(albumName),
      );
      return const IOResult.success(null);
    } on GalException catch (e) {
      return _handleGalException(e);
    } on MissingPluginException catch (e) {
      return _handleUnsupported(e);
    } on UnsupportedError catch (e) {
      return _handleUnsupported(e);
    } on PlatformException catch (e) {
      return _handlePlatformException(e);
    } catch (e) {
      return IOResult.failure(
        errorMessage: 'Failed to save video to gallery: $e',
        rawError: e,
      );
    }
  }

  // ==========================================================
  // 2. 导出通用文件 / 音频 (另存为交互面板 / Web 下载)
  // ==========================================================

  /// 将内存字节另存为外部文件（如生成的 PDF、Excel、音频、文本数据）。
  ///
  /// - 移动端（iOS / Android）：唤起系统原生文件保存面板（iOS 存到“文件”App，Android 调起 SAF 另存为）。
  /// - 桌面端（macOS / Windows / Linux）：弹出原生另存为对话框，由用户选择保存目录。
  /// - Web 端：自动触发浏览器下载该文件，并返回实际下载文件名。
  ///
  /// 返回：最终保存的目标路径（Web 端返回文件名）；若用户主动取消另存为弹窗则返回 [IOStatus.cancelled]。
  static Future<IOResult<String>> saveBytesAsFile({
    required Uint8List bytes,
    required String fileName,
  }) async {
    try {
      final safeFileName = sanitizeFileName(fileName, fallback: 'file.bin');
      final mimeType =
          lookupMimeType(safeFileName, headerBytes: bytes) ??
          'application/octet-stream';

      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Save File',
        fileName: safeFileName,
        bytes: bytes,
        mimeType: mimeType,
      );

      if (savedUri == null) {
        // FilePickerWeb 在触发 <a download> 浏览器下载后固定返回 null，不代表用户取消
        if (kIsWeb) {
          return IOResult.success(safeFileName);
        }
        return const IOResult.cancelled();
      }

      final savedPath = savedUri.scheme == 'file'
          ? savedUri.toFilePath()
          : savedUri.toString();
      if (savedPath.isEmpty) {
        return kIsWeb
            ? IOResult.success(safeFileName)
            : const IOResult.cancelled();
      }

      return IOResult.success(savedPath);
    } on PlatformException catch (e) {
      return _handlePlatformException(e);
    } on MissingPluginException catch (e) {
      return _handleUnsupported(e);
    } on UnsupportedError catch (e) {
      return _handleUnsupported(e);
    } catch (e) {
      return IOResult.failure(
        errorMessage: 'Failed to save bytes as file: $e',
        rawError: e,
      );
    }
  }

  /// 将沙盒内已有的物理文件另存到外部（如生成的 .bak 备份包、导出的报表文件）。
  ///
  /// - [sourceFilePath]: 沙盒内待保存源文件的绝对路径。
  /// - [fileName]: 可选预填文件名。若不填，默认自动截取 [sourceFilePath] 的文件名。
  ///
  /// 优先采用 [FilePicker.saveFileFromStream] 流式导出避免大文件 OOM。
  /// 返回：最终保存的目标路径；若用户主动取消另存为则返回 [IOStatus.cancelled]。
  static Future<IOResult<String>> saveFile({
    required String sourceFilePath,
    String? fileName,
  }) async {
    if (kIsWeb) {
      return const IOResult.failure(
        errorMessage: 'Saving a local file path is not supported on Web. Use saveBytesAsFile instead.',
        errorType: IOErrorType.unsupported,
      );
    }

    try {
      if (!await ioFileExists(sourceFilePath)) {
        return IOResult.failure(
          errorMessage: 'Source file does not exist: $sourceFilePath',
          errorType: IOErrorType.fileNotFound,
        );
      }

      final rawName = fileName ?? extractFileName(sourceFilePath);
      final resolvedName = sanitizeFileName(rawName, fallback: 'file.bin');
      final mimeType = lookupMimeType(resolvedName) ?? 'application/octet-stream';

      final Uri? savedUri;
      if (FilePicker.supportsSaveFileFromStream) {
        savedUri = await FilePicker.saveFileFromStream(
          dialogTitle: 'Save File',
          fileName: resolvedName,
          data: ioOpenFileRead(sourceFilePath),
          mimeType: mimeType,
        );
      } else {
        final bytes = await ioReadFileBytes(sourceFilePath);
        savedUri = await FilePicker.saveFile(
          dialogTitle: 'Save File',
          fileName: resolvedName,
          bytes: bytes,
          mimeType: mimeType,
        );
      }

      if (savedUri == null) {
        return const IOResult.cancelled();
      }

      final savedPath = savedUri.scheme == 'file'
          ? savedUri.toFilePath()
          : savedUri.toString();
      if (savedPath.isEmpty) {
        return const IOResult.cancelled();
      }

      return IOResult.success(savedPath);
    } on PlatformException catch (e) {
      return _handlePlatformException(e);
    } on MissingPluginException catch (e) {
      return _handleUnsupported(e);
    } on UnsupportedError catch (e) {
      return _handleUnsupported(e);
    } catch (e) {
      return IOResult.failure(
        errorMessage: 'Failed to save file: $e',
        rawError: e,
      );
    }
  }

  // ==========================================================
  // 辅助与清洗工具
  // ==========================================================

  /// 从路径中安全提取文件名（兼容混合 `/` 与 `\` 分隔符路径）
  @visibleForTesting
  static String extractFileName(String filePath) {
    var trimmed = filePath.trim();
    while (trimmed.endsWith('/') || trimmed.endsWith('\\')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    final lastSlash = math.max(
      trimmed.lastIndexOf('/'),
      trimmed.lastIndexOf('\\'),
    );
    if (lastSlash != -1 && lastSlash < trimmed.length - 1) {
      return trimmed.substring(lastSlash + 1);
    }
    return trimmed;
  }

  /// 清洗跨平台文件名（移除路径穿越片段与 Windows/POSIX 非法字符）
  @visibleForTesting
  static String sanitizeFileName(String rawName, {String fallback = 'file'}) {
    var cleaned = extractFileName(rawName)
        .replaceAll('..', '_')
        .replaceAll(_invalidFileNameChars, '_')
        .trim();
    while (cleaned.startsWith('.')) {
      cleaned = cleaned.substring(1).trim();
    }
    if (cleaned.isEmpty) return fallback;
    return cleaned;
  }

  /// 清洗 `Gal.putImageBytes` 所需的无扩展名名称（避免 `poster.png.png` 与路径穿越）
  @visibleForTesting
  static String sanitizeGalleryName(String? rawName) {
    if (rawName == null || rawName.trim().isEmpty) return 'image';
    var cleaned = sanitizeFileName(rawName, fallback: 'image');
    final dotIndex = cleaned.lastIndexOf('.');
    if (dotIndex > 0) {
      cleaned = cleaned.substring(0, dotIndex).trim();
    }
    return cleaned.isEmpty ? 'image' : cleaned;
  }

  /// 清洗相簿名（防 `../` 路径穿越及非法字符）
  @visibleForTesting
  static String? sanitizeAlbumName(String? albumName) {
    if (albumName == null) return null;
    final cleaned = albumName
        .replaceAll('..', '_')
        .replaceAll(_invalidFileNameChars, '_')
        .trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  static String _resolveWebImageFileName(String? name, Uint8List bytes) {
    final base = sanitizeFileName(name ?? 'image', fallback: 'image');
    final dotIndex = base.lastIndexOf('.');
    if (dotIndex > 0 && dotIndex < base.length - 1) {
      return base;
    }
    final mime = lookupMimeType('', headerBytes: bytes);
    final ext = switch (mime) {
      'image/jpeg' => 'jpg',
      'image/png' => 'png',
      'image/webp' => 'webp',
      'image/gif' => 'gif',
      'image/heic' => 'heic',
      _ => 'png',
    };
    return '$base.$ext';
  }

  static IOResult<T> _handleUnsupported<T>(Object e) {
    return IOResult.failure(
      errorMessage: 'Operation not supported on this platform: $e',
      errorType: IOErrorType.unsupported,
      rawError: e,
    );
  }

  static IOResult<T> _handlePlatformException<T>(PlatformException e) {
    final code = e.code.toLowerCase();
    final msg = (e.message ?? '').toLowerCase();

    if (code.contains('permission') ||
        code.contains('access') ||
        msg.contains('permission') ||
        msg.contains('access_denied')) {
      return IOResult.failure(
        errorMessage: 'Permission denied: ${e.message ?? e.code}',
        errorType: IOErrorType.permissionDenied,
        rawError: e,
      );
    }

    return IOResult.failure(
      errorMessage: 'System error: ${e.message ?? e.code}',
      errorType: IOErrorType.unknown,
      rawError: e,
    );
  }

  static IOResult<T> _handleGalException<T>(GalException e) {
    if (e.type == GalExceptionType.permissionDenied) {
      return IOResult.failure(
        errorMessage: 'Photo gallery access was denied by user.',
        errorType: IOErrorType.permissionDenied,
        rawError: e,
      );
    }
    if (e.type == GalExceptionType.notEnoughSpace) {
      return IOResult.failure(
        errorMessage: 'Not enough storage space to save media.',
        errorType: IOErrorType.unknown,
        rawError: e,
      );
    }
    return IOResult.failure(
      errorMessage: 'Gallery save failed: ${e.type.message}',
      errorType: IOErrorType.unknown,
      rawError: e,
    );
  }
}
