# core_camera

## 1. 介绍
高性能原生相机插件，专为视觉 AI 和极致抓拍体验打造。支持硬件级 **Zero-Shutter-Lag (ZSL) 零快门延迟秒拍**、原生 4:3 传感器满画幅对齐、原子级硬件 AF/AE 联动测光对焦，并内置零拷贝的原生视觉与人脸实时分析管道（Android ML Kit / iOS Vision），后台异步处理不阻塞 UI 渲染，同时支持离线图片/内存数据的人脸静态检测。

## 2. 最新版本 Tag 与支持平台
- **最新 Tag**：`camera@1.1.0`
- **支持平台**：`iOS / Android`（原生相机，不支持 Desktop / Web）

## 3. 接入方式
在项目 `pubspec.yaml` 中通过 Git 形式引入：
```yaml
dependencies:
  core_camera:
    git:
      url: git@github.com:janzun/flutter_foundation.git
      path: packages/core_camera
      ref: camera@1.1.0
```

## 4. 必要配置

### 4.1 iOS 配置 (`ios/Runner/Info.plist`)
需要添加相机使用权限描述：
```xml
<key>NSCameraUsageDescription</key>
<string>需要访问您的相机以进行拍摄与视觉识别</string>
```

### 4.2 Android 配置 (`android/app/src/main/AndroidManifest.xml`)
声明相机硬件与特性权限：
```xml
<uses-permission android:name="android.permission.CAMERA" />
<uses-feature android:name="android.hardware.camera" />
<uses-feature android:name="android.hardware.camera.autofocus" android:required="false" />
```

### 4.3 Android 人脸检测依赖模式与包体优化 (`coreCamera.faceDetection`)
Android 端支持通过 Gradle 属性 `coreCamera.faceDetection` 按需控制 ML Kit 人脸检测依赖的打包方式，默认值为 `bundled`（100% 向后兼容）：

| 模式 | 说明 | 适用场景 | 单架构 (arm64-v8a) 体积影响 |
| :--- | :--- | :--- | ---: |
| `bundled` *(默认)* | 内置 `com.google.mlkit:face-detection`，完全离线可用 | 国内无 GMS 机型 / 默认兼容 | ~11.8 MB |
| `unbundled` | 使用 `play-services-mlkit-face-detection`，由 Google Play 服务按需下发模型 | **Google Play 渠道（强烈推荐）** | **~0.2 MB** |
| `none` | `compileOnly` 仅编译期可见，不打入任何 ML Kit 依赖；运行期自动跳过人脸分析 | 仅复用相机原生能力、不需要人脸检测的项目 | **0 MB** |

#### 接入方式（二选一）
1. **在宿主 `android/gradle.properties` 中固定配置**：
   ```properties
   # 可选值: bundled (默认) | unbundled | none
   coreCamera.faceDetection=unbundled
   ```
2. **在 CI / 打包命令中按渠道动态覆盖**：
   ```bash
   # Google Play 渠道（立减约 11.8 MB）
   flutter build appbundle --release -PcoreCamera.faceDetection=unbundled

   # 纯相机项目（0 字节 ML Kit 依赖）
   flutter build apk --release -PcoreCamera.faceDetection=none
   ```

#### `unbundled` 模式下的 `AndroidManifest.xml` 预下载优化（推荐）
启用 `coreCamera.faceDetection=unbundled` 时，建议在宿主 `android/app/src/main/AndroidManifest.xml` 的 `<application>` 节点内添加以下 `<meta-data>`，通知 Google Play 在安装 App 时自动预下载人脸模型，避免用户首次打开相机时等待模型下载：
```xml
<application ...>
    <!-- 仅在使用 coreCamera.faceDetection=unbundled 时建议添加 -->
    <meta-data
        android:name="com.google.mlkit.vision.DEPENDENCIES"
        android:value="face" />
</application>
```

> **注意**：当配置为 `coreCamera.faceDetection=none` 时，相机预览、拍照、对焦、变焦、闪光灯等原生能力均不受影响；若业务层主动调用 `CoreCamera.detectFacesFromFile` / `detectFacesFromBytes`，将返回错误码 `FACE_DETECTION_DISABLED`，不会触发崩溃。

## 5. 标准使用约束与极简接线范例 (Usage Contract)
```dart
// 仅 iOS / Android：初始化后预览 + 零快门延迟抓拍
final controller = CoreCameraController();
await controller.initialize();
final photo = await controller.takePicture();
```

---

## 6. 完整 API 列表

### 5.1 顶层入口类 `CoreCamera` & 顶层函数
```dart
/// 硬件探测与静态图像人脸检测
abstract final class CoreCamera {
  /// 查询当前设备所有物理摄像头
  static Future<List<CameraDescription>> availableCameras();

  /// 本地文件静态人脸检测（自动按面积从大到小排序）
  static Future<List<DetectedFace>> detectFacesFromFile(String filePath);

  /// 内存图片字节数据静态人脸检测
  static Future<List<DetectedFace>> detectFacesFromBytes(Uint8List bytes);
}

/// 兼容官方接口风格的顶层函数
Future<List<CameraDescription>> availableCameras();
```

### 5.2 相机控制器 `CameraController`
```dart
class CameraController extends ValueNotifier<CameraValue> {
  final CameraDescription description;
  final ResolutionPreset resolutionPreset;
  final CameraAspectRatio aspectRatio;
  final bool enableAudio;
  final AnalyzerMode analyzerMode;
  final bool enableFaceAutoFocus;

  CameraController(
    CameraDescription description, [
    ResolutionPreset resolutionPreset = ResolutionPreset.max,
  ]);

  CameraController.custom(
    CameraDescription description, {
    ResolutionPreset resolutionPreset = ResolutionPreset.max,
    CameraAspectRatio aspectRatio = CameraAspectRatio.ratio4_3,
    bool enableAudio = false,
    AnalyzerMode analyzerMode = AnalyzerMode.faceDetection,
    bool enableFaceAutoFocus = true,
  });

  int get textureId;
  Stream<FaceAnalysisEvent> get faceAnalysisStream;

  Future<void> initialize();
  Future<void> pauseAnalysis();
  Future<void> resumeAnalysis();
  Future<void> setAnalyzerMode(AnalyzerMode mode);
  Future<XFile> takePicture();
  Future<void> setFocusAndExposurePoint(Offset point);
  Future<void> setFocusPoint(Offset? point);
  Future<void> setExposurePoint(Offset? point);
  Future<void> setFlashMode(FlashMode mode);
  Future<void> setFocusMode(FocusMode mode);
  Future<void> setExposureMode(ExposureMode mode);
  Future<void> setZoomLevel(double zoom);
  @override
  Future<void> dispose();
}
```

### 5.3 纹理预览组件 `CameraPreview`
```dart
class CameraPreview extends StatelessWidget {
  final CameraController controller;
  final Widget? child;

  const CameraPreview(
    this.controller, {
    super.key,
    this.child,
  });

  @override
  Widget build(BuildContext context);
}
```

### 5.4 状态快照 `CameraValue`
```dart
class CameraValue {
  final bool isInitialized;
  final bool isTakingPicture;
  final Size? previewSize;
  final FlashMode flashMode;
  final FocusMode focusMode;
  final ExposureMode exposureMode;
  final DeviceOrientation deviceOrientation;
  final CameraDescription description;
  final int textureId;
  final bool handlesCropAndRotation;
  final String? errorDescription;

  double get aspectRatio;
  double get portraitAspectRatio;

  CameraValue copyWith({...});
}
```

### 5.5 类型与枚举
```dart
enum CameraLensDirection { front, back, external }
enum FlashMode { off, auto, always, torch }
enum FocusMode { auto, locked }
enum ExposureMode { auto, locked }
enum ResolutionPreset { low, medium, high, veryHigh, ultraHigh, max }
enum CameraAspectRatio { ratio4_3, ratio16_9 }
enum AnalyzerMode { none, faceDetection }

class CameraDescription {
  final String name;
  final CameraLensDirection lensDirection;
  final int sensorOrientation;
}

class CameraException implements Exception {
  final String code;
  final String? description;
}
```

### 5.6 视觉与人脸事件模型
```dart
class FaceAnalysisEvent {
  final List<DetectedFace> faces;
  final double? ambientLightLux;
  final int sensorWidth;
  final int sensorHeight;
  final int orientation;
  final int timestampMs;

  DetectedFace? get primaryFace;
}

class DetectedFace {
  final Rect boundingBox;
  final Rect normalizedBox;
  final double headEulerAngleX;
  final double headEulerAngleY;
  final double headEulerAngleZ;
  final double? leftEyeOpenProbability;
  final double? rightEyeOpenProbability;
  final double? smilingProbability;
  final int? trackingId;
  final double? eyeY;
  final double? chinY;
  final double? leftEyeX;
  final double? leftEyeY;
  final double? rightEyeX;
  final double? rightEyeY;
}
```
