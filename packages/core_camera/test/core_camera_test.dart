import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import 'package:core_camera/core_camera.dart';
import 'package:flutter/painting.dart' show BoxFit;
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
