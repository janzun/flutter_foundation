import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../model/barcode_analysis_event.dart';
import '../model/camera_types.dart';
import '../model/face_analysis_event.dart';
import 'camera_session_guard.dart';

const MethodChannel _kMethodChannel = MethodChannel('com.core.camera/methods');
const EventChannel _kAnalysisEventChannel = EventChannel('com.core.camera/analysis_events');

/// 顶层静态类，提供硬件探测、权限状态机与离线静态图人脸检测能力
abstract final class CoreCamera {
  /// 查询当前设备所有可用的物理摄像头列表
  static Future<List<CameraDescription>> availableCameras() => _getAvailableCameras();

  /// 检查相机权限状态
  static Future<CameraPermissionStatus> checkPermission() =>
      CameraSessionGuard.checkPermission();

  /// 请求相机权限
  static Future<CameraPermissionStatus> requestPermission() =>
      CameraSessionGuard.requestPermission();

  /// 跳转系统应用设置页
  static Future<bool> openAppSettings() => CameraSessionGuard.openAppSettings();

  /// 检测本地图片文件中的人脸（相册选图、离线校验）
  static Future<List<DetectedFace>> detectFacesFromFile(String filePath) async {
    try {
      final List<dynamic>? rawList = await _kMethodChannel.invokeMethod<List<dynamic>>(
        'detectFacesFromFile',
        {'filePath': filePath},
      );
      if (rawList == null) return const [];
      final faces = rawList
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => DetectedFace.fromMap(m, 0, 0))
          .toList();
      faces.sort((a, b) => (b.boundingBox.width * b.boundingBox.height)
          .compareTo(a.boundingBox.width * a.boundingBox.height));
      return faces;
    } on PlatformException catch (e) {
      throw CameraException(e.code, e.message);
    }
  }

  /// 检测内存中的图片数据（如 Uint8List、裁剪缓存）
  static Future<List<DetectedFace>> detectFacesFromBytes(Uint8List bytes) async {
    try {
      final List<dynamic>? rawList = await _kMethodChannel.invokeMethod<List<dynamic>>(
        'detectFacesFromBytes',
        {'bytes': bytes},
      );
      if (rawList == null) return const [];
      final faces = rawList
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => DetectedFace.fromMap(m, 0, 0))
          .toList();
      faces.sort((a, b) => (b.boundingBox.width * b.boundingBox.height)
          .compareTo(a.boundingBox.width * a.boundingBox.height));
      return faces;
    } on PlatformException catch (e) {
      throw CameraException(e.code, e.message);
    }
  }
}

/// 查询当前设备所有可用的物理摄像头列表（兼容官方风格顶层函数）
Future<List<CameraDescription>> availableCameras() => _getAvailableCameras();

Future<List<CameraDescription>> _getAvailableCameras() async {
  try {
    final List<dynamic>? rawList =
        await _kMethodChannel.invokeMethod<List<dynamic>>('availableCameras');
    if (rawList == null) return const [];
    return rawList
        .whereType<Map<dynamic, dynamic>>()
        .map(CameraDescription.fromMap)
        .toList();
  } on PlatformException catch (e) {
    throw CameraException(e.code, e.message);
  }
}

/// 相机运行状态快照
class CameraValue {
  final bool isInitialized;
  final bool isTakingPicture;
  final bool isPreviewPaused;
  final Size? previewSize;
  final FlashMode flashMode;
  final FocusMode focusMode;
  final ExposureMode exposureMode;
  final double zoomLevel;
  final double exposureOffset;
  final CameraCapabilities capabilities;
  final DeviceOrientation deviceOrientation;
  final CameraDescription description;
  final int textureId;
  final bool handlesCropAndRotation;
  final String? errorDescription;

  const CameraValue({
    required this.isInitialized,
    required this.description,
    this.isTakingPicture = false,
    this.isPreviewPaused = false,
    this.previewSize,
    this.flashMode = FlashMode.off,
    this.focusMode = FocusMode.auto,
    this.exposureMode = ExposureMode.auto,
    this.zoomLevel = 1.0,
    this.exposureOffset = 0.0,
    this.capabilities = const CameraCapabilities(),
    this.deviceOrientation = DeviceOrientation.portraitUp,
    this.textureId = -1,
    this.handlesCropAndRotation = true,
    this.errorDescription,
  });

  const CameraValue.uninitialized(CameraDescription description)
      : this(
          isInitialized: false,
          description: description,
        );

  /// 传感器宽高比（默认横向 width / height，例如 4/3 = 1.3333）
  double get aspectRatio {
    if (previewSize == null || previewSize!.height == 0) {
      return 4.0 / 3.0;
    }
    return previewSize!.width / previewSize!.height;
  }

  /// 竖屏状态下的真实视觉宽高比（width / height，例如 3/4 = 0.75）
  double get portraitAspectRatio {
    final raw = aspectRatio;
    return raw > 1.0 ? 1.0 / raw : raw;
  }

  CameraValue copyWith({
    bool? isInitialized,
    bool? isTakingPicture,
    bool? isPreviewPaused,
    Size? previewSize,
    FlashMode? flashMode,
    FocusMode? focusMode,
    ExposureMode? exposureMode,
    double? zoomLevel,
    double? exposureOffset,
    CameraCapabilities? capabilities,
    DeviceOrientation? deviceOrientation,
    CameraDescription? description,
    int? textureId,
    bool? handlesCropAndRotation,
    String? errorDescription,
  }) {
    return CameraValue(
      isInitialized: isInitialized ?? this.isInitialized,
      isTakingPicture: isTakingPicture ?? this.isTakingPicture,
      isPreviewPaused: isPreviewPaused ?? this.isPreviewPaused,
      previewSize: previewSize ?? this.previewSize,
      flashMode: flashMode ?? this.flashMode,
      focusMode: focusMode ?? this.focusMode,
      exposureMode: exposureMode ?? this.exposureMode,
      zoomLevel: zoomLevel ?? this.zoomLevel,
      exposureOffset: exposureOffset ?? this.exposureOffset,
      capabilities: capabilities ?? this.capabilities,
      deviceOrientation: deviceOrientation ?? this.deviceOrientation,
      description: description ?? this.description,
      textureId: textureId ?? this.textureId,
      handlesCropAndRotation: handlesCropAndRotation ?? this.handlesCropAndRotation,
      errorDescription: errorDescription ?? this.errorDescription,
    );
  }
}

/// 高性能原生相机控制器 (2.0.0)
///
/// 核心特性：
/// 1. 单会话全局互斥锁（CameraSessionGuard），杜绝跨页黑屏与崩溃
/// 2. 双轨抓拍：轨道 A 预览流瞬时抽帧 (~15-30ms) + 轨道 B 硬件 ZSL 高清拍照
/// 3. 原生后台媒体加工（旋转、比例裁剪、双尺寸压缩、自定义图片水印）
/// 4. 插拔式原生零拷贝多分析器总线（人脸 + 多码扫描）
class CameraController extends ValueNotifier<CameraValue> {
  final CameraDescription description;
  final ResolutionPreset resolutionPreset;
  final CameraAspectRatio aspectRatio;
  final bool enableAudio;
  Set<AnalyzerType> _analyzers;
  final bool enableFaceAutoFocus;
  final bool enableBurstCapture;

  /// 当前已启用的视觉分析器集合（只读快照，会随 [setAnalyzers] 动态更新）
  Set<AnalyzerType> get analyzers => Set<AnalyzerType>.unmodifiable(_analyzers);

  bool _isDisposed = false;
  StreamSubscription<dynamic>? _analysisSubscription;
  final StreamController<FaceAnalysisEvent> _faceAnalysisController =
      StreamController<FaceAnalysisEvent>.broadcast();
  final StreamController<BarcodeAnalysisEvent> _barcodeAnalysisController =
      StreamController<BarcodeAnalysisEvent>.broadcast();

  /// 1.x 兼容构造函数
  CameraController(
    this.description, [
    this.resolutionPreset = ResolutionPreset.max,
  ])  : aspectRatio = CameraAspectRatio.ratio4_3,
        enableAudio = false,
        _analyzers = const {AnalyzerType.faceDetection},
        enableFaceAutoFocus = true,
        enableBurstCapture = true,
        super(CameraValue.uninitialized(description));

  /// 1.x 兼容命名构造函数
  CameraController.custom(
    this.description, {
    this.resolutionPreset = ResolutionPreset.max,
    this.aspectRatio = CameraAspectRatio.ratio4_3,
    this.enableAudio = false,
    AnalyzerMode analyzerMode = AnalyzerMode.faceDetection,
    this.enableFaceAutoFocus = true,
    this.enableBurstCapture = true,
  })  : _analyzers = analyzerMode == AnalyzerMode.none
            ? const {}
            : const {AnalyzerType.faceDetection},
        super(CameraValue.uninitialized(description));

  /// 2.0.0 推荐构造函数：支持多分析器按需插拔与比例预设
  CameraController.v2(
    this.description, {
    this.resolutionPreset = ResolutionPreset.max,
    this.aspectRatio = CameraAspectRatio.ratio4_3,
    this.enableAudio = false,
    Set<AnalyzerType> analyzers = const {},
    this.enableFaceAutoFocus = true,
    this.enableBurstCapture = true,
  })  : _analyzers = Set<AnalyzerType>.of(analyzers),
        super(CameraValue.uninitialized(description));

  /// 原生纹理 ID
  int get textureId => value.textureId;

  /// 原生零拷贝人脸与环境光实时分析流
  Stream<FaceAnalysisEvent> get faceAnalysisStream => _faceAnalysisController.stream;

  /// 原生零拷贝条码/二维码实时分析流
  Stream<BarcodeAnalysisEvent> get barcodeAnalysisStream => _barcodeAnalysisController.stream;

  /// 初始化相机硬件与原生零拷贝管道（受单会话互斥锁保护）
  Future<void> initialize() async {
    if (_isDisposed) {
      throw const CameraException('Disposed', 'initialize called on disposed CameraController');
    }

    await CameraSessionGuard.instance.acquireAndInitialize<void>(
      token: this,
      onInitialize: _performInitialize,
      onDispose: _performNativeDispose,
    );
  }

  Future<void> _performInitialize() async {
    if (_isDisposed) {
      throw const CameraException('Disposed', 'CameraController was disposed before initialization');
    }
    try {
      final Map<dynamic, dynamic>? reply = await _kMethodChannel.invokeMethod<Map<dynamic, dynamic>>(
        'initialize',
        {
          'cameraName': description.name,
          'lensDirection': description.lensDirection.name,
          'sensorOrientation': description.sensorOrientation,
          'resolutionPreset': resolutionPreset.name,
          'aspectRatio': aspectRatio.wireValue,
          'analyzers': _analyzers.map((e) => e.name).toList(),
          'enableFaceAutoFocus': enableFaceAutoFocus,
          'enableBurstCapture': enableBurstCapture,
        },
      );

      if (_isDisposed) {
        await _performNativeDispose();
        throw const CameraException('Disposed', 'CameraController was disposed during initialization');
      }
      if (reply == null) {
        throw const CameraException('CameraInitError', 'Native initialize returned empty reply');
      }

      final int texId = (reply['textureId'] as num?)?.toInt() ?? -1;
      final double previewW = (reply['previewWidth'] as num?)?.toDouble() ?? 1440.0;
      final double previewH = (reply['previewHeight'] as num?)?.toDouble() ?? 1080.0;
      final int sensorOrientation =
          (reply['sensorOrientation'] as num?)?.toInt() ?? description.sensorOrientation;
      final bool handlesCropAndRotation = reply['handlesCropAndRotation'] as bool? ?? true;

      final capabilities = await _fetchCapabilitiesSafe();

      if (_isDisposed) {
        await _performNativeDispose();
        throw const CameraException('Disposed', 'CameraController was disposed during initialization');
      }
      value = value.copyWith(
        isInitialized: true,
        isPreviewPaused: false,
        textureId: texId,
        previewSize: Size(previewW, previewH),
        handlesCropAndRotation: handlesCropAndRotation,
        capabilities: capabilities,
        description: CameraDescription(
          name: description.name,
          lensDirection: description.lensDirection,
          sensorOrientation: sensorOrientation,
          lensType: description.lensType,
        ),
      );

      if (_analyzers.isNotEmpty) {
        _startListeningAnalysisStream();
      }
    } on PlatformException catch (e) {
      throw CameraException(e.code, e.message);
    }
  }

  Future<CameraCapabilities> _fetchCapabilitiesSafe() async {
    try {
      final raw = await _kMethodChannel.invokeMethod<Map<dynamic, dynamic>>('getCapabilities');
      if (raw != null) {
        return CameraCapabilities.fromMap(raw);
      }
    } catch (_) {}
    return const CameraCapabilities();
  }

  /// 查询当前硬件能力快照
  Future<CameraCapabilities> getCapabilities() async {
    if (_isDisposed || !value.isInitialized) {
      return value.capabilities;
    }
    final caps = await _fetchCapabilitiesSafe();
    if (!_isDisposed) {
      value = value.copyWith(capabilities: caps);
    }
    return caps;
  }

  void _startListeningAnalysisStream() {
    _analysisSubscription?.cancel();
    _analysisSubscription = _kAnalysisEventChannel.receiveBroadcastStream().listen(
      (dynamic event) {
        if (_isDisposed || event is! Map<dynamic, dynamic>) return;
        final String? type = event['type']?.toString();
        if (type == 'barcode') {
          if (_barcodeAnalysisController.hasListener) {
            _barcodeAnalysisController.add(BarcodeAnalysisEvent.fromMap(event));
          }
        } else {
          if (_faceAnalysisController.hasListener) {
            _faceAnalysisController.add(FaceAnalysisEvent.fromMap(event));
          }
        }
      },
      onError: (dynamic error) {
        debugPrint('CoreCamera analysis stream error: $error');
      },
    );
  }

  /// 暂停预览解码与视觉分析（抽屉/预览弹窗时降温省电）
  Future<void> pausePreview() async {
    if (_isDisposed || !value.isInitialized) return;
    try {
      await _kMethodChannel.invokeMethod<void>('pausePreview');
      if (!_isDisposed) {
        value = value.copyWith(isPreviewPaused: true);
      }
    } catch (_) {}
  }

  /// 毫秒级恢复预览与分析
  Future<void> resumePreview() async {
    if (_isDisposed || !value.isInitialized) return;
    try {
      await _kMethodChannel.invokeMethod<void>('resumePreview');
      if (!_isDisposed) {
        value = value.copyWith(isPreviewPaused: false);
      }
    } catch (_) {}
  }

  /// 动态暂停原生视觉分析（保留预览）
  Future<void> pauseAnalysis() async {
    if (_isDisposed || !value.isInitialized) return;
    try {
      await _kMethodChannel.invokeMethod<void>('setAnalysisPaused', {'paused': true});
    } catch (_) {}
  }

  /// 动态恢复原生视觉分析
  Future<void> resumeAnalysis() async {
    if (_isDisposed || !value.isInitialized) return;
    try {
      await _kMethodChannel.invokeMethod<void>('setAnalysisPaused', {'paused': false});
    } catch (_) {}
  }

  /// 动态设置启用的原生分析器集合
  Future<void> setAnalyzers(Set<AnalyzerType> nextAnalyzers) async {
    if (_isDisposed || !value.isInitialized) return;
    try {
      await _kMethodChannel.invokeMethod<void>(
        'setAnalyzers',
        {'analyzers': nextAnalyzers.map((e) => e.name).toList()},
      );
      if (_isDisposed) return;
      _analyzers = Set<AnalyzerType>.of(nextAnalyzers);
      if (_analyzers.isEmpty) {
        await _analysisSubscription?.cancel();
        _analysisSubscription = null;
      } else if (_analysisSubscription == null) {
        _startListeningAnalysisStream();
      }
    } on PlatformException catch (e) {
      throw CameraException(e.code, e.message);
    }
  }

  /// 1.x 兼容：动态切换分析器模式
  Future<void> setAnalyzerMode(AnalyzerMode mode) async {
    await setAnalyzers(
      mode == AnalyzerMode.none ? const {} : const {AnalyzerType.faceDetection},
    );
  }

  /// 2.0 统一双轨抓拍接口
  Future<CaptureResult> capture({
    CaptureTrack track = CaptureTrack.highResZsl,
    CaptureProcessOptions? options,
  }) {
    if (track == CaptureTrack.burstPreviewFrame) {
      return captureBurstFrame(options);
    }
    return captureHighResZsl(options);
  }

  /// 轨道 A：预览流瞬时抽帧抓拍 (~15-30ms 零阻塞连拍 + 原生后台压缩水印)
  Future<CaptureResult> captureBurstFrame([CaptureProcessOptions? options]) async {
    if (_isDisposed || !value.isInitialized) {
      throw const CameraException('NotInitialized', 'CameraController is not initialized');
    }
    if (value.isPreviewPaused) {
      throw const CameraException('PreviewPaused', 'Cannot capture burst frame while preview is paused');
    }
    try {
      final raw = await _kMethodChannel.invokeMethod<Map<dynamic, dynamic>>(
        'captureBurstFrame',
        {if (options != null) 'options': options.toMap()},
      );
      if (raw == null) {
        throw const CameraException('BurstCaptureFailed', 'Empty result returned from native');
      }
      return CaptureResult.fromMap(raw);
    } on PlatformException catch (e) {
      throw CameraException(e.code, e.message);
    }
  }

  /// 轨道 B：硬件 ZSL 高清拍照 + 原生后台加工
  Future<CaptureResult> captureHighResZsl([CaptureProcessOptions? options]) async {
    if (_isDisposed || !value.isInitialized) {
      throw const CameraException('NotInitialized', 'CameraController is not initialized');
    }
    if (value.isTakingPicture) {
      throw const CameraException('PreviousCapturePending', 'A capture is already in progress');
    }

    value = value.copyWith(isTakingPicture: true);
    try {
      final raw = await _kMethodChannel.invokeMethod<Map<dynamic, dynamic>>(
        'captureHighResZsl',
        {if (options != null) 'options': options.toMap()},
      );
      if (raw == null) {
        throw const CameraException('CaptureFailed', 'Empty capture result returned from native');
      }
      return CaptureResult.fromMap(raw);
    } on PlatformException catch (e) {
      throw CameraException(e.code, e.message);
    } finally {
      if (!_isDisposed) {
        value = value.copyWith(isTakingPicture: false);
      }
    }
  }

  /// 1.x 兼容极速秒拍（返回单个 XFile）
  Future<XFile> takePicture() async {
    if (_isDisposed || !value.isInitialized) {
      throw const CameraException('NotInitialized', 'CameraController is not initialized');
    }
    if (value.isTakingPicture) {
      throw const CameraException('PreviousCapturePending', 'A capture is already in progress');
    }

    value = value.copyWith(isTakingPicture: true);
    try {
      final String? path = await _kMethodChannel.invokeMethod<String>('takePicture');
      if (path == null || path.isEmpty) {
        throw const CameraException('CaptureFailed', 'Empty picture path returned from native');
      }
      return XFile(path);
    } on PlatformException catch (e) {
      throw CameraException(e.code, e.message);
    } finally {
      if (!_isDisposed) {
        value = value.copyWith(isTakingPicture: false);
      }
    }
  }

  /// 原子级同时设置硬件对焦点与测光点（归一化屏幕坐标 x, y ∈ [0.0, 1.0]）
  Future<void> setFocusAndExposurePoint(Offset point) async {
    if (_isDisposed || !value.isInitialized) return;
    try {
      await _kMethodChannel.invokeMethod<void>('setFocusAndExposurePoint', {
        'x': point.dx.clamp(0.0, 1.0),
        'y': point.dy.clamp(0.0, 1.0),
      });
    } on PlatformException catch (e) {
      debugPrint('CoreCamera setFocusAndExposurePoint failed: ${e.message}');
    }
  }

  /// 兼容官方接口：设置对焦点
  Future<void> setFocusPoint(Offset? point) async {
    if (point == null) return;
    await setFocusAndExposurePoint(point);
  }

  /// 兼容官方接口：设置曝光点
  Future<void> setExposurePoint(Offset? point) async {
    if (point == null) return;
    await setFocusAndExposurePoint(point);
  }

  /// 设置闪光灯模式
  Future<void> setFlashMode(FlashMode mode) async {
    if (_isDisposed || !value.isInitialized) return;
    try {
      await _kMethodChannel.invokeMethod<void>('setFlashMode', {'flashMode': mode.name});
      if (!_isDisposed) {
        value = value.copyWith(flashMode: mode);
      }
    } on PlatformException catch (e) {
      throw CameraException(e.code, e.message);
    }
  }

  /// 设置对焦模式
  Future<void> setFocusMode(FocusMode mode) async {
    if (_isDisposed || !value.isInitialized) return;
    try {
      await _kMethodChannel.invokeMethod<void>('setFocusMode', {'focusMode': mode.name});
      if (!_isDisposed) {
        value = value.copyWith(focusMode: mode);
      }
    } catch (_) {}
  }

  /// 设置曝光模式
  Future<void> setExposureMode(ExposureMode mode) async {
    if (_isDisposed || !value.isInitialized) return;
    try {
      await _kMethodChannel.invokeMethod<void>('setExposureMode', {'exposureMode': mode.name});
      if (!_isDisposed) {
        value = value.copyWith(exposureMode: mode);
      }
    } catch (_) {}
  }

  /// 设置曝光补偿 (EV)
  Future<void> setExposureOffset(double offset) async {
    if (_isDisposed || !value.isInitialized) return;
    final caps = value.capabilities;
    final clamped = offset.clamp(caps.minExposureOffset, caps.maxExposureOffset);
    try {
      await _kMethodChannel.invokeMethod<void>('setExposureOffset', {'offset': clamped});
      if (!_isDisposed) {
        value = value.copyWith(exposureOffset: clamped);
      }
    } catch (_) {}
  }

  /// 设置缩放倍数 (1.0 为原生焦段)
  Future<void> setZoomLevel(double zoom) async {
    if (_isDisposed || !value.isInitialized) return;
    final caps = value.capabilities;
    final clamped = zoom.clamp(caps.minZoom, caps.maxZoom);
    try {
      await _kMethodChannel.invokeMethod<void>('setZoomLevel', {'zoom': clamped});
      if (!_isDisposed) {
        value = value.copyWith(zoomLevel: clamped);
      }
    } catch (_) {}
  }

  Future<void> _performNativeDispose() async {
    await _analysisSubscription?.cancel();
    _analysisSubscription = null;
    if (!_isDisposed && (value.isInitialized || value.textureId >= 0)) {
      value = value.copyWith(
        isInitialized: false,
        isTakingPicture: false,
        isPreviewPaused: false,
        textureId: -1,
      );
    }
    try {
      await _kMethodChannel.invokeMethod<void>('dispose');
    } catch (_) {}
  }

  @override
  void notifyListeners() {
    if (_isDisposed) return;
    super.notifyListeners();
  }

  @override
  Future<void> dispose() async {
    if (_isDisposed) return;
    _isDisposed = true;
    super.dispose();
    await _analysisSubscription?.cancel();
    _analysisSubscription = null;
    await _faceAnalysisController.close();
    await _barcodeAnalysisController.close();
    await CameraSessionGuard.instance.releaseSession(
      token: this,
      onDispose: _performNativeDispose,
    );
  }
}
