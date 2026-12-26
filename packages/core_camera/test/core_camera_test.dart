import 'dart:async';
import 'package:core_camera/core_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CoordinateMapper', () {
    test('maps normalized coordinates accurately with BoxFit.cover vertical crop', () {
      // 3:4 upright frame (480x640) inside 1:1 viewport (400x400)
      // Rendered size under cover: 400 x 533.333..., offsetY = -66.666...
      const mapper = CoordinateMapper(
        frameSize: Size(480, 640),
        viewportSize: Size(400, 400),
        fit: BoxFit.cover,
      );

      final center = mapper.mapNormalizedPoint(const Offset(0.5, 0.5));
      expect(center.dx, closeTo(200.0, 0.01));
      expect(center.dy, closeTo(200.0, 0.01));

      final topLeft = mapper.mapNormalizedPoint(const Offset(0.0, 0.0));
      expect(topLeft.dx, closeTo(0.0, 0.01));
      expect(topLeft.dy, closeTo(-66.666, 0.1));
    });

    test('applies horizontal mirror when mirrorHorizontally is true', () {
      const mapper = CoordinateMapper(
        frameSize: Size(480, 640),
        viewportSize: Size(300, 400),
        fit: BoxFit.cover,
        mirrorHorizontally: true,
      );

      final p = mapper.mapNormalizedPoint(const Offset(0.2, 0.5));
      expect(p.dx, closeTo(240.0, 0.01));
      expect(p.dy, closeTo(200.0, 0.01));
    });

    test('maps normalized rect and unmaps viewport tap point', () {
      const mapper = CoordinateMapper(
        frameSize: Size(480, 640),
        viewportSize: Size(300, 400),
      );

      final rect = mapper.mapNormalizedRect(const Rect.fromLTWH(0.1, 0.2, 0.5, 0.25));
      expect(rect.left, closeTo(30.0, 0.01));
      expect(rect.top, closeTo(80.0, 0.01));
      expect(rect.width, closeTo(150.0, 0.01));
      expect(rect.height, closeTo(100.0, 0.01));

      final tapped = mapper.unmapViewportPoint(const Offset(150, 200));
      expect(tapped.dx, closeTo(0.5, 0.01));
      expect(tapped.dy, closeTo(0.5, 0.01));
    });
  });

  group('CameraSessionGuard', () {
    test('serializes concurrent acquireAndInitialize calls', () async {
      final events = <String>[];
      final tokenA = Object();
      final tokenB = Object();

      final disposeCompleter = Completer<void>();

      final f1 = CameraSessionGuard.instance.acquireAndInitialize<void>(
        token: tokenA,
        onInitialize: () async {
          events.add('initA');
        },
        onDispose: () async {
          events.add('disposeA_start');
          await disposeCompleter.future;
          events.add('disposeA_end');
        },
      );

      final f2 = CameraSessionGuard.instance.acquireAndInitialize<void>(
        token: tokenB,
        onInitialize: () async {
          events.add('initB');
        },
        onDispose: () async {
          events.add('disposeB');
        },
      );

      // Let initA complete and disposeA start
      await f1;
      await Future<void>.delayed(Duration.zero);
      expect(events, ['initA', 'disposeA_start']);

      disposeCompleter.complete();
      await f2;
      expect(events, ['initA', 'disposeA_start', 'disposeA_end', 'initB']);

      await CameraSessionGuard.instance.releaseSession(
        token: tokenB,
        onDispose: () async => events.add('disposeB_final'),
      );
      expect(events.last, 'disposeB_final');
    });

    test('preempted old session releaseSession does not kill active new session', () async {
      final tokenA = Object();
      final tokenB = Object();
      var disposeACount = 0;
      var disposeBCount = 0;

      await CameraSessionGuard.instance.acquireAndInitialize<void>(
        token: tokenA,
        onInitialize: () async {},
        onDispose: () async => disposeACount++,
      );

      // Page B preempts Page A -> Page A disposed once
      await CameraSessionGuard.instance.acquireAndInitialize<void>(
        token: tokenB,
        onInitialize: () async {},
        onDispose: () async => disposeBCount++,
      );
      expect(disposeACount, 1);
      expect(CameraSessionGuard.instance.hasActiveSession, isTrue);

      // Later Page A widget tree disposes -> must NOT invoke onDispose or clear tokenB
      await CameraSessionGuard.instance.releaseSession(
        token: tokenA,
        onDispose: () async => disposeACount++,
      );
      expect(disposeACount, 1);
      expect(disposeBCount, 0);
      expect(CameraSessionGuard.instance.hasActiveSession, isTrue);

      // Finally Page B disposes cleanly
      await CameraSessionGuard.instance.releaseSession(
        token: tokenB,
        onDispose: () async => disposeBCount++,
      );
      expect(disposeBCount, 1);
      expect(CameraSessionGuard.instance.hasActiveSession, isFalse);
    });
  });

  group('CameraController & CoreCameraViewport Regression Tests', () {
    const methodChannel = MethodChannel('com.core.camera/methods');
    late List<String> invokedMethods;
    const backCam = CameraDescription(
      name: '0',
      lensDirection: CameraLensDirection.back,
      sensorOrientation: 90,
    );

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      invokedMethods = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (call) async {
        invokedMethods.add(call.method);
        switch (call.method) {
          case 'initialize':
            return <String, dynamic>{
              'textureId': 42,
              'previewWidth': 1440.0,
              'previewHeight': 1080.0,
              'sensorOrientation': 90,
              'handlesCropAndRotation': true,
            };
          case 'getCapabilities':
            return <String, dynamic>{
              'minZoom': 1.0,
              'maxZoom': 5.0,
              'minExposureOffset': -2.0,
              'maxExposureOffset': 2.0,
              'exposureStep': 0.25,
              'hasFlash': true,
              'hasTorch': true,
              'isZslSupported': true,
              'supportedAnalyzers': ['faceDetection', 'barcodeScanning'],
            };
          case 'captureBurstFrame':
            return <String, dynamic>{
              'mainPath': '/tmp/burst.jpg',
              'width': 1200,
              'height': 900,
            };
          case 'captureHighResZsl':
            return <String, dynamic>{
              'mainPath': '/tmp/zsl.jpg',
              'width': 4000,
              'height': 3000,
            };
          default:
            return null;
        }
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, null);
    });

    test('preempted controller resets isInitialized/textureId and late dispose does not kill new session', () async {
      final controllerA = CameraController.v2(backCam);
      final controllerB = CameraController.v2(backCam);

      await controllerA.initialize();
      expect(controllerA.value.isInitialized, isTrue);
      expect(controllerA.textureId, 42);

      // Controller B preempts A
      await controllerB.initialize();
      expect(controllerA.value.isInitialized, isFalse);
      expect(controllerA.textureId, -1);
      expect(controllerB.value.isInitialized, isTrue);

      invokedMethods.clear();
      await controllerA.dispose();
      // Must NOT send native 'dispose' for B
      expect(invokedMethods.contains('dispose'), isFalse);

      await controllerB.dispose();
      expect(invokedMethods.contains('dispose'), isTrue);
    });

    test('setAnalyzers updates controller.analyzers and captureBurstFrame rejects while paused', () async {
      final controller = CameraController.v2(backCam);
      await controller.initialize();
      expect(controller.analyzers, isEmpty);

      await controller.setAnalyzers({AnalyzerType.barcodeScanning});
      expect(controller.analyzers, {AnalyzerType.barcodeScanning});

      await controller.pausePreview();
      expect(controller.value.isPreviewPaused, isTrue);
      await expectLater(
        controller.captureBurstFrame(),
        throwsA(
          isA<CameraException>().having((e) => e.code, 'code', 'PreviewPaused'),
        ),
      );

      await controller.resumePreview();
      final res = await controller.captureBurstFrame();
      expect(res.mainPath, '/tmp/burst.jpg');

      await controller.dispose();
    });

    testWidgets('CoreCameraViewport survives tiny viewport tap and shutter flash disposal cleanly', (tester) async {
      final controller = CameraController.v2(backCam);
      await tester.runAsync(() => controller.initialize());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 36,
              height: 40,
              child: CoreCameraViewport(
                controller: controller,
                aspectRatio: CameraAspectRatio.fullScreen,
              ),
            ),
          ),
        ),
      );

      // Tapping a tiny viewport should not throw RangeError/ArgumentError in exposure slider clamp
      await tester.tap(find.byType(CoreCameraViewport));
      await tester.pump();

      // Trigger shutter flash and immediately unmount -> Timer must be cancelled with no pending timer error
      controller.value = controller.value.copyWith(isTakingPicture: true);
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      await tester.runAsync(() => controller.dispose());
    });
  });

  group('Models & Serialization', () {
    test('CameraCapabilities.fromMap parses zoom, exposure, and analyzers', () {
      final caps = CameraCapabilities.fromMap({
        'minZoom': 1.0,
        'maxZoom': 8.0,
        'minExposureOffset': -2.0,
        'maxExposureOffset': 2.0,
        'exposureStep': 0.25,
        'hasFlash': true,
        'hasTorch': true,
        'isZslSupported': true,
        'supportedAnalyzers': ['faceDetection', 'barcodeScanning'],
      });

      expect(caps.minZoom, 1.0);
      expect(caps.maxZoom, 8.0);
      expect(caps.minExposureOffset, -2.0);
      expect(caps.maxExposureOffset, 2.0);
      expect(caps.hasFlash, isTrue);
      expect(caps.isZslSupported, isTrue);
      expect(caps.supportedAnalyzers, {
        AnalyzerType.faceDetection,
        AnalyzerType.barcodeScanning,
      });
    });

    test('CaptureProcessOptions and WatermarkConfig serialize cleanly', () {
      final options = CaptureProcessOptions.burstArchive(
        watermark: WatermarkConfig(
          imageBytes: Uint8List.fromList([1, 2, 3]),
          alignment: WatermarkAlignment.bottomLeft,
          widthFraction: 0.3,
          opacity: 0.8,
          applyToThumbnail: true,
        ),
      );

      final map = options.toMap();
      expect(map['archiveMaxSide'], 1200);
      expect(map['thumbnailMaxSide'], 400);
      final wm = map['watermark'] as Map<String, dynamic>;
      expect(wm['alignment'], 'bottomLeft');
      expect(wm['widthFraction'], 0.3);
      expect(wm['opacity'], 0.8);
      expect(wm['applyToThumbnail'], isTrue);
    });

    test('BarcodeAnalysisEvent.fromMap parses barcodes and corners', () {
      final event = BarcodeAnalysisEvent.fromMap({
        'type': 'barcode',
        'frameWidth': 480.0,
        'frameHeight': 640.0,
        'timestampMs': 123456,
        'barcodes': [
          {
            'rawValue': 'BV:BOX-001',
            'format': 'qr',
            'left': 48.0,
            'top': 64.0,
            'right': 240.0,
            'bottom': 256.0,
            'corners': [
              {'x': 48.0, 'y': 64.0},
              {'x': 240.0, 'y': 64.0},
            ],
          }
        ],
      });

      expect(event.hasBarcode, isTrue);
      expect(event.barcodes.length, 1);
      final b = event.barcodes.first;
      expect(b.rawValue, 'BV:BOX-001');
      expect(b.format, 'qr');
      expect(b.normalizedBox.left, closeTo(0.1, 0.001));
      expect(b.normalizedBox.top, closeTo(0.1, 0.001));
      expect(b.normalizedCornerPoints.length, 2);
    });
  });
}
