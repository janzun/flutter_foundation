import 'dart:ui';

/// 单个条码/二维码检测结果（坐标已对齐正向竖屏坐标系）
class DetectedBarcode {
  /// 原始码值
  final String rawValue;

  /// 可读展示值
  final String? displayValue;

  /// 码制名称（如 "qr", "ean13", "code128"）
  final String format;

  /// 正向竖屏画面中的像素边界框
  final Rect boundingBox;

  /// 归一化边界框 (0.0 ~ 1.0，相对于正向竖屏宽高)
  final Rect normalizedBox;

  /// 四个角点（归一化坐标 0.0 ~ 1.0）
  final List<Offset> normalizedCornerPoints;

  const DetectedBarcode({
    required this.rawValue,
    this.displayValue,
    required this.format,
    required this.boundingBox,
    required this.normalizedBox,
    this.normalizedCornerPoints = const [],
  });

  factory DetectedBarcode.fromMap(
    Map<dynamic, dynamic> map,
    double frameWidth,
    double frameHeight,
  ) {
    final double left = (map['left'] as num?)?.toDouble() ?? 0.0;
    final double top = (map['top'] as num?)?.toDouble() ?? 0.0;
    final double right = (map['right'] as num?)?.toDouble() ?? 0.0;
    final double bottom = (map['bottom'] as num?)?.toDouble() ?? 0.0;
    final rect = Rect.fromLTRB(left, top, right, bottom);

    final normRect = (frameWidth > 0 && frameHeight > 0)
        ? Rect.fromLTWH(
            (left / frameWidth).clamp(0.0, 1.0),
            (top / frameHeight).clamp(0.0, 1.0),
            (rect.width / frameWidth).clamp(0.0, 1.0),
            (rect.height / frameHeight).clamp(0.0, 1.0),
          )
        : Rect.zero;

    final rawCorners = map['corners'] as List<dynamic>? ?? const [];
    final List<Offset> normCorners = [];
    for (final c in rawCorners) {
      if (c is Map<dynamic, dynamic>) {
        final cx = (c['x'] as num?)?.toDouble() ?? 0.0;
        final cy = (c['y'] as num?)?.toDouble() ?? 0.0;
        if (frameWidth > 0 && frameHeight > 0) {
          normCorners.add(Offset(
            (cx / frameWidth).clamp(0.0, 1.0),
            (cy / frameHeight).clamp(0.0, 1.0),
          ));
        }
      }
    }

    return DetectedBarcode(
      rawValue: map['rawValue']?.toString() ?? '',
      displayValue: map['displayValue']?.toString(),
      format: map['format']?.toString() ?? 'unknown',
      boundingBox: rect,
      normalizedBox: normRect,
      normalizedCornerPoints: normCorners,
    );
  }
}

/// 原生零拷贝条码分析帧事件
class BarcodeAnalysisEvent {
  final bool hasBarcode;
  final List<DetectedBarcode> barcodes;
  final double frameWidth;
  final double frameHeight;
  final int timestampMs;

  const BarcodeAnalysisEvent({
    required this.hasBarcode,
    required this.barcodes,
    required this.frameWidth,
    required this.frameHeight,
    this.timestampMs = 0,
  });

  factory BarcodeAnalysisEvent.fromMap(Map<dynamic, dynamic> map) {
    final double frameWidth = (map['frameWidth'] as num?)?.toDouble() ?? 480.0;
    final double frameHeight = (map['frameHeight'] as num?)?.toDouble() ?? 640.0;
    final int timestampMs = (map['timestampMs'] as num?)?.toInt() ?? 0;

    final rawList = map['barcodes'] as List<dynamic>? ?? const [];
    final barcodes = rawList
        .whereType<Map<dynamic, dynamic>>()
        .map((b) => DetectedBarcode.fromMap(b, frameWidth, frameHeight))
        .where((b) => b.rawValue.isNotEmpty)
        .toList();

    return BarcodeAnalysisEvent(
      hasBarcode: barcodes.isNotEmpty,
      barcodes: barcodes,
      frameWidth: frameWidth,
      frameHeight: frameHeight,
      timestampMs: timestampMs,
    );
  }
}
