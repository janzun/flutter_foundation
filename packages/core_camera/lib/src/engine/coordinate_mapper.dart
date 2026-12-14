import 'dart:ui';
import 'package:flutter/painting.dart' show BoxFit;

/// 传感器/分析帧归一化坐标 → Flutter 预览视口屏幕坐标映射器
///
/// 职责：
/// 将原生分析器输出的归一化坐标 `[0.0, 1.0]`（基于正向竖屏分析帧）
/// 结合预览画幅的 `BoxFit` 裁剪偏移与前置摄像头水平镜像，精确映射为 Flutter Widget 的屏幕像素坐标。
class CoordinateMapper {
  /// 分析帧的有效正向竖屏尺寸（例如 480x640）
  final Size frameSize;

  /// Flutter 预览视口渲染尺寸（例如 390x844 或 390x520）
  final Size viewportSize;

  /// 预览纹理填充方式（默认 BoxFit.cover）
  final BoxFit fit;

  /// 是否需要水平镜像（前置摄像头预览通常水平镜像，若原生分析坐标未镜像可开启）
  final bool mirrorHorizontally;

  const CoordinateMapper({
    required this.frameSize,
    required this.viewportSize,
    this.fit = BoxFit.cover,
    this.mirrorHorizontally = false,
  });

  /// 将归一化点 `[0.0, 1.0]` 映射为视口内像素坐标 `Offset`
  Offset mapNormalizedPoint(Offset normalizedPoint) {
    if (frameSize.isEmpty || viewportSize.isEmpty) {
      return Offset.zero;
    }

    final double nx = mirrorHorizontally ? (1.0 - normalizedPoint.dx) : normalizedPoint.dx;
    final double ny = normalizedPoint.dy;

    final double frameAspect = frameSize.width / frameSize.height;
    final double viewAspect = viewportSize.width / viewportSize.height;

    double renderedWidth;
    double renderedHeight;

    if (fit == BoxFit.contain) {
      if (frameAspect > viewAspect) {
        renderedWidth = viewportSize.width;
        renderedHeight = viewportSize.width / frameAspect;
      } else {
        renderedHeight = viewportSize.height;
        renderedWidth = viewportSize.height * frameAspect;
      }
    } else {
      // BoxFit.cover（默认）或 fill
      if (fit == BoxFit.fill) {
        renderedWidth = viewportSize.width;
        renderedHeight = viewportSize.height;
      } else if (frameAspect > viewAspect) {
        // 视频比视口更宽，按高度铺满，左右居中裁剪
        renderedHeight = viewportSize.height;
        renderedWidth = viewportSize.height * frameAspect;
      } else {
        // 视频比视口更窄/更高，按宽度铺满，上下居中裁剪
        renderedWidth = viewportSize.width;
        renderedHeight = viewportSize.width / frameAspect;
      }
    }

    final double offsetX = (viewportSize.width - renderedWidth) / 2.0;
    final double offsetY = (viewportSize.height - renderedHeight) / 2.0;

    return Offset(
      offsetX + nx * renderedWidth,
      offsetY + ny * renderedHeight,
    );
  }

  /// 将归一化矩形 `[0.0, 1.0]` 映射为视口内像素矩形 `Rect`
  Rect mapNormalizedRect(Rect normalizedRect) {
    final topLeft = mapNormalizedPoint(normalizedRect.topLeft);
    final bottomRight = mapNormalizedPoint(normalizedRect.bottomRight);
    return Rect.fromPoints(topLeft, bottomRight);
  }

  /// 将视口内点击坐标反向归一化到 `[0.0, 1.0]`（用于对焦/测光点下发）
  Offset unmapViewportPoint(Offset viewportPoint) {
    if (viewportSize.isEmpty) return const Offset(0.5, 0.5);
    final double nx = (viewportPoint.dx / viewportSize.width).clamp(0.0, 1.0);
    final double ny = (viewportPoint.dy / viewportSize.height).clamp(0.0, 1.0);
    return Offset(nx, ny);
  }
}
