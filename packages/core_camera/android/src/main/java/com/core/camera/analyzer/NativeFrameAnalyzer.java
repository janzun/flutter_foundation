package com.core.camera.analyzer;

import androidx.annotation.NonNull;
import androidx.camera.core.ImageProxy;
import java.util.Map;

/**
 * 可插拔原生零拷贝帧分析器统一接口。
 */
public interface NativeFrameAnalyzer {

  interface ResultCallback {
    void onAnalysisResult(@NonNull Map<String, Object> resultData);

    void onFaceCenterForAutoFocus(float normX, float normY);
  }

  /**
   * 检查当前帧是否满足该分析器的节流与空闲条件。
   * 仅在返回 true 时才会进入 analyze(...)，避免无谓消耗。
   */
  default boolean canAnalyzeNow() {
    return true;
  }

  /**
   * 处理 CameraX ImageAnalysis 帧。
   * 实现方在完成异步处理后必须调用 onComplete.run()，由外层统一归还 ImageProxy 硬件缓冲。
   */
  void analyze(
      @NonNull ImageProxy imageProxy,
      @NonNull ResultCallback callback,
      @NonNull Runnable onComplete);

  /**
   * 暂停或恢复分析。
   */
  void setPaused(boolean paused);

  /**
   * 释放底层检测器资源。
   */
  void close();
}
