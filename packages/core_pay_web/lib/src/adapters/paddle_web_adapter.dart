import '../bridge/web_checkout_bridge.dart';
import '../models/web_pay_models.dart';
import 'web_pay_adapter.dart';

/// Paddle Billing v2 Web overlay checkout adapter backed by `window.CorePayWebBridge`.
class PaddleWebAdapter implements WebPayAdapter {
  final WebCheckoutBridge _bridge;
  String _bridgeName = 'CorePayWebBridge';
  bool _initialized = false;

  PaddleWebAdapter({WebCheckoutBridge? bridge})
      : _bridge = bridge ?? createWebCheckoutBridge();

  @override
  WebPayProvider get provider => WebPayProvider.paddle;

  @override
  bool get isInitialized => _initialized;

  @override
  Future<void> initialize(WebPayConfig config) async {
    _bridgeName = config.jsBridgeName;
    final paddleConfig = config.paddle ?? const PaddleWebConfig();
    final token = paddleConfig.clientToken;
    if (token == null || token.isEmpty) {
      _initialized = false;
      return;
    }
    await _bridge.initPaddle(bridgeName: _bridgeName, config: paddleConfig);
    _initialized = true;
  }

  @override
  Future<WebCheckoutOutcome> openCheckout(
    WebCheckoutSession session,
    WebPayConfig config,
  ) async {
    final hasTransaction =
        session.transactionId != null && session.transactionId!.isNotEmpty;
    final hasItems = session.items != null && session.items!.isNotEmpty;
    if (!hasTransaction && !hasItems) {
      return WebCheckoutOutcome.failed(
        'Paddle checkout session requires either transactionId or items.',
      );
    }
    return _bridge.openPaddleCheckout(
      bridgeName: config.jsBridgeName,
      session: session,
      config: config.paddle ?? const PaddleWebConfig(),
    );
  }

  @override
  void dispose() {
    _bridge.closeCheckout(
      bridgeName: _bridgeName,
      provider: WebPayProvider.paddle,
    );
    _initialized = false;
  }
}
