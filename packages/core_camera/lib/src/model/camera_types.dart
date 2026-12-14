import 'dart:typed_data';
import 'package:cross_file/cross_file.dart' show XFile;

export 'package:cross_file/cross_file.dart' show XFile;

/// 摄像头朝向
enum CameraLensDirection {
  front,
  back,
  external;

  static CameraLensDirection fromString(String? value) {
    switch (value) {
      case 'front':
        return CameraLensDirection.front;
      case 'back':
        return CameraLensDirection.back;
      default:
        return CameraLensDirection.external;
    }
  }
}

/// 闪光灯模式
enum FlashMode {
  off,
  auto,
  always,
  torch,
}

/// 对焦模式
enum FocusMode {
  auto,
  locked,
}

/// 曝光模式
enum ExposureMode {
  auto,
  locked,
}

/// 分辨率预设
enum ResolutionPreset {
  low,
  medium,
  high,
  veryHigh,
  ultraHigh,
  max,
}

/// 传感器画幅与预览比例预设
enum CameraAspectRatio {
  /// 4:3 画幅（竖屏 3:4），匹配手机 CMOS 传感器原生物理比例，100% 像素利用率
  ratio4_3,

  /// 16:9 宽屏画幅（竖屏 9:16）
  ratio16_9,

  /// 1:1 正方形画幅（底层 4:3 采集 + 预览/落盘居中裁剪，所见即所得）
  ratio1_1,

  /// 全屏自适应填充（底层 4:3 采集 + BoxFit.cover 等比铺满，无拉伸变形）
  fullScreen;

  String get wireValue {
    switch (this) {
      case CameraAspectRatio.ratio4_3:
        return '4:3';
      case CameraAspectRatio.ratio16_9:
        return '16:9';
      case CameraAspectRatio.ratio1_1:
        return '1:1';
      case CameraAspectRatio.fullScreen:
        return 'fullScreen';
    }
  }

  /// 竖屏目标宽高比；fullScreen 返回 null 表示由容器尺寸决定
  double? get portraitTargetRatio {
    switch (this) {
      case CameraAspectRatio.ratio4_3:
        return 3.0 / 4.0;
      case CameraAspectRatio.ratio16_9:
        return 9.0 / 16.0;
      case CameraAspectRatio.ratio1_1:
        return 1.0;
      case CameraAspectRatio.fullScreen:
        return null;
    }
  }
}

/// 可插拔原生零拷贝视觉分析器类型（支持多选动态开关）
enum AnalyzerType {
  /// 原生零拷贝人脸与环境光分析（Android ML Kit / iOS Vision）
  faceDetection,

  /// 原生零拷贝连续多码扫描（Android ML Kit / iOS Vision）
  barcodeScanning,
}

/// 兼容 1.x 的单分析器模式枚举
enum AnalyzerMode {
  none,
  faceDetection,
}

/// 相机权限状态
enum CameraPermissionStatus {
  granted,
  denied,
  permanentlyDenied;

  static CameraPermissionStatus fromString(String? value) {
    switch (value) {
      case 'granted':
        return CameraPermissionStatus.granted;
      case 'permanentlyDenied':
        return CameraPermissionStatus.permanentlyDenied;
      default:
        return CameraPermissionStatus.denied;
    }
  }
}

/// 抓拍轨道
enum CaptureTrack {
  /// 轨道 A：预览流瞬时抽帧（~15-30ms 零阻塞连拍）
  burstPreviewFrame,

  /// 轨道 B：硬件 ZSL 全分辨率静态拍照（证件照/高精细节）
  highResZsl,
}

/// 导出图片格式
enum CaptureOutputFormat {
  jpeg,
  webp,
}

/// 水印对齐锚点
enum WatermarkAlignment {
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  center,
}

/// 自定义图片水印配置（合成在原生后台 IO 线程完成，零 Dart 主线程开销）
class WatermarkConfig {
  /// 固定水印本地图片路径（支持原生弱引用内存缓存复用）
  final String? imagePath;

  /// 动态水印 PNG 字节（如 App 端 dart:ui 生成的时间戳+GPS 透明贴图）
  final Uint8List? imageBytes;

  /// 对齐锚点
  final WatermarkAlignment alignment;

  /// 水印宽度占成图宽度的比例（0.05 ~ 0.95），保证不同分辨率下视觉大小一致
  final double widthFraction;

  /// 距离边缘的归一化边距比例（相对于成图短边，默认 0.03）
  final double marginFraction;

  /// 水印透明度（0.0 ~ 1.0）
  final double opacity;

  /// 是否同步合成到缩略图
  final bool applyToThumbnail;

  const WatermarkConfig({
    this.imagePath,
    this.imageBytes,
    this.alignment = WatermarkAlignment.bottomRight,
    this.widthFraction = 0.25,
    this.marginFraction = 0.03,
    this.opacity = 1.0,
    this.applyToThumbnail = false,
  }) : assert(
          imagePath != null || imageBytes != null,
          'Either imagePath or imageBytes must be provided for WatermarkConfig',
        );

  Map<String, dynamic> toMap() => {
        if (imagePath != null) 'imagePath': imagePath,
        if (imageBytes != null) 'imageBytes': imageBytes,
        'alignment': alignment.name,
        'widthFraction': widthFraction.clamp(0.05, 0.95),
        'marginFraction': marginFraction.clamp(0.0, 0.25),
        'opacity': opacity.clamp(0.0, 1.0),
        'applyToThumbnail': applyToThumbnail,
      };
}

/// 原生后台媒体加工管线配置
class CaptureProcessOptions {
  /// 主图最大长边像素（null 表示保留原始分辨率）
  final int? archiveMaxSide;

  /// 缩略图最大长边像素（null 表示不生成缩略图）
  final int? thumbnailMaxSide;

  /// 编码质量 (1 ~ 100)
  final int quality;

  /// 输出格式（iOS 端 WebP 自动回退 JPEG）
  final CaptureOutputFormat format;

  /// 是否按当前预览比例（如 1:1）居中裁剪
  final bool cropToAspectRatio;

  /// 可选自定义图片水印
  final WatermarkConfig? watermark;

  const CaptureProcessOptions({
    this.archiveMaxSide,
    this.thumbnailMaxSide,
    this.quality = 92,
    this.format = CaptureOutputFormat.jpeg,
    this.cropToAspectRatio = true,
    this.watermark,
  });

  /// 极速连拍归档预设（1200px 主图 + 400px 缩略图）
  const CaptureProcessOptions.burstArchive({
    this.archiveMaxSide = 1200,
    this.thumbnailMaxSide = 400,
    this.quality = 88,
    this.format = CaptureOutputFormat.jpeg,
    this.cropToAspectRatio = true,
    this.watermark,
  });

  /// 原图高精预设（保留全传感器分辨率）
  const CaptureProcessOptions.fullResolution({
    this.quality = 98,
    this.format = CaptureOutputFormat.jpeg,
    this.cropToAspectRatio = true,
    this.watermark,
  })  : archiveMaxSide = null,
        thumbnailMaxSide = null;

  Map<String, dynamic> toMap() => {
        if (archiveMaxSide != null) 'archiveMaxSide': archiveMaxSide,
        if (thumbnailMaxSide != null) 'thumbnailMaxSide': thumbnailMaxSide,
        'quality': quality.clamp(1, 100),
        'format': format.name,
        'cropToAspectRatio': cropToAspectRatio,
        if (watermark != null) 'watermark': watermark!.toMap(),
      };
}

/// 抓拍与原生后台处理结果
class CaptureResult {
  /// 主图沙盒路径
  final String mainPath;

  /// 缩略图沙盒路径（若配置了 thumbnailMaxSide）
  final String? thumbnailPath;

  /// 主图宽度（像素）
  final int? width;

  /// 主图高度（像素）
  final int? height;

  const CaptureResult({
    required this.mainPath,
    this.thumbnailPath,
    this.width,
    this.height,
  });

  XFile get mainFile => XFile(mainPath);
  XFile? get thumbnailFile => thumbnailPath != null ? XFile(thumbnailPath!) : null;

  factory CaptureResult.fromMap(Map<dynamic, dynamic> map) {
    return CaptureResult(
      mainPath: map['mainPath']?.toString() ?? '',
      thumbnailPath: map['thumbnailPath']?.toString(),
      width: (map['width'] as num?)?.toInt(),
      height: (map['height'] as num?)?.toInt(),
    );
  }
}

/// 硬件能力快照
class CameraCapabilities {
  final double minZoom;
  final double maxZoom;
  final double minExposureOffset;
  final double maxExposureOffset;
  final double exposureStep;
  final bool hasFlash;
  final bool hasTorch;
  final bool isZslSupported;
  final Set<AnalyzerType> supportedAnalyzers;

  const CameraCapabilities({
    this.minZoom = 1.0,
    this.maxZoom = 1.0,
    this.minExposureOffset = 0.0,
    this.maxExposureOffset = 0.0,
    this.exposureStep = 0.1,
    this.hasFlash = false,
    this.hasTorch = false,
    this.isZslSupported = false,
    this.supportedAnalyzers = const {},
  });

  factory CameraCapabilities.fromMap(Map<dynamic, dynamic> map) {
    final rawAnalyzers = map['supportedAnalyzers'] as List<dynamic>? ?? const [];
    final Set<AnalyzerType> analyzers = {};
    for (final item in rawAnalyzers) {
      final name = item?.toString();
      for (final type in AnalyzerType.values) {
        if (type.name == name) {
          analyzers.add(type);
        }
      }
    }

    return CameraCapabilities(
      minZoom: (map['minZoom'] as num?)?.toDouble() ?? 1.0,
      maxZoom: (map['maxZoom'] as num?)?.toDouble() ?? 1.0,
      minExposureOffset: (map['minExposureOffset'] as num?)?.toDouble() ?? 0.0,
      maxExposureOffset: (map['maxExposureOffset'] as num?)?.toDouble() ?? 0.0,
      exposureStep: (map['exposureStep'] as num?)?.toDouble() ?? 0.1,
      hasFlash: map['hasFlash'] as bool? ?? false,
      hasTorch: map['hasTorch'] as bool? ?? false,
      isZslSupported: map['isZslSupported'] as bool? ?? false,
      supportedAnalyzers: analyzers,
    );
  }
}

/// 物理摄像头硬件描述信息
class CameraDescription {
  /// 摄像头系统唯一标识（如 "0", "1"）
  final String name;

  /// 镜头朝向（前置 / 后置 / 外接）
  final CameraLensDirection lensDirection;

  /// 传感器物理安装旋转角度（0, 90, 180, 270）
  final int sensorOrientation;

  /// 镜头焦段描述（如 "wide", "ultraWide", "telephoto"）
  final String? lensType;

  const CameraDescription({
    required this.name,
    required this.lensDirection,
    required this.sensorOrientation,
    this.lensType,
  });

  factory CameraDescription.fromMap(Map<dynamic, dynamic> map) {
    return CameraDescription(
      name: map['name']?.toString() ?? '0',
      lensDirection: CameraLensDirection.fromString(map['lensDirection']?.toString()),
      sensorOrientation: (map['sensorOrientation'] as num?)?.toInt() ?? 90,
      lensType: map['lensType']?.toString(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CameraDescription &&
          runtimeType == other.runtimeType &&
          name == other.name &&
          lensDirection == other.lensDirection &&
          sensorOrientation == other.sensorOrientation &&
          lensType == other.lensType;

  @override
  int get hashCode => Object.hash(name, lensDirection, sensorOrientation, lensType);

  @override
  String toString() =>
      'CameraDescription(name: $name, lensDirection: $lensDirection, sensorOrientation: $sensorOrientation, lensType: $lensType)';
}

/// 相机异常封装
class CameraException implements Exception {
  final String code;
  final String? description;

  const CameraException(this.code, [this.description]);

  @override
  String toString() => 'CameraException($code, $description)';
}
