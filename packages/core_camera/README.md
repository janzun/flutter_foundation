# core_camera (v2.1.1)

## 1. 介绍
高性能跨端原生相机底座（Android CameraX + iOS AVFoundation），专为**极致抓拍体验、零发热实时视觉分析与全业务相机复用**打造。

核心特性：
- **单会话全局互斥锁 (`CameraSessionGuard`)**：串行化会话初始化与销毁，彻底消灭跨页黑屏与双会话崩溃；支持 `pausePreview()` / `resumePreview()` 两级休眠。
- **双轨抓拍流水线**：
  - **轨道 A (`captureBurstFrame`)**：预览流瞬时抽帧，**~15–30ms** 零阻塞连拍。
  - **轨道 B (`captureHighResZsl`)**：硬件级 **Zero-Shutter-Lag (ZSL)** 全分辨率高清拍照。
- **原生后台媒体加工 (`CaptureProcessOptions` / `WatermarkConfig`)**：方向物理矫正、画幅裁剪（含 `1:1`）、双尺寸并发输出（主图 + 缩略图）、**自定义图片水印合成**全部在原生 IO 线程完成，Dart 层零大内存拷贝。
- **防变形预览与可覆盖通用外壳 (`CoreCameraPreview` / `CoreCameraViewport`)**：内置 `4:3`、`16:9`、`1:1`、`fullScreen` 比例与 `BoxFit.cover` 等比自适应；默认对焦框、曝光滑块、双指对数变焦、快门闪光全部支持通过 Builder 覆盖，业务 UI 通过 `overlayBuilder` 外部自定义。
- **插拔式零拷贝原生分析总线**：支持 `FaceAnalyzer`（人脸与环境光）与 `BarcodeAnalyzer`（连续多码扫描）动态多选开关；Android 端通过 Gradle 属性按需编译隔离（关闭时 **0 字节**依赖），iOS 端基于系统 `Vision.framework` 天然 **0 字节**包体增量。

## 2. 版本与支持平台
- **版本**：`2.1.1`（推荐 Tag：`camera@2.1.1`，兼容 1.x 基础构造与 `takePicture`）
- **支持平台**：`iOS 13.0+ / Android minSdk 23+`（原生相机，不支持 Desktop / Web）

## 3. 接入方式
在项目 `pubspec.yaml` 中通过 Git 形式引入：
```yaml
dependencies:
  core_camera:
    git:
      url: git@github.com:janzun/flutter_foundation.git
      path: packages/core_camera
      ref: camera@2.1.1
```

## 4. 必要配置

### 4.1 iOS 配置 (`ios/Runner/Info.plist`)
```xml
<key>NSCameraUsageDescription</key>
<string>需要访问您的相机以进行拍摄与视觉识别</string>
```

### 4.2 Android 配置 (`android/app/src/main/AndroidManifest.xml`)
```xml
<uses-permission android:name="android.permission.CAMERA" />
<uses-feature android:name="android.hardware.camera" />
<uses-feature android:name="android.hardware.camera.autofocus" android:required="false" />
```

### 4.3 Android 分析器按需编译与 0 字节包体裁剪 (`gradle.properties`)
`core_camera` 支持通过宿主 `android/gradle.properties` 或 CI 构建参数独立控制各个 ML Kit 分析器的打包方式，**关闭时采用 `compileOnly`，0 字节打入 APK/AAB**：

| Gradle 属性 | 可选值 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- |
| `coreCamera.faceDetection` | `bundled` \| `unbundled` \| `none` | `bundled` | 人脸与关键点检测 |
| `coreCamera.barcodeScanning` | `none` \| `bundled` \| `unbundled` | `none` | 连续多码/二维码扫描 |

- `bundled`：内置离线模型，国内无 GMS 机型可用（人脸 ~11.8MB，扫码 ~2.4MB）。
- `unbundled`：Google Play 服务按需下发模型（仅 ~0.2MB，推荐出海/GP 渠道）。
- `none`：**0 字节依赖**，运行期调用对应能力自动安全跳过或返回 `*_DISABLED`。

#### 配置示例 (`android/gradle.properties`)
```properties
# 示例 1：纯相机 / 巡检拍照 App（零 ML 体积）
coreCamera.faceDetection=none
coreCamera.barcodeScanning=none

# 示例 2：扫码 + 盘点 App（Google Play 渠道）
coreCamera.faceDetection=none
coreCamera.barcodeScanning=unbundled
```

若任一能力使用了 `unbundled` 模式，建议在 `AndroidManifest.xml` 的 `<application>` 内添加预下载声明：
```xml
<meta-data
    android:name="com.google.mlkit.vision.DEPENDENCIES"
    android:value="face,barcode" />
```

---

## 5. 快速上手范例

### 5.1 权限检查与控制器初始化
```dart
// 1. 权限状态机
var status = await CoreCamera.checkPermission();
if (status != CameraPermissionStatus.granted) {
  status = await CoreCamera.requestPermission();
  if (status == CameraPermissionStatus.permanentlyDenied) {
    await CoreCamera.openAppSettings();
    return;
  }
}

// 2. 选择摄像头并初始化 (2.0 推荐构造函数)
final cameras = await CoreCamera.availableCameras();
final backCam = cameras.firstWhere((c) => c.lensDirection == CameraLensDirection.back);

final controller = CameraController.v2(
  backCam,
  aspectRatio: CameraAspectRatio.ratio4_3,
  analyzers: {AnalyzerType.barcodeScanning}, // 按需开启分析器
  enableBurstCapture: true,
);
await controller.initialize();
```

### 5.2 取景器外壳与业务自定义叠加层
```dart
CoreCameraViewport(
  controller: controller,
  // 可选：覆盖默认对焦框 / 曝光滑块 / 快门闪光
  // focusIndicatorBuilder: (context, state) => MyFocusBox(state),
  overlayBuilder: (context, viewportSize) {
    return StreamBuilder<BarcodeAnalysisEvent>(
      stream: controller.barcodeAnalysisStream,
      builder: (context, snapshot) {
        final mapper = CoordinateMapper(
          frameSize: Size(
            snapshot.data?.frameWidth ?? 480,
            snapshot.data?.frameHeight ?? 640,
          ),
          viewportSize: viewportSize,
        );
        // 使用 mapper.mapNormalizedRect(barcode.normalizedBox) 绘制业务 AR 框
        return const SizedBox.shrink();
      },
    );
  },
)
```

### 5.3 双轨抓拍与自定义图片水印
```dart
// 轨道 A：~15-30ms 极速连拍 + 1200px 主图 + 400px 缩略图 + 自定义透明 PNG 水印
final burstResult = await controller.capture(
  track: CaptureTrack.burstPreviewFrame,
  options: CaptureProcessOptions.burstArchive(
    watermark: WatermarkConfig(
      imageBytes: customWatermarkPngBytes, // 或 imagePath: '/path/to/logo.png'
      alignment: WatermarkAlignment.bottomRight,
      widthFraction: 0.28,
      opacity: 0.9,
    ),
  ),
);

// 轨道 B：全分辨率硬件 ZSL 高清拍照
final highResResult = await controller.capture(
  track: CaptureTrack.highResZsl,
  options: const CaptureProcessOptions.fullResolution(),
);
```

---

## 6. 完整 API 参考

### 6.1 顶层入口 `CoreCamera` & `CameraSessionGuard`
```dart
abstract final class CoreCamera {
  static Future<List<CameraDescription>> availableCameras();
  static Future<CameraPermissionStatus> checkPermission();
  static Future<CameraPermissionStatus> requestPermission();
  static Future<bool> openAppSettings();
  static Future<List<DetectedFace>> detectFacesFromFile(String filePath);
  static Future<List<DetectedFace>> detectFacesFromBytes(Uint8List bytes);
}
```

### 6.2 控制器 `CameraController`
```dart
class CameraController extends ValueNotifier<CameraValue> {
  // 2.0 推荐构造函数
  CameraController.v2(
    CameraDescription description, {
    ResolutionPreset resolutionPreset = ResolutionPreset.max,
    CameraAspectRatio aspectRatio = CameraAspectRatio.ratio4_3,
    bool enableAudio = false,
    Set<AnalyzerType> analyzers = const {},
    bool enableFaceAutoFocus = true,
    bool enableBurstCapture = true,
  });

  // 1.x 兼容构造函数
  CameraController(CameraDescription description, [ResolutionPreset resolutionPreset = ResolutionPreset.max]);
  CameraController.custom(CameraDescription description, {...});

  // 实时零拷贝分析流
  Stream<FaceAnalysisEvent> get faceAnalysisStream;
  Stream<BarcodeAnalysisEvent> get barcodeAnalysisStream;

  // 生命周期与休眠
  Future<void> initialize();
  Future<void> pausePreview();
  Future<void> resumePreview();
  Future<void> pauseAnalysis();
  Future<void> resumeAnalysis();
  Future<void> setAnalyzers(Set<AnalyzerType> nextAnalyzers);
  Future<void> dispose();

  // 能力探测与双轨抓拍
  Future<CameraCapabilities> getCapabilities();
  Future<CaptureResult> capture({CaptureTrack track = CaptureTrack.highResZsl, CaptureProcessOptions? options});
  Future<CaptureResult> captureBurstFrame([CaptureProcessOptions? options]);
  Future<CaptureResult> captureHighResZsl([CaptureProcessOptions? options]);
  Future<XFile> takePicture(); // 1.x 兼容

  // 硬件控制
  Future<void> setFocusAndExposurePoint(Offset point);
  Future<void> setFocusMode(FocusMode mode);
  Future<void> setExposureMode(ExposureMode mode);
  Future<void> setExposureOffset(double offset);
  Future<void> setFlashMode(FlashMode mode);
  Future<void> setZoomLevel(double zoom);
}
```

### 6.3 预览与通用取景器组件
- **`CoreCameraPreview`**（别名 `CameraPreview`）：纯防变形纹理组件，自动根据 `CameraAspectRatio`（`ratio4_3` / `ratio16_9` / `ratio1_1` / `fullScreen`）与 `BoxFit.cover` 等比裁剪。
- **`CoreCameraViewport`**：通用可定制取景器外壳，内置双指对数变焦、点击对焦框、曝光滑动条与快门闪光反馈，全部支持 Builder 覆盖：
  - `focusIndicatorBuilder`
  - `exposureSliderBuilder`
  - `shutterFlashBuilder`
  - `overlayBuilder(BuildContext context, Size viewportSize)`

### 6.4 坐标映射器 `CoordinateMapper`
```dart
const mapper = CoordinateMapper(
  frameSize: Size(480, 640),     // 分析事件中的 frameWidth / frameHeight
  viewportSize: viewportSize,    // CoreCameraViewport overlayBuilder 回调的尺寸
  fit: BoxFit.cover,
  mirrorHorizontally: false,
);
final Rect screenRect = mapper.mapNormalizedRect(normalizedBox);
final Offset screenPoint = mapper.mapNormalizedPoint(normalizedPoint);
```

### 6.5 核心数据类型
- `CameraAspectRatio`: `ratio4_3`, `ratio16_9`, `ratio1_1`, `fullScreen`
- `AnalyzerType`: `faceDetection`, `barcodeScanning`
- `CaptureTrack`: `burstPreviewFrame`, `highResZsl`
- `CameraPermissionStatus`: `granted`, `denied`, `permanentlyDenied`
- `CameraCapabilities`: `minZoom`, `maxZoom`, `minExposureOffset`, `maxExposureOffset`, `exposureStep`, `hasFlash`, `hasTorch`, `isZslSupported`, `supportedAnalyzers`
- `CaptureProcessOptions`: `archiveMaxSide`, `thumbnailMaxSide`, `quality`, `format` (`jpeg` | `webp`), `cropToAspectRatio`, `watermark` (`WatermarkConfig`)
- `WatermarkConfig`: `imagePath`, `imageBytes`, `alignment`, `widthFraction`, `marginFraction`, `opacity`, `applyToThumbnail`
- `CaptureResult`: `mainPath`, `thumbnailPath`, `width`, `height`, `mainFile`, `thumbnailFile`
- `FaceAnalysisEvent` / `DetectedFace`（含 `mouthOpenRatio` 归一化张口度，iOS 实时/静态分析与 Android 静态分析均已支持）
- `BarcodeAnalysisEvent` / `DetectedBarcode`
