import '../models/web_pay_models.dart';

/// Provider-specific Web overlay checkout adapter interface.
///
/// Keeping Creem and Paddle behind separate adapters ensures both can be
/// initialized and invoked simultaneously inside the same Flutter Web app
/// without colliding state or callbacks.
abstract class WebPayAdapter {
  /// Provider handled by this adapter.
  WebPayProvider get provider;

  /// Whether this adapter has been initialized successfully.
  bool get isInitialized;

  /// Initializes the underlying JS SDK bridge for this provider.
  Future<void> initialize(WebPayConfig config);

  /// Opens the provider's top-level overlay modal checkout.
  Future<WebCheckoutOutcome> openCheckout(
    WebCheckoutSession session,
    WebPayConfig config,
  );

  /// Closes any active overlay modal owned by this provider and clears state.
  void dispose();
}
