package com.core.camera;

import android.Manifest;
import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.provider.Settings;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.core.app.ActivityCompat;
import androidx.core.content.ContextCompat;
import com.core.camera.analyzer.MlKitFaceAnalyzer;
import com.core.camera.analyzer.NativeFrameAnalyzer;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;
import java.io.File;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;

/**
 * CoreCamera Flutter 插件主入口 (2.0.0)。
 */
public class CoreCameraPlugin
    implements FlutterPlugin,
        ActivityAware,
        MethodChannel.MethodCallHandler,
        EventChannel.StreamHandler,
        PluginRegistry.RequestPermissionsResultListener {

  private static final String METHOD_CHANNEL_NAME = "com.core.camera/methods";
  private static final String ANALYSIS_EVENT_CHANNEL_NAME = "com.core.camera/analysis_events";
  private static final int REQUEST_CAMERA_PERMISSION_CODE = 9421;

  @Nullable private Context applicationContext;
  @Nullable private Activity activity;
  @Nullable private ActivityPluginBinding activityBinding;
  @Nullable private MethodChannel methodChannel;
  @Nullable private EventChannel analysisEventChannel;
  @Nullable private EventChannel.EventSink analysisEventSink;
  @Nullable private CameraXEngine engine;
  @Nullable private MethodChannel.Result pendingPermissionResult;

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    this.applicationContext = binding.getApplicationContext();
    engine = new CameraXEngine(applicationContext, binding.getTextureRegistry());
    engine.setAnalysisResultListener(
        new NativeFrameAnalyzer.ResultCallback() {
          @Override
          public void onAnalysisResult(@NonNull Map<String, Object> resultData) {
            if (analysisEventSink != null) {
              analysisEventSink.success(resultData);
            }
          }

          @Override
          public void onFaceCenterForAutoFocus(float normX, float normY) {
            // Handled inside CameraXEngine
          }
        });

    methodChannel = new MethodChannel(binding.getBinaryMessenger(), METHOD_CHANNEL_NAME);
    methodChannel.setMethodCallHandler(this);

    analysisEventChannel =
        new EventChannel(binding.getBinaryMessenger(), ANALYSIS_EVENT_CHANNEL_NAME);
    analysisEventChannel.setStreamHandler(this);
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    if (pendingPermissionResult != null) {
      MethodChannel.Result res = pendingPermissionResult;
      pendingPermissionResult = null;
      res.error("EngineDetached", "Plugin detached while permission request was pending", null);
    }
    analysisEventSink = null;
    if (methodChannel != null) {
      methodChannel.setMethodCallHandler(null);
      methodChannel = null;
    }
    if (analysisEventChannel != null) {
      analysisEventChannel.setStreamHandler(null);
      analysisEventChannel = null;
    }
    if (engine != null) {
      engine.shutdownExecutors();
      engine = null;
    }
  }

  @Override
  public void onAttachedToActivity(@NonNull ActivityPluginBinding binding) {
    attachActivity(binding);
  }

  @Override
  public void onDetachedFromActivityForConfigChanges() {
    detachActivity();
  }

  @Override
  public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding binding) {
    attachActivity(binding);
  }

  @Override
  public void onDetachedFromActivity() {
    detachActivity();
  }

  private void attachActivity(@NonNull ActivityPluginBinding binding) {
    this.activity = binding.getActivity();
    this.activityBinding = binding;
    binding.addRequestPermissionsResultListener(this);
    if (engine != null) {
      engine.setActivity(activity);
    }
  }

  private void detachActivity() {
    if (pendingPermissionResult != null) {
      MethodChannel.Result res = pendingPermissionResult;
      pendingPermissionResult = null;
      res.error("ActivityDetached", "Activity detached before permission result arrived", null);
    }
    if (activityBinding != null) {
      activityBinding.removeRequestPermissionsResultListener(this);
      activityBinding = null;
    }
    this.activity = null;
    if (engine != null) {
      engine.setActivity(null);
    }
  }

  @Override
  public void onListen(Object arguments, EventChannel.EventSink events) {
    this.analysisEventSink = events;
  }

  @Override
  public void onCancel(Object arguments) {
    this.analysisEventSink = null;
  }

  @Override
  public boolean onRequestPermissionsResult(
      int requestCode, @NonNull String[] permissions, @NonNull int[] grantResults) {
    if (requestCode != REQUEST_CAMERA_PERMISSION_CODE || pendingPermissionResult == null) {
      return false;
    }
    MethodChannel.Result res = pendingPermissionResult;
    pendingPermissionResult = null;
    if (grantResults.length > 0 && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
      res.success("granted");
    } else if (activity != null
        && !ActivityCompat.shouldShowRequestPermissionRationale(
            activity, Manifest.permission.CAMERA)) {
      res.success("permanentlyDenied");
    } else {
      res.success("denied");
    }
    return true;
  }

  @SuppressWarnings("unchecked")
  @Override
  public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    switch (call.method) {
      case "checkPermission":
        handleCheckPermission(result);
        return;
      case "requestPermission":
        handleRequestPermission(result);
        return;
      case "openAppSettings":
        handleOpenAppSettings(result);
        return;
      case "detectFacesFromFile":
        handleDetectFacesFromFile(call, result);
        return;
      case "detectFacesFromBytes":
        handleDetectFacesFromBytes(call, result);
        return;
      default:
        break;
    }

    if (engine == null) {
      result.error("EngineNull", "CameraXEngine is not attached", null);
      return;
    }

    switch (call.method) {
      case "availableCameras":
        engine.getAvailableCameras(result);
        break;

      case "initialize":
        {
          String cameraName = call.argument("cameraName");
          String lensDirection = call.argument("lensDirection");
          String aspectRatio = call.argument("aspectRatio");
          List<String> analyzers = call.argument("analyzers");
          if (analyzers == null) {
            String legacyMode = call.argument("analyzerMode");
            analyzers =
                "none".equalsIgnoreCase(legacyMode)
                    ? Collections.emptyList()
                    : Collections.singletonList("faceDetection");
          }
          Boolean enableFaceAutoFocus = call.argument("enableFaceAutoFocus");
          Boolean enableBurstCapture = call.argument("enableBurstCapture");
          engine.initialize(
              cameraName != null ? cameraName : "0",
              lensDirection != null ? lensDirection : "back",
              aspectRatio != null ? aspectRatio : "4:3",
              analyzers,
              enableFaceAutoFocus == null || enableFaceAutoFocus,
              enableBurstCapture == null || enableBurstCapture,
              result);
          break;
        }

      case "getCapabilities":
        engine.getCapabilities(result);
        break;

      case "captureBurstFrame":
        {
          Map<String, Object> options = call.argument("options");
          engine.captureBurstFrame(options, result);
          break;
        }

      case "captureHighResZsl":
        {
          Map<String, Object> options = call.argument("options");
          engine.captureHighResZsl(options, result);
          break;
        }

      case "takePicture":
        engine.takePicture(result);
        break;

      case "pausePreview":
        engine.pausePreview();
        result.success(null);
        break;

      case "resumePreview":
        engine.resumePreview();
        result.success(null);
        break;

      case "setFocusAndExposurePoint":
        {
          Double x = call.argument("x");
          Double y = call.argument("y");
          if (x != null && y != null) {
            engine.setFocusAndExposurePoint(x.floatValue(), y.floatValue());
          }
          result.success(null);
          break;
        }

      case "setFocusMode":
        {
          String mode = call.argument("focusMode");
          if (mode != null) engine.setFocusMode(mode);
          result.success(null);
          break;
        }

      case "setExposureMode":
        {
          String mode = call.argument("exposureMode");
          if (mode != null) engine.setExposureMode(mode);
          result.success(null);
          break;
        }

      case "setExposureOffset":
        {
          Double offset = call.argument("offset");
          if (offset != null) engine.setExposureOffset(offset);
          result.success(null);
          break;
        }

      case "setFlashMode":
        {
          String flashMode = call.argument("flashMode");
          if (flashMode != null) engine.setFlashMode(flashMode);
          result.success(null);
          break;
        }

      case "setZoomLevel":
        {
          Double zoom = call.argument("zoom");
          if (zoom != null) engine.setZoomLevel(zoom.floatValue());
          result.success(null);
          break;
        }

      case "setAnalysisPaused":
        {
          Boolean paused = call.argument("paused");
          engine.setAnalysisPaused(paused != null && paused);
          result.success(null);
          break;
        }

      case "setAnalyzers":
        {
          List<String> analyzers = call.argument("analyzers");
          engine.setAnalyzers(analyzers != null ? analyzers : new ArrayList<>());
          result.success(null);
          break;
        }

      case "setAnalyzerMode":
        {
          String mode = call.argument("analyzerMode");
          engine.setAnalysisPaused("none".equalsIgnoreCase(mode));
          result.success(null);
          break;
        }

      case "dispose":
        engine.dispose();
        result.success(null);
        break;

      default:
        result.notImplemented();
        break;
    }
  }

  private void handleCheckPermission(@NonNull MethodChannel.Result result) {
    Context ctx = activity != null ? activity : applicationContext;
    if (ctx == null) {
      result.success("denied");
      return;
    }
    int status = ContextCompat.checkSelfPermission(ctx, Manifest.permission.CAMERA);
    result.success(status == PackageManager.PERMISSION_GRANTED ? "granted" : "denied");
  }

  private void handleRequestPermission(@NonNull MethodChannel.Result result) {
    if (activity == null) {
      handleCheckPermission(result);
      return;
    }
    if (ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA)
        == PackageManager.PERMISSION_GRANTED) {
      result.success("granted");
      return;
    }
    if (pendingPermissionResult != null) {
      result.error(
          "PermissionRequestInProgress",
          "Another camera permission request is already in progress",
          null);
      return;
    }
    pendingPermissionResult = result;
    ActivityCompat.requestPermissions(
        activity, new String[] {Manifest.permission.CAMERA}, REQUEST_CAMERA_PERMISSION_CODE);
  }

  private void handleOpenAppSettings(@NonNull MethodChannel.Result result) {
    Context ctx = activity != null ? activity : applicationContext;
    if (ctx == null) {
      result.success(false);
      return;
    }
    try {
      Intent intent = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS);
      intent.setData(Uri.fromParts("package", ctx.getPackageName(), null));
      intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
      ctx.startActivity(intent);
      result.success(true);
    } catch (Exception e) {
      result.success(false);
    }
  }

  private void handleDetectFacesFromFile(
      @NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    String filePath = call.argument("filePath");
    if (filePath == null || filePath.isEmpty()) {
      result.error("InvalidPath", "filePath is required", null);
      return;
    }
    File file = new File(filePath);
    if (!file.exists()) {
      result.error("FileNotFound", "File does not exist: " + filePath, null);
      return;
    }

    if (!MlKitFaceAnalyzer.isAvailable()) {
      result.error(
          "FACE_DETECTION_DISABLED",
          "ML Kit face detection is disabled (coreCamera.faceDetection=none)",
          null);
      return;
    }

    try {
      MlKitFaceAnalyzer.detectFacesFromFile(
          applicationContext,
          filePath,
          new MlKitFaceAnalyzer.StaticAnalysisCallback() {
            @Override
            public void onSuccess(@NonNull List<Map<String, Object>> faces) {
              result.success(faces);
            }

            @Override
            public void onError(@NonNull Throwable error) {
              result.error("AnalysisFailed", error.getMessage(), null);
            }
          });
    } catch (Exception e) {
      result.error("ImageLoadFailed", "Failed to load image: " + e.getMessage(), null);
    }
  }

  private void handleDetectFacesFromBytes(
      @NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    byte[] bytes = call.argument("bytes");
    if (bytes == null || bytes.length == 0) {
      result.error("InvalidBytes", "bytes parameter is required", null);
      return;
    }
    if (!MlKitFaceAnalyzer.isAvailable()) {
      result.error(
          "FACE_DETECTION_DISABLED",
          "ML Kit face detection is disabled (coreCamera.faceDetection=none)",
          null);
      return;
    }

    try {
      MlKitFaceAnalyzer.detectFacesFromBytes(
          bytes,
          new MlKitFaceAnalyzer.StaticAnalysisCallback() {
            @Override
            public void onSuccess(@NonNull List<Map<String, Object>> faces) {
              result.success(faces);
            }

            @Override
            public void onError(@NonNull Throwable error) {
              result.error("AnalysisFailed", error.getMessage(), null);
            }
          });
    } catch (Exception e) {
      result.error("AnalysisError", e.getMessage(), null);
    }
  }
}
