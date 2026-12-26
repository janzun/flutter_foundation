package com.core.camera;

import android.app.Activity;
import android.content.Context;
import android.hardware.camera2.CameraCharacteristics;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Range;
import android.util.Rational;
import android.util.Size;
import android.util.SizeF;
import android.view.Display;
import android.view.Surface;
import android.view.WindowManager;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.camera.camera2.interop.Camera2CameraInfo;
import androidx.camera.camera2.interop.ExperimentalCamera2Interop;
import androidx.camera.core.Camera;
import androidx.camera.core.CameraInfo;
import androidx.camera.core.CameraSelector;
import androidx.camera.core.DisplayOrientedMeteringPointFactory;
import androidx.camera.core.ExperimentalZeroShutterLag;
import androidx.camera.core.ExposureState;
import androidx.camera.core.FocusMeteringAction;
import androidx.camera.core.ImageAnalysis;
import androidx.camera.core.ImageCapture;
import androidx.camera.core.ImageCaptureException;
import androidx.camera.core.ImageProxy;
import androidx.camera.core.MeteringPoint;
import androidx.camera.core.Preview;
import androidx.camera.core.ResolutionInfo;
import androidx.camera.core.UseCase;
import androidx.camera.core.ZoomState;
import androidx.camera.core.resolutionselector.AspectRatioStrategy;
import androidx.camera.core.resolutionselector.ResolutionSelector;
import androidx.camera.core.resolutionselector.ResolutionStrategy;
import androidx.camera.lifecycle.ProcessCameraProvider;
import androidx.core.content.ContextCompat;
import androidx.lifecycle.LifecycleOwner;
import com.core.camera.analyzer.MlKitBarcodeAnalyzer;
import com.core.camera.analyzer.MlKitFaceAnalyzer;
import com.core.camera.analyzer.NativeFrameAnalyzer;
import com.core.camera.media.NativeMediaProcessor;
import com.google.common.util.concurrent.ListenableFuture;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.view.TextureRegistry;
import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;

/**
 * 原生高性能 CameraX 引擎 (2.0.0)。
 *
 * <p>核心特性：
 * 1. 多比例传感直出（4:3 / 16:9 / 1:1 / fullScreen）
 * 2. 双轨抓拍：轨道 A 预览流瞬时抽帧 (~15-30ms) + 轨道 B 硬件 ZSL 高清拍照
 * 3. 原生后台 IO 线程媒体加工（旋转、裁剪、双尺寸压缩、自定义图片水印）
 * 4. 插拔式零拷贝多分析器总线（人脸 + 多码扫描，按需编译 0 冗余依赖）
 */
public class CameraXEngine {
  private final Context applicationContext;
  private final TextureRegistry textureRegistry;
  private final Handler mainHandler = new Handler(Looper.getMainLooper());
  private final ExecutorService analysisExecutor = Executors.newSingleThreadExecutor();
  private final ExecutorService ioExecutor = Executors.newSingleThreadExecutor();

  @Nullable private Activity activity;
  @Nullable private ProcessCameraProvider cameraProvider;
  @Nullable private Camera camera;
  @Nullable private Preview preview;
  @Nullable private ImageCapture imageCapture;
  @Nullable private ImageAnalysis imageAnalysis;
  @Nullable private TextureRegistry.SurfaceProducer surfaceProducer;
  @Nullable private NativeFrameAnalyzer.ResultCallback analysisResultListener;

  private final List<NativeFrameAnalyzer> activeAnalyzers = new CopyOnWriteArrayList<>();
  private final AtomicReference<BurstRequest> pendingBurstRequest = new AtomicReference<>(null);
  private final AtomicBoolean isPreviewPaused = new AtomicBoolean(false);
  private final AtomicLong sessionGeneration = new AtomicLong(0L);

  @Nullable private CameraSelector currentCameraSelector;
  @Nullable private AspectRatioStrategy currentAspectRatioStrategy;
  private String currentAspectRatioStr = "4:3";
  private boolean isFrontFacing = false;
  private boolean enableFaceAutoFocus = true;
  private boolean enableBurstCapture = true;
  private boolean isZslSupported = false;
  private long lastManualFocusTimeMs = 0L;
  private long lastAutoFaceFocusTimeMs = 0L;
  private float lastFocusedFaceX = -1f;
  private float lastFocusedFaceY = -1f;

  private static final class BurstRequest {
    final MethodChannel.Result result;
    @Nullable final Map<String, Object> options;

    BurstRequest(@NonNull MethodChannel.Result result, @Nullable Map<String, Object> options) {
      this.result = result;
      this.options = options;
    }
  }

  public CameraXEngine(
      @NonNull Context applicationContext, @NonNull TextureRegistry textureRegistry) {
    this.applicationContext = applicationContext;
    this.textureRegistry = textureRegistry;
  }

  public void setActivity(@Nullable Activity activity) {
    this.activity = activity;
  }

  public void setAnalysisResultListener(
      @Nullable NativeFrameAnalyzer.ResultCallback analysisResultListener) {
    this.analysisResultListener = analysisResultListener;
  }

  /** 获取所有可用物理摄像头 */
  @OptIn(markerClass = ExperimentalCamera2Interop.class)
  public void getAvailableCameras(@NonNull MethodChannel.Result result) {
    Context ctx = activity != null ? activity : applicationContext;
    ListenableFuture<ProcessCameraProvider> future = ProcessCameraProvider.getInstance(ctx);
    future.addListener(
        () -> {
          try {
            ProcessCameraProvider provider = future.get();
            this.cameraProvider = provider;
            List<CameraInfo> cameraInfos = provider.getAvailableCameraInfos();
            List<Map<String, Object>> cameras = new ArrayList<>();

            for (CameraInfo info : cameraInfos) {
              int facing = info.getLensFacing();
              String lensDirection;
              if (facing == CameraSelector.LENS_FACING_FRONT) {
                lensDirection = "front";
              } else if (facing == CameraSelector.LENS_FACING_BACK) {
                lensDirection = "back";
              } else {
                continue;
              }

              Camera2CameraInfo cam2Info = Camera2CameraInfo.from(info);
              String cameraId = cam2Info.getCameraId();
              int sensorOrientation = info.getSensorRotationDegrees();
              String lensType = resolveLensType(cam2Info);

              Map<String, Object> map = new HashMap<>(5);
              map.put("name", cameraId);
              map.put("lensDirection", lensDirection);
              map.put("sensorOrientation", sensorOrientation);
              map.put("lensType", lensType);
              cameras.add(map);
            }
            result.success(cameras);
          } catch (Exception e) {
            result.error("CameraDiscoveryError", e.getMessage(), null);
          }
        },
        ContextCompat.getMainExecutor(ctx));
  }

  /** 根据物理焦距与传感器尺寸推算等效 35mm 焦段，区分超广角 / 广角 / 长焦镜头 */
  @OptIn(markerClass = ExperimentalCamera2Interop.class)
  @NonNull
  private String resolveLensType(@NonNull Camera2CameraInfo cam2Info) {
    try {
      float[] focalLengths =
          cam2Info.getCameraCharacteristic(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS);
      SizeF sensorSize =
          cam2Info.getCameraCharacteristic(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE);
      if (focalLengths != null
          && focalLengths.length > 0
          && sensorSize != null
          && sensorSize.getWidth() > 0f) {
        // 35mm 全画幅宽度为 36mm
        float eq35mm = focalLengths[0] * (36.0f / sensorSize.getWidth());
        if (eq35mm < 21.0f) {
          return "ultraWide";
        } else if (eq35mm > 40.0f) {
          return "telephoto";
        }
      }
    } catch (Exception ignored) {
    }
    return "wide";
  }

  /** 初始化相机并绑定 Preview + ImageCapture (ZSL) + ImageAnalysis (多分析器 + 轨道A抽帧) */
  @OptIn(
      markerClass = {
        ExperimentalCamera2Interop.class,
        ExperimentalZeroShutterLag.class,
      })
  public void initialize(
      @NonNull String cameraName,
      @NonNull String lensDirection,
      @NonNull String aspectRatioStr,
      @NonNull List<String> analyzerNames,
      boolean enableFaceAutoFocus,
      boolean enableBurstCapture,
      @NonNull MethodChannel.Result result) {
    if (!(activity instanceof LifecycleOwner)) {
      result.error("NoLifecycleOwner", "Activity is not a LifecycleOwner", null);
      return;
    }

    this.isFrontFacing = "front".equalsIgnoreCase(lensDirection);
    this.currentAspectRatioStr = aspectRatioStr;
    this.enableFaceAutoFocus = enableFaceAutoFocus;
    this.enableBurstCapture = enableBurstCapture;
    this.isPreviewPaused.set(false);
    this.lastFocusedFaceX = -1f;
    this.lastFocusedFaceY = -1f;

    final LifecycleOwner lifecycleOwner = (LifecycleOwner) activity;
    final Context ctx = activity;
    final long initGen = sessionGeneration.incrementAndGet();

    ListenableFuture<ProcessCameraProvider> future = ProcessCameraProvider.getInstance(ctx);
    future.addListener(
        () -> {
          if (initGen != sessionGeneration.get()
              || !(activity instanceof LifecycleOwner)
              || activity.isFinishing()
              || activity.isDestroyed()) {
            result.error("CameraInitCancelled", "Camera initialization was cancelled or detached", null);
            return;
          }
          try {
            ProcessCameraProvider provider = future.get();
            this.cameraProvider = provider;

            cleanupCameraSessionOnly(false);

            CameraInfo matchedInfo = null;
            for (CameraInfo info : provider.getAvailableCameraInfos()) {
              String id = Camera2CameraInfo.from(info).getCameraId();
              if (cameraName.equals(id)) {
                matchedInfo = info;
                break;
              }
            }

            final CameraSelector cameraSelector;
            if (matchedInfo != null) {
              final CameraInfo targetInfo = matchedInfo;
              cameraSelector =
                  new CameraSelector.Builder()
                      .addCameraFilter(
                          infos ->
                              infos.contains(targetInfo)
                                  ? Collections.singletonList(targetInfo)
                                  : infos)
                      .build();
            } else {
              cameraSelector =
                  isFrontFacing
                      ? CameraSelector.DEFAULT_FRONT_CAMERA
                      : CameraSelector.DEFAULT_BACK_CAMERA;
            }

            // 16:9 走 16:9 策略；4:3 / 1:1 / fullScreen 均走传感器原生 4:3 画幅以保留最大物理像素
            final AspectRatioStrategy aspectRatioStrategy =
                "16:9".equals(aspectRatioStr)
                    ? AspectRatioStrategy.RATIO_16_9_FALLBACK_AUTO_STRATEGY
                    : AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY;

            this.currentCameraSelector = cameraSelector;
            this.currentAspectRatioStrategy = aspectRatioStrategy;

            // Preview (1440x1080 4:3 或 1920x1080 16:9)
            Size targetPreviewSize =
                "16:9".equals(aspectRatioStr) ? new Size(1920, 1080) : new Size(1440, 1080);
            ResolutionSelector previewResolutionSelector =
                new ResolutionSelector.Builder()
                    .setAspectRatioStrategy(aspectRatioStrategy)
                    .setResolutionStrategy(
                        new ResolutionStrategy(
                            targetPreviewSize,
                            ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER))
                    .build();

            preview =
                new Preview.Builder()
                    .setResolutionSelector(previewResolutionSelector)
                    .setTargetRotation(Surface.ROTATION_0)
                    .build();

            surfaceProducer = textureRegistry.createSurfaceProducer();
            attachSurfaceProducer(preview, surfaceProducer);

            // ImageCapture (ZSL)
            this.isZslSupported = matchedInfo != null && matchedInfo.isZslSupported();
            int captureMode =
                this.isZslSupported
                    ? ImageCapture.CAPTURE_MODE_ZERO_SHUTTER_LAG
                    : ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY;

            ResolutionSelector captureResolutionSelector =
                new ResolutionSelector.Builder()
                    .setAspectRatioStrategy(aspectRatioStrategy)
                    .setResolutionStrategy(ResolutionStrategy.HIGHEST_AVAILABLE_STRATEGY)
                    .setAllowedResolutionMode(
                        ResolutionSelector.PREFER_HIGHER_RESOLUTION_OVER_CAPTURE_RATE)
                    .build();

            imageCapture =
                new ImageCapture.Builder()
                    .setResolutionSelector(captureResolutionSelector)
                    .setCaptureMode(captureMode)
                    .setJpegQuality(98)
                    .setTargetRotation(Surface.ROTATION_0)
                    .build();

            // ImageAnalysis (多分析器 + 轨道 A 瞬时抽帧)
            setupAnalyzers(analyzerNames, aspectRatioStrategy);

            try {
              bindUseCases(provider, lifecycleOwner, cameraSelector);
            } catch (IllegalArgumentException e) {
              // LEGACY 机型三路流降级兜底
              ResolutionSelector fallbackCaptureSelector =
                  new ResolutionSelector.Builder()
                      .setAspectRatioStrategy(aspectRatioStrategy)
                      .setResolutionStrategy(
                          new ResolutionStrategy(
                              new Size(2560, 1920),
                              ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER))
                      .build();
              imageCapture =
                  new ImageCapture.Builder()
                      .setResolutionSelector(fallbackCaptureSelector)
                      .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY)
                      .setJpegQuality(98)
                      .setTargetRotation(Surface.ROTATION_0)
                      .build();
              bindUseCases(provider, lifecycleOwner, cameraSelector);
            }

            ResolutionInfo resInfo = preview.getResolutionInfo();
            double previewWidth = targetPreviewSize.getWidth();
            double previewHeight = targetPreviewSize.getHeight();
            if (resInfo != null) {
              previewWidth = resInfo.getResolution().getWidth();
              previewHeight = resInfo.getResolution().getHeight();
            }

            int sensorOrientation =
                camera != null
                    ? camera.getCameraInfo().getSensorRotationDegrees()
                    : (isFrontFacing ? 270 : 90);

            Map<String, Object> reply = new HashMap<>(6);
            reply.put("textureId", surfaceProducer.id());
            reply.put("previewWidth", previewWidth);
            reply.put("previewHeight", previewHeight);
            reply.put("sensorOrientation", sensorOrientation);
            reply.put("handlesCropAndRotation", surfaceProducer.handlesCropAndRotation());
            result.success(reply);
          } catch (Exception e) {
            result.error("CameraInitError", e.getMessage(), null);
          }
        },
        ContextCompat.getMainExecutor(ctx));
  }

  private void setupAnalyzers(
      @NonNull List<String> analyzerNames, @NonNull AspectRatioStrategy aspectRatioStrategy) {
    rebuildAnalyzers(analyzerNames);

    if (activeAnalyzers.isEmpty() && !enableBurstCapture) {
      imageAnalysis = null;
      return;
    }

    buildImageAnalysisUseCase(aspectRatioStrategy);
  }

  private void rebuildAnalyzers(@NonNull List<String> analyzerNames) {
    for (NativeFrameAnalyzer analyzer : activeAnalyzers) {
      analyzer.close();
    }
    activeAnalyzers.clear();

    Set<String> requested = new HashSet<>();
    for (String name : analyzerNames) {
      if (name != null) requested.add(name);
    }

    if (requested.contains("faceDetection") && MlKitFaceAnalyzer.isAvailable()) {
      activeAnalyzers.add(new MlKitFaceAnalyzer());
    }
    if (requested.contains("barcodeScanning") && MlKitBarcodeAnalyzer.isAvailable()) {
      activeAnalyzers.add(new MlKitBarcodeAnalyzer());
    }
  }

  /** 动态更新已启用的分析器集合（若此前未绑定 ImageAnalysis 则按需热绑定） */
  public void setAnalyzers(@NonNull List<String> analyzerNames) {
    rebuildAnalyzers(analyzerNames);
    if (imageAnalysis == null
        && !activeAnalyzers.isEmpty()
        && cameraProvider != null
        && activity instanceof LifecycleOwner
        && currentCameraSelector != null) {
      AspectRatioStrategy strategy =
          currentAspectRatioStrategy != null
              ? currentAspectRatioStrategy
              : AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY;
      buildImageAnalysisUseCase(strategy);
      try {
        if (imageAnalysis != null) {
          camera =
              cameraProvider.bindToLifecycle(
                  (LifecycleOwner) activity, currentCameraSelector, imageAnalysis);
        }
      } catch (Exception ignored) {
      }
    }
  }

  private void buildImageAnalysisUseCase(@NonNull AspectRatioStrategy aspectRatioStrategy) {
    Size analysisSize =
        enableBurstCapture
            ? ("16:9".equals(currentAspectRatioStr) ? new Size(1920, 1080) : new Size(1440, 1080))
            : new Size(640, 480);

    ResolutionSelector analysisSelector =
        new ResolutionSelector.Builder()
            .setAspectRatioStrategy(aspectRatioStrategy)
            .setResolutionStrategy(
                new ResolutionStrategy(
                    analysisSize, ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER))
            .build();

    imageAnalysis =
        new ImageAnalysis.Builder()
            .setResolutionSelector(analysisSelector)
            .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
            .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_YUV_420_888)
            .setTargetRotation(Surface.ROTATION_0)
            .build();

    imageAnalysis.setAnalyzer(analysisExecutor, this::dispatchAnalysisFrame);
  }

  private void dispatchAnalysisFrame(@NonNull ImageProxy imageProxy) {
    // 1. 优先响应轨道 A 瞬时抽帧请求（直接转交 IO 线程，零阻塞）
    BurstRequest burst = pendingBurstRequest.getAndSet(null);
    if (burst != null) {
      try {
        ioExecutor.execute(
            () -> {
              try {
                Map<String, Object> processed =
                    NativeMediaProcessor.processImageProxy(
                        applicationContext, imageProxy, currentAspectRatioStr, burst.options);
                mainHandler.post(() -> burst.result.success(processed));
              } catch (Exception e) {
                mainHandler.post(
                    () -> burst.result.error("BurstCaptureError", e.getMessage(), null));
              }
            });
      } catch (RuntimeException e) {
        imageProxy.close();
        mainHandler.post(
            () -> burst.result.error("BurstCaptureError", "IO executor rejected task", null));
      }
      return;
    }

    if (isPreviewPaused.get() || activeAnalyzers.isEmpty()) {
      imageProxy.close();
      return;
    }

    // 2. 筛选当前满足节流和空闲条件的分析器
    List<NativeFrameAnalyzer> ready = new ArrayList<>(activeAnalyzers.size());
    for (NativeFrameAnalyzer analyzer : activeAnalyzers) {
      if (analyzer.canAnalyzeNow()) {
        ready.add(analyzer);
      }
    }

    if (ready.isEmpty()) {
      imageProxy.close();
      return;
    }

    // 3. 引用计数协调多个异步分析器安全归还同一硬件 ImageProxy
    final AtomicInteger pending = new AtomicInteger(ready.size());
    final Runnable onComplete =
        () -> {
          if (pending.decrementAndGet() == 0) {
            imageProxy.close();
          }
        };

    final NativeFrameAnalyzer.ResultCallback wrappedCallback =
        new NativeFrameAnalyzer.ResultCallback() {
          @Override
          public void onAnalysisResult(@NonNull Map<String, Object> resultData) {
            mainHandler.post(
                () -> {
                  if (analysisResultListener != null) {
                    analysisResultListener.onAnalysisResult(resultData);
                  }
                });
          }

          @Override
          public void onFaceCenterForAutoFocus(float normX, float normY) {
            triggerSmartFaceAutoFocus(normX, normY);
          }
        };

    for (NativeFrameAnalyzer analyzer : ready) {
      try {
        analyzer.analyze(imageProxy, wrappedCallback, onComplete);
      } catch (Throwable ignored) {
        onComplete.run();
      }
    }
  }

  private void bindUseCases(
      @NonNull ProcessCameraProvider provider,
      @NonNull LifecycleOwner lifecycleOwner,
      @NonNull CameraSelector selector) {
    provider.unbindAll();
    List<UseCase> useCases = new ArrayList<>(3);
    if (preview != null) useCases.add(preview);
    if (imageCapture != null) useCases.add(imageCapture);
    if (imageAnalysis != null) useCases.add(imageAnalysis);
    camera = provider.bindToLifecycle(lifecycleOwner, selector, useCases.toArray(new UseCase[0]));
  }

  private void attachSurfaceProducer(
      @NonNull Preview previewInstance, @NonNull TextureRegistry.SurfaceProducer producer) {
    previewInstance.setSurfaceProvider(
        ContextCompat.getMainExecutor(applicationContext),
        request -> {
          producer.setCallback(
              new TextureRegistry.SurfaceProducer.Callback() {
                @Override
                public void onSurfaceAvailable() {}

                @Override
                public void onSurfaceCleanup() {
                  request.invalidate();
                }
              });

          producer.setSize(
              request.getResolution().getWidth(), request.getResolution().getHeight());
          Surface surface = producer.getForcedNewSurface();
          request.provideSurface(surface, ioExecutor, result -> surface.release());
        });
  }

  /** 查询硬件能力快照 */
  public void getCapabilities(@NonNull MethodChannel.Result result) {
    Map<String, Object> caps = new HashMap<>(10);
    double minZoom = 1.0;
    double maxZoom = 1.0;
    double minExp = 0.0;
    double maxExp = 0.0;
    double expStep = 0.1;
    boolean hasFlash = false;

    if (camera != null) {
      CameraInfo info = camera.getCameraInfo();
      ZoomState zoomState = info.getZoomState().getValue();
      if (zoomState != null) {
        minZoom = zoomState.getMinZoomRatio();
        maxZoom = zoomState.getMaxZoomRatio();
      }
      ExposureState expState = info.getExposureState();
      if (expState.isExposureCompensationSupported()) {
        Range<Integer> range = expState.getExposureCompensationRange();
        Rational step = expState.getExposureCompensationStep();
        expStep = step.doubleValue();
        minExp = range.getLower() * expStep;
        maxExp = range.getUpper() * expStep;
      }
      hasFlash = info.hasFlashUnit();
    }

    List<String> supportedAnalyzers = new ArrayList<>(2);
    if (MlKitFaceAnalyzer.isAvailable()) supportedAnalyzers.add("faceDetection");
    if (MlKitBarcodeAnalyzer.isAvailable()) supportedAnalyzers.add("barcodeScanning");

    caps.put("minZoom", minZoom);
    caps.put("maxZoom", maxZoom);
    caps.put("minExposureOffset", minExp);
    caps.put("maxExposureOffset", maxExp);
    caps.put("exposureStep", expStep);
    caps.put("hasFlash", hasFlash);
    caps.put("hasTorch", hasFlash);
    caps.put("isZslSupported", isZslSupported);
    caps.put("supportedAnalyzers", supportedAnalyzers);
    result.success(caps);
  }

  /** 轨道 A：预览流瞬时抽帧抓拍 (~15-30ms 零等待) */
  public void captureBurstFrame(
      @Nullable Map<String, Object> options, @NonNull MethodChannel.Result result) {
    if (isPreviewPaused.get()) {
      result.error("PreviewPaused", "Cannot capture burst frame while preview is paused", null);
      return;
    }
    if (imageAnalysis == null) {
      // 若未绑定 ImageAnalysis，回退到 ImageCapture 内存抓拍
      captureHighResZsl(options, result);
      return;
    }
    BurstRequest prev = pendingBurstRequest.getAndSet(new BurstRequest(result, options));
    if (prev != null) {
      mainHandler.post(
          () ->
              prev.result.error(
                  "BurstSuperseded", "Superseded by newer burst frame request", null));
    }
  }

  /** 轨道 B：硬件 ZSL 全分辨率拍照 + 原生后台加工 */
  public void captureHighResZsl(
      @Nullable Map<String, Object> options, @NonNull MethodChannel.Result result) {
    if (imageCapture == null) {
      result.error("NotInitialized", "ImageCapture is not initialized", null);
      return;
    }

    final File tempFile;
    try {
      tempFile = File.createTempFile("RAW_CAP_", ".jpg", applicationContext.getCacheDir());
    } catch (IOException e) {
      result.error("FileError", e.getMessage(), null);
      return;
    }

    ImageCapture.OutputFileOptions fileOptions =
        new ImageCapture.OutputFileOptions.Builder(tempFile).build();

    imageCapture.takePicture(
        fileOptions,
        ioExecutor,
        new ImageCapture.OnImageSavedCallback() {
          @Override
          public void onImageSaved(@NonNull ImageCapture.OutputFileResults outputFileResults) {
            try {
              if (options == null && !"1:1".equals(currentAspectRatioStr)) {
                Map<String, Object> simple = new HashMap<>(2);
                simple.put("mainPath", tempFile.getAbsolutePath());
                mainHandler.post(() -> result.success(simple));
              } else {
                Map<String, Object> processed =
                    NativeMediaProcessor.processFileAndSave(
                        applicationContext, tempFile, currentAspectRatioStr, options);
                mainHandler.post(() -> result.success(processed));
              }
            } catch (Exception e) {
              mainHandler.post(() -> result.error("ProcessError", e.getMessage(), null));
            }
          }

          @Override
          public void onError(@NonNull ImageCaptureException exception) {
            //noinspection ResultOfMethodCallIgnored
            tempFile.delete();
            mainHandler.post(
                () -> result.error("CaptureError", exception.getMessage(), null));
          }
        });
  }

  /** 兼容 1.x takePicture 接口 */
  public void takePicture(@NonNull MethodChannel.Result result) {
    if (imageCapture == null) {
      result.error("NotInitialized", "ImageCapture is not initialized", null);
      return;
    }
    final File outputFile;
    try {
      outputFile = File.createTempFile("CAP_", ".jpg", applicationContext.getCacheDir());
    } catch (IOException e) {
      result.error("FileError", e.getMessage(), null);
      return;
    }
    ImageCapture.OutputFileOptions options =
        new ImageCapture.OutputFileOptions.Builder(outputFile).build();
    imageCapture.takePicture(
        options,
        ioExecutor,
        new ImageCapture.OnImageSavedCallback() {
          @Override
          public void onImageSaved(@NonNull ImageCapture.OutputFileResults outputFileResults) {
            mainHandler.post(() -> result.success(outputFile.getAbsolutePath()));
          }

          @Override
          public void onError(@NonNull ImageCaptureException exception) {
            //noinspection ResultOfMethodCallIgnored
            outputFile.delete();
            mainHandler.post(
                () -> result.error("CaptureError", exception.getMessage(), null));
          }
        });
  }

  public void pausePreview() {
    isPreviewPaused.set(true);
    setAnalysisPaused(true);
    if (cameraProvider != null && preview != null) {
      try {
        cameraProvider.unbind(preview);
      } catch (Exception ignored) {
      }
    }
  }

  public void resumePreview() {
    isPreviewPaused.set(false);
    setAnalysisPaused(false);
    if (cameraProvider != null && activity instanceof LifecycleOwner && preview != null) {
      try {
        List<UseCase> toBind = new ArrayList<>();
        if (!cameraProvider.isBound(preview)) toBind.add(preview);
        if (imageCapture != null && !cameraProvider.isBound(imageCapture)) toBind.add(imageCapture);
        if (imageAnalysis != null && !cameraProvider.isBound(imageAnalysis)) {
          toBind.add(imageAnalysis);
        }
        if (!toBind.isEmpty()) {
          CameraSelector selector =
              currentCameraSelector != null
                  ? currentCameraSelector
                  : (isFrontFacing
                      ? CameraSelector.DEFAULT_FRONT_CAMERA
                      : CameraSelector.DEFAULT_BACK_CAMERA);
          camera =
              cameraProvider.bindToLifecycle(
                  (LifecycleOwner) activity, selector, toBind.toArray(new UseCase[0]));
        }
      } catch (Exception ignored) {
      }
    }
  }

  public void setFocusAndExposurePoint(float screenX, float screenY) {
    if (camera == null) return;
    lastManualFocusTimeMs = SystemClock.elapsedRealtime();
    triggerHardwareFocusAndMetering(screenX, screenY, 0.18f, 3L);
  }

  private void triggerSmartFaceAutoFocus(float normX, float normY) {
    if (!enableFaceAutoFocus || camera == null) return;
    long now = SystemClock.elapsedRealtime();
    if (now - lastManualFocusTimeMs < 4000L || now - lastAutoFaceFocusTimeMs < 2500L) {
      return;
    }

    float displayX = isFrontFacing ? (1.0f - normX) : normX;
    float displayY = normY;

    float dx = displayX - lastFocusedFaceX;
    float dy = displayY - lastFocusedFaceY;
    float distSq = dx * dx + dy * dy;

    if (lastFocusedFaceX < 0f || distSq > 0.02f) {
      lastAutoFaceFocusTimeMs = now;
      lastFocusedFaceX = displayX;
      lastFocusedFaceY = displayY;
      mainHandler.post(() -> triggerHardwareFocusAndMetering(displayX, displayY, 0.25f, 3L));
    }
  }

  private void triggerHardwareFocusAndMetering(
      float displayX, float displayY, float areaSize, long autoCancelSeconds) {
    if (camera == null) return;
    try {
      Display display = getDefaultDisplay();
      if (display == null) return;

      DisplayOrientedMeteringPointFactory factory =
          new DisplayOrientedMeteringPointFactory(
              display, camera.getCameraInfo(), 1.0f, 1.0f);
      MeteringPoint point = factory.createPoint(displayX, displayY, areaSize);
      FocusMeteringAction action =
          new FocusMeteringAction.Builder(
                  point, FocusMeteringAction.FLAG_AF | FocusMeteringAction.FLAG_AE)
              .setAutoCancelDuration(autoCancelSeconds, TimeUnit.SECONDS)
              .build();
      camera.getCameraControl().startFocusAndMetering(action);
    } catch (Exception ignored) {
    }
  }

  public void setExposureOffset(double offsetEv) {
    if (camera == null) return;
    try {
      ExposureState state = camera.getCameraInfo().getExposureState();
      if (!state.isExposureCompensationSupported()) return;
      double step = state.getExposureCompensationStep().doubleValue();
      if (step <= 0) return;
      Range<Integer> range = state.getExposureCompensationRange();
      int index = (int) Math.round(offsetEv / step);
      index = Math.max(range.getLower(), Math.min(range.getUpper(), index));
      camera.getCameraControl().setExposureCompensationIndex(index);
    } catch (Exception ignored) {
    }
  }

  public void setFocusMode(@NonNull String mode) {
    if (camera == null) return;
    try {
      if ("auto".equalsIgnoreCase(mode)) {
        camera.getCameraControl().cancelFocusAndMetering();
      } else if ("locked".equalsIgnoreCase(mode)) {
        Display display = getDefaultDisplay();
        if (display == null) return;
        DisplayOrientedMeteringPointFactory factory =
            new DisplayOrientedMeteringPointFactory(
                display, camera.getCameraInfo(), 1.0f, 1.0f);
        MeteringPoint point = factory.createPoint(0.5f, 0.5f, 0.18f);
        FocusMeteringAction action =
            new FocusMeteringAction.Builder(point, FocusMeteringAction.FLAG_AF)
                .disableAutoCancel()
                .build();
        camera.getCameraControl().startFocusAndMetering(action);
      }
    } catch (Exception ignored) {
    }
  }

  public void setExposureMode(@NonNull String mode) {
    if (camera == null) return;
    try {
      if ("auto".equalsIgnoreCase(mode)) {
        camera.getCameraControl().cancelFocusAndMetering();
      } else if ("locked".equalsIgnoreCase(mode)) {
        Display display = getDefaultDisplay();
        if (display == null) return;
        DisplayOrientedMeteringPointFactory factory =
            new DisplayOrientedMeteringPointFactory(
                display, camera.getCameraInfo(), 1.0f, 1.0f);
        MeteringPoint point = factory.createPoint(0.5f, 0.5f, 0.25f);
        FocusMeteringAction action =
            new FocusMeteringAction.Builder(point, FocusMeteringAction.FLAG_AE)
                .disableAutoCancel()
                .build();
        camera.getCameraControl().startFocusAndMetering(action);
      }
    } catch (Exception ignored) {
    }
  }

  public void setFlashMode(@NonNull String flashMode) {
    if (camera == null || imageCapture == null) return;
    try {
      if ("torch".equalsIgnoreCase(flashMode)) {
        imageCapture.setFlashMode(ImageCapture.FLASH_MODE_OFF);
        camera.getCameraControl().enableTorch(true);
      } else {
        camera.getCameraControl().enableTorch(false);
        if ("auto".equalsIgnoreCase(flashMode)) {
          imageCapture.setFlashMode(ImageCapture.FLASH_MODE_AUTO);
        } else if ("always".equalsIgnoreCase(flashMode)) {
          imageCapture.setFlashMode(ImageCapture.FLASH_MODE_ON);
        } else {
          imageCapture.setFlashMode(ImageCapture.FLASH_MODE_OFF);
        }
      }
    } catch (Exception ignored) {
    }
  }

  public void setZoomLevel(float zoom) {
    if (camera == null) return;
    try {
      ZoomState zoomState = camera.getCameraInfo().getZoomState().getValue();
      if (zoomState != null) {
        zoom = Math.max(zoomState.getMinZoomRatio(), Math.min(zoomState.getMaxZoomRatio(), zoom));
      }
      camera.getCameraControl().setZoomRatio(zoom);
    } catch (Exception ignored) {
    }
  }

  public void setAnalysisPaused(boolean paused) {
    for (NativeFrameAnalyzer analyzer : activeAnalyzers) {
      analyzer.setPaused(paused);
    }
  }

  @SuppressWarnings("deprecation")
  @Nullable
  private Display getDefaultDisplay() {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && activity != null) {
      Display display = activity.getDisplay();
      if (display != null) {
        return display;
      }
    }
    Context ctx = activity != null ? activity : applicationContext;
    WindowManager wm = (WindowManager) ctx.getSystemService(Context.WINDOW_SERVICE);
    return wm != null ? wm.getDefaultDisplay() : null;
  }

  private void cleanupCameraSessionOnly(boolean bumpGeneration) {
    if (bumpGeneration) {
      sessionGeneration.incrementAndGet();
    }
    BurstRequest pending = pendingBurstRequest.getAndSet(null);
    if (pending != null) {
      mainHandler.post(
          () -> pending.result.error("Disposed", "Camera session disposed during capture", null));
    }
    for (NativeFrameAnalyzer analyzer : activeAnalyzers) {
      analyzer.close();
    }
    activeAnalyzers.clear();
    if (imageAnalysis != null) {
      imageAnalysis.clearAnalyzer();
      imageAnalysis = null;
    }
    if (cameraProvider != null) {
      try {
        cameraProvider.unbindAll();
      } catch (Exception ignored) {
      }
    }
    if (surfaceProducer != null) {
      try {
        surfaceProducer.release();
      } catch (Exception ignored) {
      }
      surfaceProducer = null;
    }
    camera = null;
    preview = null;
    imageCapture = null;
    if (bumpGeneration) {
      currentCameraSelector = null;
      currentAspectRatioStrategy = null;
    }
  }

  public void dispose() {
    cleanupCameraSessionOnly(true);
  }

  public void shutdownExecutors() {
    dispose();
    analysisExecutor.shutdownNow();
    ioExecutor.shutdownNow();
  }
}
