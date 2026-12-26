import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../engine/camera_controller.dart';
import '../model/camera_types.dart';

/// 1.x 兼容别名
typedef CameraPreview = CoreCameraPreview;

/// 防变形原生高性能相机纹理预览组件 (2.0.0)
///
/// 自动处理：
/// 1. 内置比例约束（4:3 / 16:9 / 1:1 / fullScreen）与 `BoxFit.cover` 等比裁剪，彻底消除画面拉伸变形
/// 2. Android SurfaceTexture 与 Impeller ImageReader 旋转及前置镜像补偿
/// 3. iOS AVFoundation 纹理预览
class CoreCameraPreview extends StatelessWidget {
  final CameraController controller;
  final CameraAspectRatio? aspectRatio;
  final Widget? child;

  const CoreCameraPreview(
    this.controller, {
    super.key,
    this.aspectRatio,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CameraValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        if (!value.isInitialized || value.textureId < 0) {
          return const SizedBox.shrink();
        }

        final targetMode = aspectRatio ?? controller.aspectRatio;
        final double? targetPortraitRatio = targetMode.portraitTargetRatio;

        final Widget previewContent = Stack(
          fit: StackFit.expand,
          children: [
            _buildAntiDistortionTexture(value),
            if (child != null) child!,
          ],
        );

        if (targetPortraitRatio == null) {
          return previewContent;
        }

        return AspectRatio(
          aspectRatio: targetPortraitRatio,
          child: previewContent,
        );
      },
    );
  }

  Widget _buildAntiDistortionTexture(CameraValue value) {
    final Size rawSize = value.previewSize ?? const Size(1440, 1080);
    final double uprightW = rawSize.width > rawSize.height ? rawSize.height : rawSize.width;
    final double uprightH = rawSize.width > rawSize.height ? rawSize.width : rawSize.height;

    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: uprightW,
          height: uprightH,
          child: _buildOrientedTexture(value),
        ),
      ),
    );
  }

  Widget _buildOrientedTexture(CameraValue value) {
    Widget texture = Texture(textureId: value.textureId);

    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        !value.handlesCropAndRotation) {
      final bool isFront = value.description.lensDirection == CameraLensDirection.front;
      if (isFront) {
        texture = Transform.scale(scaleY: -1.0, child: texture);
      }
      final int quarterTurns = (value.description.sensorOrientation ~/ 90) % 4;
      if (quarterTurns != 0) {
        texture = RotatedBox(quarterTurns: quarterTurns, child: texture);
      }
    }

    return texture;
  }
}
