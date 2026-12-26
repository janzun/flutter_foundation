package com.core.camera.media;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.ImageFormat;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.YuvImage;
import android.os.Build;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.camera.core.ImageProxy;
import androidx.exifinterface.media.ExifInterface;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.lang.ref.SoftReference;
import java.nio.ByteBuffer;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

/**
 * 原生后台媒体加工引擎（运行在独立 IO 线程）。
 *
 * <p>职责：
 * 1. YUV_420_888 / JPEG 帧高速解码与方向矫正
 * 2. 按目标画幅比例（如 1:1 / 4:3 / 16:9）居中裁剪
 * 3. 双尺寸并发缩放输出（主图 + 缩略图）
 * 4. 自定义图片水印合成（支持固定路径内存缓存复用与透明 PNG 字节流）
 */
public final class NativeMediaProcessor {
  private static final Map<String, SoftReference<Bitmap>> watermarkCache = new ConcurrentHashMap<>();

  private NativeMediaProcessor() {}

  /**
   * 处理轨道 A（YUV_420_888 预览/分析帧）或 JPEG ImageProxy，并落盘返回结果 Map。
   * 注意：本方法负责在解码完成后立即关闭 imageProxy。
   */
  @NonNull
  public static Map<String, Object> processImageProxy(
      @NonNull Context context,
      @NonNull ImageProxy imageProxy,
      @NonNull String aspectRatioStr,
      @Nullable Map<String, Object> options)
      throws IOException {
    Bitmap decoded = null;
    try {
      int format = imageProxy.getFormat();
      int rotationDegrees = imageProxy.getImageInfo().getRotationDegrees();
      if (format == ImageFormat.JPEG) {
        ByteBuffer buffer = imageProxy.getPlanes()[0].getBuffer();
        byte[] bytes = new byte[buffer.remaining()];
        buffer.get(bytes);
        decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.length);
        int exifRot = readExifRotation(bytes);
        if (exifRot != 0) {
          rotationDegrees = exifRot;
        }
      } else {
        byte[] nv21 = yuv420888ToNv21(imageProxy);
        YuvImage yuvImage =
            new YuvImage(nv21, ImageFormat.NV21, imageProxy.getWidth(), imageProxy.getHeight(), null);
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        yuvImage.compressToJpeg(
            new Rect(0, 0, imageProxy.getWidth(), imageProxy.getHeight()), 100, out);
        byte[] jpegBytes = out.toByteArray();
        decoded = BitmapFactory.decodeByteArray(jpegBytes, 0, jpegBytes.length);
      }

      if (decoded == null) {
        throw new IOException("Failed to decode frame into Bitmap");
      }

      if (rotationDegrees != 0) {
        Bitmap rotated = rotateBitmap(decoded, rotationDegrees);
        if (rotated != decoded) {
          decoded.recycle();
          decoded = rotated;
        }
      }

      return processBitmapAndSave(context, decoded, aspectRatioStr, options);
    } finally {
      imageProxy.close();
      if (decoded != null && !decoded.isRecycled()) {
        decoded.recycle();
      }
    }
  }

  /**
   * 处理已落盘的 JPEG 文件（用于轨道 B ZSL 拍照后按需裁剪/压缩/水印）。
   */
  @NonNull
  public static Map<String, Object> processFileAndSave(
      @NonNull Context context,
      @NonNull File sourceFile,
      @NonNull String aspectRatioStr,
      @Nullable Map<String, Object> options)
      throws IOException {
    Bitmap decoded = BitmapFactory.decodeFile(sourceFile.getAbsolutePath());
    if (decoded == null) {
      throw new IOException("Failed to decode captured file: " + sourceFile.getAbsolutePath());
    }
    try {
      ExifInterface exif = new ExifInterface(sourceFile.getAbsolutePath());
      int orientation =
          exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL);
      Bitmap oriented = applyExifOrientation(decoded, orientation);
      if (oriented != decoded) {
        decoded.recycle();
        decoded = oriented;
      }
      Map<String, Object> result = processBitmapAndSave(context, decoded, aspectRatioStr, options);
      // 清理临时源文件
      //noinspection ResultOfMethodCallIgnored
      sourceFile.delete();
      return result;
    } finally {
      if (!decoded.isRecycled()) {
        decoded.recycle();
      }
    }
  }

  @SuppressWarnings("unchecked")
  @NonNull
  private static Map<String, Object> processBitmapAndSave(
      @NonNull Context context,
      @NonNull Bitmap sourceBitmap,
      @NonNull String aspectRatioStr,
      @Nullable Map<String, Object> options)
      throws IOException {
    Bitmap mainBitmap = sourceBitmap;
    Bitmap thumbBitmap = null;
    try {
      boolean cropToAspectRatio =
          options == null || !Boolean.FALSE.equals(options.get("cropToAspectRatio"));
      if (cropToAspectRatio) {
        Bitmap cropped = cropToTargetAspect(mainBitmap, aspectRatioStr);
        if (cropped != mainBitmap) {
          mainBitmap = cropped;
        }
      }

      int quality = 92;
      String formatStr = "jpeg";
      Integer archiveMaxSide = null;
      Integer thumbnailMaxSide = null;
      Map<String, Object> watermarkMap = null;

      if (options != null) {
        Object q = options.get("quality");
        if (q instanceof Number) quality = Math.max(1, Math.min(100, ((Number) q).intValue()));
        Object f = options.get("format");
        if (f != null) formatStr = f.toString();
        Object aMax = options.get("archiveMaxSide");
        if (aMax instanceof Number) archiveMaxSide = ((Number) aMax).intValue();
        Object tMax = options.get("thumbnailMaxSide");
        if (tMax instanceof Number) thumbnailMaxSide = ((Number) tMax).intValue();
        Object wm = options.get("watermark");
        if (wm instanceof Map) watermarkMap = (Map<String, Object>) wm;
      }

      if (archiveMaxSide != null && archiveMaxSide > 0) {
        Bitmap scaled = resizeMaxSide(mainBitmap, archiveMaxSide);
        if (scaled != mainBitmap) {
          if (mainBitmap != sourceBitmap && !mainBitmap.isRecycled()) mainBitmap.recycle();
          mainBitmap = scaled;
        }
      }

      boolean applyWatermarkToThumb =
          watermarkMap != null && Boolean.TRUE.equals(watermarkMap.get("applyToThumbnail"));

      if (thumbnailMaxSide != null && thumbnailMaxSide > 0) {
        if (applyWatermarkToThumb && watermarkMap != null) {
          Bitmap watermarkedMain = applyWatermarkCopy(mainBitmap, watermarkMap, true);
          if (watermarkedMain != mainBitmap) {
            if (mainBitmap != sourceBitmap && !mainBitmap.isRecycled()) mainBitmap.recycle();
            mainBitmap = watermarkedMain;
          }
          thumbBitmap = resizeMaxSide(mainBitmap, thumbnailMaxSide);
        } else {
          thumbBitmap = resizeMaxSide(mainBitmap, thumbnailMaxSide);
          if (watermarkMap != null) {
            // 若 thumbBitmap 与 mainBitmap 指向同一对象，必须强制拷贝防误污染缩略图或回收崩溃
            boolean allowMutateInPlace = (thumbBitmap != mainBitmap);
            Bitmap watermarkedMain =
                applyWatermarkCopy(mainBitmap, watermarkMap, allowMutateInPlace);
            if (watermarkedMain != mainBitmap) {
              if (mainBitmap != sourceBitmap
                  && mainBitmap != thumbBitmap
                  && !mainBitmap.isRecycled()) {
                mainBitmap.recycle();
              }
              mainBitmap = watermarkedMain;
            }
          }
        }
      } else if (watermarkMap != null) {
        Bitmap watermarkedMain = applyWatermarkCopy(mainBitmap, watermarkMap, true);
        if (watermarkedMain != mainBitmap) {
          if (mainBitmap != sourceBitmap && !mainBitmap.isRecycled()) mainBitmap.recycle();
          mainBitmap = watermarkedMain;
        }
      }

      String ext = "webp".equalsIgnoreCase(formatStr) ? ".webp" : ".jpg";
      Bitmap.CompressFormat compressFormat = resolveCompressFormat(formatStr);

      File cacheDir = context.getCacheDir();
      File mainFile = new File(cacheDir, "CAP_" + UUID.randomUUID() + ext);
      writeBitmapToFile(mainBitmap, mainFile, compressFormat, quality);

      String thumbPath = null;
      if (thumbBitmap != null) {
        File thumbFile = new File(cacheDir, "THUMB_" + UUID.randomUUID() + ext);
        writeBitmapToFile(thumbBitmap, thumbFile, compressFormat, Math.min(quality, 85));
        thumbPath = thumbFile.getAbsolutePath();
      }

      int outWidth = mainBitmap.getWidth();
      int outHeight = mainBitmap.getHeight();

      Map<String, Object> result = new HashMap<>(4);
      result.put("mainPath", mainFile.getAbsolutePath());
      if (thumbPath != null) {
        result.put("thumbnailPath", thumbPath);
      }
      result.put("width", outWidth);
      result.put("height", outHeight);
      return result;
    } finally {
      if (thumbBitmap != null
          && thumbBitmap != mainBitmap
          && thumbBitmap != sourceBitmap
          && !thumbBitmap.isRecycled()) {
        thumbBitmap.recycle();
      }
      if (mainBitmap != sourceBitmap && !mainBitmap.isRecycled()) {
        mainBitmap.recycle();
      }
    }
  }

  @NonNull
  private static Bitmap applyWatermarkCopy(
      @NonNull Bitmap baseBitmap,
      @NonNull Map<String, Object> watermarkMap,
      boolean allowMutateInPlace) {
    final boolean isEphemeralBytes = watermarkMap.get("imageBytes") instanceof byte[];
    Bitmap wmBitmap = loadWatermarkBitmap(watermarkMap);
    if (wmBitmap == null || wmBitmap.getWidth() <= 0 || wmBitmap.getHeight() <= 0) {
      if (isEphemeralBytes && wmBitmap != null && !wmBitmap.isRecycled()) {
        wmBitmap.recycle();
      }
      return baseBitmap;
    }

    try {
      Bitmap mutable =
          (allowMutateInPlace && baseBitmap.isMutable())
              ? baseBitmap
              : baseBitmap.copy(Bitmap.Config.ARGB_8888, true);
      if (mutable == null) return baseBitmap;

      String alignment =
          watermarkMap.get("alignment") != null
              ? watermarkMap.get("alignment").toString()
              : "bottomRight";
      float widthFraction =
          watermarkMap.get("widthFraction") instanceof Number
              ? ((Number) watermarkMap.get("widthFraction")).floatValue()
              : 0.25f;
      float marginFraction =
          watermarkMap.get("marginFraction") instanceof Number
              ? ((Number) watermarkMap.get("marginFraction")).floatValue()
              : 0.03f;
      float opacity =
          watermarkMap.get("opacity") instanceof Number
              ? ((Number) watermarkMap.get("opacity")).floatValue()
              : 1.0f;

      int targetW = Math.max(1, Math.round(mutable.getWidth() * widthFraction));
      int targetH =
          Math.max(1, Math.round(targetW * ((float) wmBitmap.getHeight() / wmBitmap.getWidth())));
      int margin = Math.round(Math.min(mutable.getWidth(), mutable.getHeight()) * marginFraction);

      int left;
      int top;
      switch (alignment) {
        case "topLeft":
          left = margin;
          top = margin;
          break;
        case "topRight":
          left = mutable.getWidth() - targetW - margin;
          top = margin;
          break;
        case "bottomLeft":
          left = margin;
          top = mutable.getHeight() - targetH - margin;
          break;
        case "center":
          left = (mutable.getWidth() - targetW) / 2;
          top = (mutable.getHeight() - targetH) / 2;
          break;
        case "bottomRight":
        default:
          left = mutable.getWidth() - targetW - margin;
          top = mutable.getHeight() - targetH - margin;
          break;
      }

      Canvas canvas = new Canvas(mutable);
      Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
      paint.setAlpha(Math.max(0, Math.min(255, Math.round(opacity * 255))));
      Rect dst = new Rect(left, top, left + targetW, top + targetH);
      canvas.drawBitmap(wmBitmap, null, dst, paint);
      return mutable;
    } finally {
      if (isEphemeralBytes && !wmBitmap.isRecycled()) {
        wmBitmap.recycle();
      }
    }
  }

  @Nullable
  private static Bitmap loadWatermarkBitmap(@NonNull Map<String, Object> watermarkMap) {
    Object bytesObj = watermarkMap.get("imageBytes");
    if (bytesObj instanceof byte[]) {
      byte[] bytes = (byte[]) bytesObj;
      if (bytes.length > 0) {
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.length);
      }
    }
    Object pathObj = watermarkMap.get("imagePath");
    if (pathObj != null) {
      String path = pathObj.toString();
      SoftReference<Bitmap> cached = watermarkCache.get(path);
      if (cached != null) {
        Bitmap bmp = cached.get();
        if (bmp != null && !bmp.isRecycled()) {
          return bmp;
        }
      }
      Bitmap decoded = BitmapFactory.decodeFile(path);
      if (decoded != null) {
        watermarkCache.put(path, new SoftReference<>(decoded));
      }
      return decoded;
    }
    return null;
  }

  @NonNull
  private static Bitmap cropToTargetAspect(@NonNull Bitmap src, @NonNull String aspectRatioStr) {
    if (!"1:1".equals(aspectRatioStr)) {
      return src;
    }
    int w = src.getWidth();
    int h = src.getHeight();
    int size = Math.min(w, h);
    if (size <= 0 || (w == size && h == size)) {
      return src;
    }
    int x = (w - size) / 2;
    int y = (h - size) / 2;
    return Bitmap.createBitmap(src, x, y, size, size);
  }

  @NonNull
  private static Bitmap resizeMaxSide(@NonNull Bitmap src, int maxSide) {
    int w = src.getWidth();
    int h = src.getHeight();
    int currentMax = Math.max(w, h);
    if (currentMax <= maxSide || maxSide <= 0) {
      return src;
    }
    float scale = (float) maxSide / currentMax;
    int newW = Math.max(1, Math.round(w * scale));
    int newH = Math.max(1, Math.round(h * scale));
    return Bitmap.createScaledBitmap(src, newW, newH, true);
  }

  @NonNull
  private static Bitmap rotateBitmap(@NonNull Bitmap src, int degrees) {
    Matrix matrix = new Matrix();
    matrix.postRotate(degrees);
    return Bitmap.createBitmap(src, 0, 0, src.getWidth(), src.getHeight(), matrix, true);
  }

  @NonNull
  private static Bitmap applyExifOrientation(@NonNull Bitmap src, int orientation) {
    Matrix matrix = new Matrix();
    switch (orientation) {
      case ExifInterface.ORIENTATION_FLIP_HORIZONTAL:
        matrix.setScale(-1f, 1f);
        break;
      case ExifInterface.ORIENTATION_ROTATE_180:
        matrix.setRotate(180f);
        break;
      case ExifInterface.ORIENTATION_FLIP_VERTICAL:
        matrix.setRotate(180f);
        matrix.postScale(-1f, 1f);
        break;
      case ExifInterface.ORIENTATION_TRANSPOSE:
        matrix.setRotate(90f);
        matrix.postScale(-1f, 1f);
        break;
      case ExifInterface.ORIENTATION_ROTATE_90:
        matrix.setRotate(90f);
        break;
      case ExifInterface.ORIENTATION_TRANSVERSE:
        matrix.setRotate(-90f);
        matrix.postScale(-1f, 1f);
        break;
      case ExifInterface.ORIENTATION_ROTATE_270:
        matrix.setRotate(270f);
        break;
      default:
        return src;
    }
    return Bitmap.createBitmap(src, 0, 0, src.getWidth(), src.getHeight(), matrix, true);
  }

  private static void writeBitmapToFile(
      @NonNull Bitmap bitmap,
      @NonNull File file,
      @NonNull Bitmap.CompressFormat format,
      int quality)
      throws IOException {
    try (FileOutputStream fos = new FileOutputStream(file)) {
      if (!bitmap.compress(format, quality, fos)) {
        throw new IOException("Bitmap compress failed for: " + file.getAbsolutePath());
      }
    }
  }

  @SuppressWarnings("deprecation")
  private static Bitmap.CompressFormat resolveCompressFormat(@NonNull String formatStr) {
    if ("webp".equalsIgnoreCase(formatStr)) {
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
        return Bitmap.CompressFormat.WEBP_LOSSY;
      }
      return Bitmap.CompressFormat.WEBP;
    }
    return Bitmap.CompressFormat.JPEG;
  }

  private static int readExifRotation(@NonNull byte[] jpegBytes) {
    try {
      ExifInterface exif = new ExifInterface(new ByteArrayInputStream(jpegBytes));
      int orientation =
          exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL);
      return exifOrientationToDegrees(orientation);
    } catch (IOException e) {
      return 0;
    }
  }

  private static int exifOrientationToDegrees(int orientation) {
    switch (orientation) {
      case ExifInterface.ORIENTATION_ROTATE_90:
        return 90;
      case ExifInterface.ORIENTATION_ROTATE_180:
        return 180;
      case ExifInterface.ORIENTATION_ROTATE_270:
        return 270;
      default:
        return 0;
    }
  }

  @NonNull
  private static byte[] yuv420888ToNv21(@NonNull ImageProxy image) {
    int width = image.getWidth();
    int height = image.getHeight();
    int ySize = width * height;
    int uvSize = width * height / 2;
    byte[] nv21 = new byte[ySize + uvSize];

    ImageProxy.PlaneProxy yPlane = image.getPlanes()[0];
    ImageProxy.PlaneProxy uPlane = image.getPlanes()[1];
    ImageProxy.PlaneProxy vPlane = image.getPlanes()[2];

    ByteBuffer yBuffer = yPlane.getBuffer();
    ByteBuffer uBuffer = uPlane.getBuffer();
    ByteBuffer vBuffer = vPlane.getBuffer();

    int yLimit = yBuffer.limit();
    int yRowStride = yPlane.getRowStride();
    int yPixelStride = yPlane.getPixelStride();
    int pos = 0;
    for (int row = 0; row < height; row++) {
      int rowStart = row * yRowStride;
      if (yPixelStride == 1 && rowStart + width <= yLimit) {
        yBuffer.position(rowStart);
        yBuffer.get(nv21, pos, width);
        pos += width;
      } else {
        for (int col = 0; col < width; col++) {
          int idx = rowStart + col * yPixelStride;
          nv21[pos++] = idx < yLimit ? yBuffer.get(idx) : 0;
        }
      }
    }

    int uvHeight = height / 2;
    int uvWidth = width / 2;
    int uLimit = uBuffer.limit();
    int vLimit = vBuffer.limit();
    int uRowStride = uPlane.getRowStride();
    int uPixelStride = uPlane.getPixelStride();
    int vRowStride = vPlane.getRowStride();
    int vPixelStride = vPlane.getPixelStride();

    for (int row = 0; row < uvHeight; row++) {
      int uRowStart = row * uRowStride;
      int vRowStart = row * vRowStride;
      for (int col = 0; col < uvWidth; col++) {
        int vIdx = vRowStart + col * vPixelStride;
        int uIdx = uRowStart + col * uPixelStride;
        if (pos + 1 < nv21.length) {
          nv21[pos++] = vIdx < vLimit ? vBuffer.get(vIdx) : (byte) 128;
          nv21[pos++] = uIdx < uLimit ? uBuffer.get(uIdx) : (byte) 128;
        }
      }
    }
    return nv21;
  }
}
