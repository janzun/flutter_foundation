import '../bridge/web_checkout_bridge.dart';
import '../models/web_pay_models.dart';
import 'web_pay_adapter.dart';

/// Creem Web overlay checkout adapter backed by `window.CorePayWebBridge`.
class CreemWebAdapter implements WebPayAdapter {
  final WebCheckoutBridge _bridge;
  String _bridgeName = 'CorePayWebBridge';
  bool _initialized = false;

  CreemWebAdapter({WebCheckoutBridge? bridge})
      : _bridge = bridge ?? createWebCheckoutBridge();

  @override
  WebPayProvider get provider => WebPayProvider.creem;

  @override
  bool get isInitialized => _initialized;

  @override
  Future<void> initialize(WebPayConfig config) async {
    _bridgeName = config.jsBridgeName;
    final creemConfig = config.creem ?? const CreemWebConfig();
    await _bridge.initCreem(bridgeName: _bridgeName, config: creemConfig);
    _initialized = true;
  }

  @override
  Future<WebCheckoutOutcome> openCheckout(
    WebCheckoutSession session,
    WebPayConfig config,
  ) async {
    if ((session.checkoutUrl == null || session.checkoutUrl!.isEmpty) &&
        (session.checkoutId == null || session.checkoutId!.isEmpty)) {
      return WebCheckoutOutcome.failed(
        'Creem checkout session requires either checkoutUrl or checkoutId.',
      );
    }
    return _bridge.openCreemCheckout(
      bridgeName: config.jsBridgeName,
      session: session,
      config: config.creem ?? const CreemWebConfig(),
    );
  }

  @override
  void dispose() {
    _bridge.closeCheckout(
      bridgeName: _bridgeName,
      provider: WebPayProvider.creem,
    );
    _initialized = false;
  }
}
