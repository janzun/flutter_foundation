package com.core.camera.analyzer;

import android.graphics.Point;
import android.graphics.Rect;
import android.media.Image;
import android.os.SystemClock;
import androidx.annotation.NonNull;
import androidx.annotation.OptIn;
import androidx.camera.core.ExperimentalGetImage;
import androidx.camera.core.ImageProxy;
import com.google.mlkit.vision.barcode.BarcodeScanner;
import com.google.mlkit.vision.barcode.BarcodeScannerOptions;
import com.google.mlkit.vision.barcode.BarcodeScanning;
import com.google.mlkit.vision.barcode.common.Barcode;
import com.google.mlkit.vision.common.InputImage;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * 基于 Google ML Kit 的硬件零拷贝多码扫描分析器。
 * 支持通过 coreCamera.barcodeScanning=none|bundled|unbundled 按需裁剪依赖。
 */
public class MlKitBarcodeAnalyzer implements NativeFrameAnalyzer {
  private static final long THROTTLE_INTERVAL_MS = 100L; // 约 10 FPS

  private static volatile Boolean mlKitAvailable;
  private final BarcodeScanner scanner;
  private final AtomicBoolean isProcessing = new AtomicBoolean(false);
  private volatile boolean isPaused = false;
  private volatile boolean isClosed = false;
  private volatile long lastAnalyzeTimeMs = 0L;

  public static boolean isAvailable() {
    Boolean cached = mlKitAvailable;
    if (cached != null) {
      return cached;
    }
    boolean available;
    try {
      Class.forName("com.google.mlkit.vision.barcode.BarcodeScanning");
      available = true;
    } catch (Throwable ignored) {
      available = false;
    }
    mlKitAvailable = available;
    return available;
  }

  public MlKitBarcodeAnalyzer() {
    BarcodeScannerOptions options =
        new BarcodeScannerOptions.Builder()
            .setBarcodeFormats(Barcode.FORMAT_ALL_FORMATS)
            .build();
    this.scanner = BarcodeScanning.getClient(options);
  }

  @Override
  public boolean canAnalyzeNow() {
    if (isClosed || isPaused || isProcessing.get()) {
      return false;
    }
    long now = SystemClock.elapsedRealtime();
    return (now - lastAnalyzeTimeMs) >= THROTTLE_INTERVAL_MS;
  }

  @OptIn(markerClass = ExperimentalGetImage.class)
  @Override
  public void analyze(
      @NonNull ImageProxy imageProxy,
      @NonNull ResultCallback callback,
      @NonNull Runnable onComplete) {
    if (!canAnalyzeNow() || !isProcessing.compareAndSet(false, true)) {
      onComplete.run();
      return;
    }

    Image mediaImage = imageProxy.getImage();
    if (mediaImage == null) {
      isProcessing.set(false);
      onComplete.run();
      return;
    }

    lastAnalyzeTimeMs = SystemClock.elapsedRealtime();
    int rotationDegrees = imageProxy.getImageInfo().getRotationDegrees();
    int rawWidth = imageProxy.getWidth();
    int rawHeight = imageProxy.getHeight();
    boolean isRotated = (rotationDegrees == 90 || rotationDegrees == 270);
    double uprightWidth = isRotated ? rawHeight : rawWidth;
    double uprightHeight = isRotated ? rawWidth : rawHeight;

    final InputImage inputImage;
    try {
      inputImage = InputImage.fromMediaImage(mediaImage, rotationDegrees);
      scanner
          .process(inputImage)
          .addOnSuccessListener(
              barcodes -> {
                if (isClosed) return;
                List<Map<String, Object>> serialized = new ArrayList<>(barcodes.size());
                for (Barcode barcode : barcodes) {
                  String rawValue = barcode.getRawValue();
                  if (rawValue == null || rawValue.isEmpty()) continue;

                  Rect box = barcode.getBoundingBox();
                  Map<String, Object> item = new HashMap<>(8);
                  item.put("rawValue", rawValue);
                  if (barcode.getDisplayValue() != null) {
                    item.put("displayValue", barcode.getDisplayValue());
                  }
                  item.put("format", formatToString(barcode.getFormat()));
                  if (box != null) {
                    item.put("left", (double) box.left);
                    item.put("top", (double) box.top);
                    item.put("right", (double) box.right);
                    item.put("bottom", (double) box.bottom);
                  }

                  Point[] corners = barcode.getCornerPoints();
                  if (corners != null && corners.length > 0) {
                    List<Map<String, Object>> cornerList = new ArrayList<>(corners.length);
                    for (Point pt : corners) {
                      Map<String, Object> ptMap = new HashMap<>(2);
                      ptMap.put("x", (double) pt.x);
                      ptMap.put("y", (double) pt.y);
                      cornerList.add(ptMap);
                    }
                    item.put("corners", cornerList);
                  }
                  serialized.add(item);
                }

                Map<String, Object> payload = new HashMap<>(5);
                payload.put("type", "barcode");
                payload.put("frameWidth", uprightWidth);
                payload.put("frameHeight", uprightHeight);
                payload.put("timestampMs", System.currentTimeMillis());
                payload.put("barcodes", serialized);
                callback.onAnalysisResult(payload);
              })
          .addOnCompleteListener(
              task -> {
                isProcessing.set(false);
                onComplete.run();
              });
    } catch (Exception e) {
      isProcessing.set(false);
      onComplete.run();
    }
  }

  @Override
  public void setPaused(boolean paused) {
    this.isPaused = paused;
  }

  @Override
  public void close() {
    isClosed = true;
    try {
      scanner.close();
    } catch (Exception ignored) {
    }
  }

  private static String formatToString(int format) {
    switch (format) {
      case Barcode.FORMAT_QR_CODE:
        return "qr";
      case Barcode.FORMAT_EAN_13:
        return "ean13";
      case Barcode.FORMAT_EAN_8:
        return "ean8";
      case Barcode.FORMAT_CODE_128:
        return "code128";
      case Barcode.FORMAT_CODE_39:
        return "code39";
      case Barcode.FORMAT_UPC_A:
        return "upca";
      case Barcode.FORMAT_UPC_E:
        return "upce";
      case Barcode.FORMAT_DATA_MATRIX:
        return "dataMatrix";
      case Barcode.FORMAT_PDF417:
        return "pdf417";
      case Barcode.FORMAT_AZTEC:
        return "aztec";
      default:
        return "unknown";
    }
  }
}
