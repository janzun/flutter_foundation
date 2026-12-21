import '../models/web_pay_models.dart';

/// Platform bridge abstraction for invoking `window.CorePayWebBridge`.
///
/// The actual browser implementation lives in `web_checkout_bridge_web.dart`
/// and is selected automatically via conditional export on Web platforms.
abstract class WebCheckoutBridge {
  /// Initializes the Creem bridge module (safe no-op if not configured).
  Future<void> initCreem({
    required String bridgeName,
    required CreemWebConfig config,
  });

  /// Initializes the Paddle Billing v2 SDK via the JS bridge.
  Future<void> initPaddle({
    required String bridgeName,
    required PaddleWebConfig config,
  });

  /// Opens the Creem top-level overlay modal checkout.
  Future<WebCheckoutOutcome> openCreemCheckout({
    required String bridgeName,
    required WebCheckoutSession session,
    required CreemWebConfig config,
  });

  /// Opens the Paddle Billing v2 top-level overlay modal checkout.
  Future<WebCheckoutOutcome> openPaddleCheckout({
    required String bridgeName,
    required WebCheckoutSession session,
    required PaddleWebConfig config,
  });

  /// Closes any active overlay modal owned by [provider], if supported.
  void closeCheckout({
    required String bridgeName,
    required WebPayProvider provider,
  });
}

/// Creates the platform-appropriate [WebCheckoutBridge] instance.
WebCheckoutBridge createWebCheckoutBridge() => _StubWebCheckoutBridge();

class _StubWebCheckoutBridge implements WebCheckoutBridge {
  @override
  Future<void> initCreem({
    required String bridgeName,
    required CreemWebConfig config,
  }) async {}

  @override
  Future<void> initPaddle({
    required String bridgeName,
    required PaddleWebConfig config,
  }) async {}

  @override
  Future<WebCheckoutOutcome> openCreemCheckout({
    required String bridgeName,
    required WebCheckoutSession session,
    required CreemWebConfig config,
  }) async =>
      WebCheckoutOutcome.failed(
        'Creem web checkout is only supported on Flutter Web.',
      );

  @override
  Future<WebCheckoutOutcome> openPaddleCheckout({
    required String bridgeName,
    required WebCheckoutSession session,
    required PaddleWebConfig config,
  }) async =>
      WebCheckoutOutcome.failed(
        'Paddle web checkout is only supported on Flutter Web.',
      );

  @override
  void closeCheckout({
    required String bridgeName,
    required WebPayProvider provider,
  }) {}
}
