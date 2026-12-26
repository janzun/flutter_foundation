import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../engine/camera_controller.dart';
import '../model/camera_types.dart';
import 'core_camera_preview.dart';

/// 对焦指示器状态
class FocusIndicatorState {
  final Offset position;
  final bool isVisible;
  final bool isLocked;

  const FocusIndicatorState({
    required this.position,
    required this.isVisible,
    this.isLocked = false,
  });
}

/// 曝光滑块状态
class ExposureSliderState {
  final Offset anchorPosition;
  final double offset;
  final double minOffset;
  final double maxOffset;
  final bool isVisible;

  const ExposureSliderState({
    required this.anchorPosition,
    required this.offset,
    required this.minOffset,
    required this.maxOffset,
    required this.isVisible,
  });
}

typedef FocusIndicatorBuilder = Widget Function(
  BuildContext context,
  FocusIndicatorState state,
);

typedef ExposureSliderBuilder = Widget Function(
  BuildContext context,
  ExposureSliderState state,
  ValueChanged<double> onChanged,
);

typedef ShutterFlashBuilder = Widget Function(
  BuildContext context,
  bool isFlashing,
);

typedef ViewportOverlayBuilder = Widget Function(
  BuildContext context,
  Size viewportSize,
);

/// 通用可定制相机取景器外壳 (2.0.0)
///
/// 职责边界：
/// - 内置防变形纹理预览、双指对数变焦、点击对焦测光框、曝光滑动条与快门闪光反馈
/// - 所有默认交互 UI 均支持通过 Builder 完全覆盖
/// - 不内置任何业务相关 UI，业务叠加层通过 [overlayBuilder] 外部传入
class CoreCameraViewport extends StatefulWidget {
  final CameraController controller;
  final CameraAspectRatio? aspectRatio;
  final bool enablePinchToZoom;
  final bool enableTapToFocus;
  final bool enableExposureSlider;
  final FocusIndicatorBuilder? focusIndicatorBuilder;
  final ExposureSliderBuilder? exposureSliderBuilder;
  final ShutterFlashBuilder? shutterFlashBuilder;
  final ViewportOverlayBuilder? overlayBuilder;

  const CoreCameraViewport({
    super.key,
    required this.controller,
    this.aspectRatio,
    this.enablePinchToZoom = true,
    this.enableTapToFocus = true,
    this.enableExposureSlider = true,
    this.focusIndicatorBuilder,
    this.exposureSliderBuilder,
    this.shutterFlashBuilder,
    this.overlayBuilder,
  });

  @override
  State<CoreCameraViewport> createState() => _CoreCameraViewportState();
}

class _CoreCameraViewportState extends State<CoreCameraViewport> {
  double _baseZoom = 1.0;
  Offset _focusPoint = Offset.zero;
  bool _showFocusControls = false;
  bool _isFlashing = false;
  bool _wasTakingPicture = false;
  Timer? _hideControlsTimer;
  Timer? _shutterFlashTimer;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant CoreCameraViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
  }

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    _shutterFlashTimer?.cancel();
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    final isTaking = widget.controller.value.isTakingPicture;
    if (isTaking && !_wasTakingPicture) {
      _triggerShutterFlash();
    }
    _wasTakingPicture = isTaking;
  }

  void _triggerShutterFlash() {
    if (!mounted) return;
    _shutterFlashTimer?.cancel();
    setState(() => _isFlashing = true);
    _shutterFlashTimer = Timer(const Duration(milliseconds: 85), () {
      if (mounted) {
        setState(() => _isFlashing = false);
      }
    });
  }

  void _scheduleHideControls() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _showFocusControls = false);
      }
    });
  }

  void _handleTapDown(TapDownDetails details, Size viewportSize) {
    if (!widget.enableTapToFocus || viewportSize.isEmpty) return;
    final local = details.localPosition;
    final normX = (local.dx / viewportSize.width).clamp(0.0, 1.0);
    final normY = (local.dy / viewportSize.height).clamp(0.0, 1.0);

    widget.controller.setFocusAndExposurePoint(Offset(normX, normY));
    setState(() {
      _focusPoint = local;
      _showFocusControls = true;
    });
    _scheduleHideControls();
  }

  void _handleScaleStart(ScaleStartDetails details) {
    if (!widget.enablePinchToZoom) return;
    _baseZoom = widget.controller.value.zoomLevel;
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    if (!widget.enablePinchToZoom || details.pointerCount < 2) return;
    final caps = widget.controller.value.capabilities;
    if (caps.minZoom <= 0 || caps.maxZoom <= caps.minZoom) return;

    // 对数曲线映射：消除前段太慢、后段太窜的生硬感
    final double logMin = math.log(caps.minZoom);
    final double logMax = math.log(caps.maxZoom);
    final double logBase = math.log(_baseZoom.clamp(caps.minZoom, caps.maxZoom));
    final double nextLog =
        (logBase + math.log(details.scale.clamp(0.2, 5.0))).clamp(logMin, logMax);
    final double targetZoom = math.exp(nextLog);
    widget.controller.setZoomLevel(targetZoom);
  }

  @override
  Widget build(BuildContext context) {
    return CoreCameraPreview(
      widget.controller,
      aspectRatio: widget.aspectRatio,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
          return ValueListenableBuilder<CameraValue>(
            valueListenable: widget.controller,
            builder: (context, value, _) {
              final caps = value.capabilities;
              final focusState = FocusIndicatorState(
                position: _focusPoint,
                isVisible: _showFocusControls,
                isLocked: value.focusMode == FocusMode.locked,
              );
              final exposureState = ExposureSliderState(
                anchorPosition: _focusPoint,
                offset: value.exposureOffset,
                minOffset: caps.minExposureOffset,
                maxOffset: caps.maxExposureOffset,
                isVisible: _showFocusControls &&
                    widget.enableExposureSlider &&
                    caps.maxExposureOffset > caps.minExposureOffset,
              );

              return GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTapDown: (d) => _handleTapDown(d, viewportSize),
                onScaleStart: _handleScaleStart,
                onScaleUpdate: _handleScaleUpdate,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (widget.overlayBuilder != null)
                      widget.overlayBuilder!(context, viewportSize),

                    if (widget.focusIndicatorBuilder != null)
                      widget.focusIndicatorBuilder!(context, focusState)
                    else if (focusState.isVisible)
                      _DefaultFocusReticle(state: focusState),

                    if (widget.exposureSliderBuilder != null)
                      widget.exposureSliderBuilder!(
                        context,
                        exposureState,
                        (v) {
                          widget.controller.setExposureOffset(v);
                          _scheduleHideControls();
                        },
                      )
                    else if (exposureState.isVisible)
                      _DefaultExposureSlider(
                        state: exposureState,
                        viewportSize: viewportSize,
                        onChanged: (v) {
                          widget.controller.setExposureOffset(v);
                          _scheduleHideControls();
                        },
                      ),

                    if (widget.shutterFlashBuilder != null)
                      widget.shutterFlashBuilder!(context, _isFlashing)
                    else if (_isFlashing)
                      const IgnorePointer(
                        child: ColoredBox(color: Color(0x66000000)),
                      ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _DefaultFocusReticle extends StatelessWidget {
  final FocusIndicatorState state;

  const _DefaultFocusReticle({required this.state});

  @override
  Widget build(BuildContext context) {
    const double size = 68.0;
    return Positioned(
      left: state.position.dx - size / 2,
      top: state.position.dy - size / 2,
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 1.25, end: 1.0),
          duration: const Duration(milliseconds: 180),
          builder: (context, scale, child) {
            return Transform.scale(scale: scale, child: child);
          },
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              border: Border.all(
                color: state.isLocked ? const Color(0xFFFFD60A) : Colors.white,
                width: 1.6,
              ),
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      ),
    );
  }
}

class _DefaultExposureSlider extends StatelessWidget {
  final ExposureSliderState state;
  final Size viewportSize;
  final ValueChanged<double> onChanged;

  const _DefaultExposureSlider({
    required this.state,
    required this.viewportSize,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    if (viewportSize.width < 48.0 || viewportSize.height < 64.0) {
      return const SizedBox.shrink();
    }
    final double sliderHeight = math.min(130.0, viewportSize.height - 32.0);
    final double maxLeft = math.max(8.0, viewportSize.width - 40.0);
    final double maxTop = math.max(16.0, viewportSize.height - sliderHeight - 16.0);
    final bool placeLeft = state.anchorPosition.dx > viewportSize.width - 72;
    final double left = placeLeft
        ? (state.anchorPosition.dx - 64).clamp(8.0, maxLeft)
        : (state.anchorPosition.dx + 44).clamp(8.0, maxLeft);
    final double top =
        (state.anchorPosition.dy - sliderHeight / 2).clamp(16.0, maxTop);

    return Positioned(
      left: left,
      top: top,
      height: sliderHeight,
      width: 32,
      child: RotatedBox(
        quarterTurns: 3,
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 2.0,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            activeTrackColor: const Color(0xFFFFD60A),
            inactiveTrackColor: Colors.white38,
            thumbColor: const Color(0xFFFFD60A),
          ),
          child: Slider(
            value: state.offset.clamp(state.minOffset, state.maxOffset),
            min: state.minOffset,
            max: state.maxOffset,
            onChanged: onChanged,
          ),
        ),
      ),
    );
  }
}
