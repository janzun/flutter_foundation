import 'package:core_pay_base/core_pay_base.dart';

/// Supported Web overlay payment providers.
enum WebPayProvider {
  /// Creem hosted/embed overlay checkout.
  creem,

  /// Paddle Billing v2 overlay checkout.
  paddle;

  /// Parses a provider name (case-insensitive) from `store_params['provider']`.
  static WebPayProvider? tryParse(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'creem':
        return WebPayProvider.creem;
      case 'paddle':
        return WebPayProvider.paddle;
      default:
        return null;
    }
  }
}

/// Request payload passed to the backend Cloudflare Worker (`api_hub`)
/// checkout session creator.
class WebCheckoutRequest {
  /// Resolved payment provider for this product.
  final WebPayProvider provider;

  /// Application UUID registered in `common.apps`.
  final String appId;

  /// Product selected by the user.
  final ProductInfo product;

  /// Current Supabase user ID, if signed in.
  final String? userId;

  /// Current Supabase access token (JWT) for Worker authentication.
  final String? accessToken;

  /// Optional customer email to prefill in the checkout overlay.
  final String? customerEmail;

  /// Extra metadata forwarded to the backend so webhooks can reconcile cleanly.
  final Map<String, dynamic> metadata;

  /// Whether sandbox/test mode (`common_test`) is active.
  final bool debug;

  const WebCheckoutRequest({
    required this.provider,
    required this.appId,
    required this.product,
    this.userId,
    this.accessToken,
    this.customerEmail,
    this.metadata = const <String, dynamic>{},
    this.debug = false,
  });

  /// Serializes this request to a JSON map suitable for a Cloudflare Worker POST body.
  Map<String, dynamic> toJson() => <String, dynamic>{
        'provider': provider.name,
        'app_id': appId,
        'product_code': product.code,
        'store_product_id': product.storeProductId,
        if (userId != null && userId!.isNotEmpty) 'user_id': userId,
        if (customerEmail != null && customerEmail!.isNotEmpty)
          'customer_email': customerEmail,
        'debug': debug,
        if (metadata.isNotEmpty) 'metadata': metadata,
      };
}

/// Checkout session returned by the backend Cloudflare Worker (`api_hub`).
class WebCheckoutSession {
  /// Provider that owns this checkout session.
  final WebPayProvider provider;

  /// Creem checkout ID (`checkout_id`), if provided.
  final String? checkoutId;

  /// Creem hosted/embed checkout URL (`checkout_url`), if provided.
  final String? checkoutUrl;

  /// Paddle Billing transaction ID (`transaction_id`), if provided.
  final String? transactionId;

  /// Optional Paddle price items fallback when not using a pre-created `transaction_id`.
  final List<Map<String, dynamic>>? items;

  /// Optional customer email to prefill in the overlay.
  final String? customerEmail;

  /// Optional success URL used by hosted/overlay redirects.
  final String? successUrl;

  /// Custom data passed through to the provider webhook.
  final Map<String, dynamic> customData;

  /// Optional raw backend response payload.
  final Map<String, dynamic> rawResponse;

  const WebCheckoutSession({
    required this.provider,
    this.checkoutId,
    this.checkoutUrl,
    this.transactionId,
    this.items,
    this.customerEmail,
    this.successUrl,
    this.customData = const <String, dynamic>{},
    this.rawResponse = const <String, dynamic>{},
  });

  /// Convenience constructor for parsing a standard Worker JSON response.
  factory WebCheckoutSession.fromJson(
    Map<String, dynamic> json, {
    required WebPayProvider provider,
  }) {
    final data = json['data'] is Map
        ? Map<String, dynamic>.from(json['data'] as Map)
        : json;
    final rawItems = data['items'];
    return WebCheckoutSession(
      provider: WebPayProvider.tryParse(data['provider'] as String?) ?? provider,
      checkoutId: (data['checkout_id'] as String?)?.trim(),
      checkoutUrl: (data['checkout_url'] as String?)?.trim(),
      transactionId: (data['transaction_id'] as String?)?.trim(),
      items: rawItems is List
          ? rawItems
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : null,
      customerEmail: (data['customer_email'] as String?)?.trim(),
      successUrl: (data['success_url'] as String?)?.trim(),
      customData: data['custom_data'] is Map
          ? Map<String, dynamic>.from(data['custom_data'] as Map)
          : const <String, dynamic>{},
      rawResponse: json,
    );
  }
}

/// Terminal outcome reported by the browser JS overlay bridge.
enum WebCheckoutOutcomeStatus {
  /// Provider overlay emitted a payment completed event.
  completed,

  /// User closed or cancelled the overlay before completing payment.
  cancelled,

  /// Overlay failed to open or emitted a payment error.
  failed,
}

/// Normalized result returned by [CreemWebAdapter] / [PaddleWebAdapter].
class WebCheckoutOutcome {
  /// Outcome status from the JS overlay.
  final WebCheckoutOutcomeStatus status;

  /// Transaction or checkout ID returned by the JS SDK, if available.
  final String? transactionId;

  /// Human-readable error message when [status] is [WebCheckoutOutcomeStatus.failed].
  final String? errorMessage;

  const WebCheckoutOutcome({
    required this.status,
    this.transactionId,
    this.errorMessage,
  });

  factory WebCheckoutOutcome.completed({String? transactionId}) =>
      WebCheckoutOutcome(
        status: WebCheckoutOutcomeStatus.completed,
        transactionId: transactionId,
      );

  factory WebCheckoutOutcome.cancelled({String? errorMessage}) =>
      WebCheckoutOutcome(
        status: WebCheckoutOutcomeStatus.cancelled,
        errorMessage: errorMessage ?? 'User cancelled checkout',
      );

  factory WebCheckoutOutcome.failed(String errorMessage) => WebCheckoutOutcome(
        status: WebCheckoutOutcomeStatus.failed,
        errorMessage: errorMessage,
      );
}

/// Reserved callback that calls the `api_hub` Cloudflare Worker to create a checkout session.
typedef WebCheckoutSessionCreator = Future<WebCheckoutSession> Function(
  WebCheckoutRequest request,
);

/// Callback that verifies whether the user's entitlement has been provisioned by the webhook.
typedef WebEntitlementChecker = Future<bool> Function(
  ProductInfo? product,
  WebCheckoutOutcome outcome,
);

/// Optional Creem-specific Web configuration.
class CreemWebConfig {
  /// Whether Creem test mode should be passed to the JS bridge.
  final bool testMode;

  /// Optional theme hint (`'light'`, `'dark'`, `'system'`) for the overlay modal.
  final String? theme;

  /// Optional default success redirect URL.
  final String? successUrl;

  const CreemWebConfig({
    this.testMode = false,
    this.theme,
    this.successUrl,
  });
}

/// Optional Paddle Billing v2-specific Web configuration.
class PaddleWebConfig {
  /// Paddle client-side token (`test_...` or `live_...`).
  ///
  /// Safe to expose on the client; never pass a Paddle server API key here.
  final String? clientToken;

  /// Whether to run `Paddle.Environment.set('sandbox')`.
  final bool sandbox;

  /// Optional overlay theme (`'light'` or `'dark'`).
  final String? theme;

  /// Optional locale hint (e.g. `'en'`, `'zh-CN'`).
  final String? locale;

  /// Optional overlay variant (`'one-page'` or `'multi-page'`).
  final String? variant;

  const PaddleWebConfig({
    this.clientToken,
    this.sandbox = false,
    this.theme,
    this.locale,
    this.variant,
  });
}

/// Unified configuration for [WebPayService], allowing Creem and Paddle to coexist independently.
class WebPayConfig {
  /// Default provider used when `product.storeParams['provider']` is absent.
  final WebPayProvider defaultProvider;

  /// Optional Creem overlay configuration.
  final CreemWebConfig? creem;

  /// Optional Paddle Billing v2 overlay configuration.
  final PaddleWebConfig? paddle;

  /// Optional reserved Cloudflare Worker (`api_hub`) checkout session creator.
  ///
  /// When omitted, `purchase()` returns [PayResult.failed] with a clear message
  /// until the backend order endpoint is wired.
  final WebCheckoutSessionCreator? sessionCreator;

  /// Optional custom entitlement verification callback executed after checkout completion.
  ///
  /// When omitted, [WebPayService] queries `common.user_entitlements` (or `common_test`)
  /// using the active Supabase user.
  final WebEntitlementChecker? entitlementChecker;

  /// Interval between entitlement verification attempts after JS reports completion.
  final Duration entitlementPollInterval;

  /// Maximum duration to wait for webhook entitlement provisioning before returning [PayStatus.pending].
  final Duration entitlementPollTimeout;

  /// Optional global name override for the JS bridge object on `window`.
  final String jsBridgeName;

  const WebPayConfig({
    this.defaultProvider = WebPayProvider.creem,
    this.creem,
    this.paddle,
    this.sessionCreator,
    this.entitlementChecker,
    this.entitlementPollInterval = const Duration(milliseconds: 1500),
    this.entitlementPollTimeout = const Duration(seconds: 15),
    this.jsBridgeName = 'CorePayWebBridge',
  });
}
