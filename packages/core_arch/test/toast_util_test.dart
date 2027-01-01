import 'package:core_arch/core_arch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    ToastUtil.dismiss();
    ToastUtil.resetConfig();
  });

  Widget buildTestApp({Widget? home}) {
    return MaterialApp(
      navigatorKey: ToastUtil.navigatorKey,
      scaffoldMessengerKey: ToastUtil.messengerKey,
      home: home ??
          Scaffold(
            body: const Center(child: Text('Home')),
            floatingActionButton: FloatingActionButton(
              onPressed: () {},
              child: const Icon(Icons.add),
            ),
          ),
    );
  }

  group('ToastUtil (Root Overlay)', () {
    testWidgets('renders in root Overlay and auto-dismisses after duration', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestApp());

      ToastUtil.success(
        'Saved successfully',
        duration: const Duration(milliseconds: 800),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Saved successfully'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();

      expect(find.text('Saved successfully'), findsNothing);
    });

    testWidgets('replaces previous toast cleanly without stacking', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestApp());

      ToastUtil.info('First toast');
      await tester.pump();
      expect(find.text('First toast'), findsOneWidget);

      ToastUtil.error('Second error toast');
      await tester.pump();

      expect(find.text('First toast'), findsNothing);
      expect(find.text('Second error toast'), findsOneWidget);
      expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);

      ToastUtil.dismiss();
      await tester.pump();
      expect(find.text('Second error toast'), findsNothing);
    });

    testWidgets('supports isError compatibility parameter and action button', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestApp());
      var actionPressed = false;

      ToastUtil.show(
        'Item deleted',
        isError: true,
        actionLabel: 'Undo',
        onAction: () => actionPressed = true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Item deleted'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(actionPressed, isTrue);
      expect(find.text('Item deleted'), findsNothing);
    });

    testWidgets('supports custom ToastConfig styleResolver and builder', (
      tester,
    ) async {
      ToastUtil.configure(
        ToastConfig(
          position: ToastPosition.bottom,
          enableHaptics: false,
          builder: (context, payload, dismiss) {
            return Container(
              key: const Key('custom-toast'),
              padding: const EdgeInsets.all(12),
              color: Colors.indigo,
              child: Text('CUSTOM: ${payload.message}'),
            );
          },
        ),
      );

      await tester.pumpWidget(buildTestApp());

      ToastUtil.warning('Custom styled');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byKey(const Key('custom-toast')), findsOneWidget);
      expect(find.text('CUSTOM: Custom styled'), findsOneWidget);

      ToastUtil.dismiss();
      await tester.pump();
    });

    testWidgets('falls back to ScaffoldMessenger when navigatorKey is unset', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          scaffoldMessengerKey: ToastUtil.messengerKey,
          home: const Scaffold(body: Center(child: Text('Fallback Home'))),
        ),
      );

      ToastUtil.show('Fallback message');
      await tester.pump();

      expect(find.text('Fallback message'), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
    });
  });
}
