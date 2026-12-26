import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import '../models/web_pay_models.dart';

/// Platform bridge abstraction for invoking `window.CorePayWebBridge`.
abstract class WebCheckoutBridge {
  Future<void> initCreem({
    required String bridgeName,
    required CreemWebConfig config,
  });

  Future<void> initPaddle({
    required String bridgeName,
    required PaddleWebConfig config,
  });

  Future<WebCheckoutOutcome> openCreemCheckout({
    required String bridgeName,
    required WebCheckoutSession session,
    required CreemWebConfig config,
  });

  Future<WebCheckoutOutcome> openPaddleCheckout({
    required String bridgeName,
    required WebCheckoutSession session,
    required PaddleWebConfig config,
  });

  void closeCheckout({
    required String bridgeName,
    required WebPayProvider provider,
  });
}

/// Creates the browser `dart:js_interop` implementation of [WebCheckoutBridge].
WebCheckoutBridge createWebCheckoutBridge() => _JsWebCheckoutBridge();

class _JsWebCheckoutBridge implements WebCheckoutBridge {
  JSObject _requireBridge(String bridgeName) {
    final raw = globalContext.getProperty(bridgeName.toJS);
    if (raw == null || raw.isUndefinedOrNull) {
      throw StateError(
        'window.$bridgeName is not loaded. '
        'Inject core_pay_bridge.js in web/index.html (see core_pay_web README).',
      );
    }
    return raw as JSObject;
  }

  @override
  Future<void> initCreem({
    required String bridgeName,
    required CreemWebConfig config,
  }) async {
    final bridge = _requireBridge(bridgeName);
    final payload = <String, dynamic>{
      'testMode': config.testMode,
      if (config.theme != null) 'theme': config.theme,
      if (config.successUrl != null) 'successUrl': config.successUrl,
    }.jsify()!;
    final result = bridge.callMethod<JSAny?>('initCreem'.toJS, payload);
    if (result != null && result.isA<JSPromise>()) {
      await (result as JSPromise<JSAny?>).toDart;
    }
  }

  @override
  Future<void> initPaddle({
    required String bridgeName,
    required PaddleWebConfig config,
  }) async {
    final token = config.clientToken;
    if (token == null || token.isEmpty) {
      return;
    }
    final bridge = _requireBridge(bridgeName);
    final payload = <String, dynamic>{
      'clientToken': token,
      'sandbox': config.sandbox,
      if (config.theme != null) 'theme': config.theme,
      if (config.locale != null) 'locale': config.locale,
      if (config.variant != null) 'variant': config.variant,
    }.jsify()!;
    final result = bridge.callMethod<JSAny?>('initPaddle'.toJS, payload);
    if (result != null && result.isA<JSPromise>()) {
      await (result as JSPromise<JSAny?>).toDart;
    }
  }

  @override
  Future<WebCheckoutOutcome> openCreemCheckout({
    required String bridgeName,
    required WebCheckoutSession session,
    required CreemWebConfig config,
  }) async {
    try {
      final bridge = _requireBridge(bridgeName);
      final payload = <String, dynamic>{
        if (session.checkoutId != null && session.checkoutId!.isNotEmpty)
          'checkoutId': session.checkoutId,
        if (session.checkoutUrl != null && session.checkoutUrl!.isNotEmpty)
          'checkoutUrl': session.checkoutUrl,
        if (session.customerEmail != null && session.customerEmail!.isNotEmpty)
          'customerEmail': session.customerEmail,
        if (session.successUrl != null && session.successUrl!.isNotEmpty)
          'successUrl': session.successUrl,
        if (config.successUrl != null &&
            (session.successUrl == null || session.successUrl!.isEmpty))
          'successUrl': config.successUrl,
        if (config.theme != null) 'theme': config.theme,
        'testMode': config.testMode,
        if (session.customData.isNotEmpty) 'customData': session.customData,
      }.jsify()!;

      final rawResult = bridge.callMethod<JSAny?>(
        'openCreemCheckout'.toJS,
        payload,
      );
      if (rawResult == null || !rawResult.isA<JSPromise>()) {
        return _parseOutcome(rawResult?.dartify(), fallbackLabel: 'Creem');
      }
      final dartValue = (await (rawResult as JSPromise<JSAny?>).toDart)?.dartify();
      return _parseOutcome(dartValue, fallbackLabel: 'Creem');
    } catch (e) {
      return WebCheckoutOutcome.failed('Creem checkout error: $e');
    }
  }

  @override
  Future<WebCheckoutOutcome> openPaddleCheckout({
    required String bridgeName,
    required WebCheckoutSession session,
    required PaddleWebConfig config,
  }) async {
    try {
      final bridge = _requireBridge(bridgeName);
      final payload = <String, dynamic>{
        if (session.transactionId != null && session.transactionId!.isNotEmpty)
          'transactionId': session.transactionId,
        if (session.items != null && session.items!.isNotEmpty)
          'items': session.items,
        if (session.customerEmail != null && session.customerEmail!.isNotEmpty)
          'customerEmail': session.customerEmail,
        if (session.successUrl != null && session.successUrl!.isNotEmpty)
          'successUrl': session.successUrl,
        if (config.theme != null) 'theme': config.theme,
        if (config.locale != null) 'locale': config.locale,
        if (config.variant != null) 'variant': config.variant,
        if (session.customData.isNotEmpty) 'customData': session.customData,
      }.jsify()!;

      final rawResult = bridge.callMethod<JSAny?>(
        'openPaddleCheckout'.toJS,
        payload,
      );
      if (rawResult == null || !rawResult.isA<JSPromise>()) {
        return _parseOutcome(rawResult?.dartify(), fallbackLabel: 'Paddle');
      }
      final dartValue = (await (rawResult as JSPromise<JSAny?>).toDart)?.dartify();
      return _parseOutcome(dartValue, fallbackLabel: 'Paddle');
    } catch (e) {
      return WebCheckoutOutcome.failed('Paddle checkout error: $e');
    }
  }

  @override
  void closeCheckout({
    required String bridgeName,
    required WebPayProvider provider,
  }) {
    try {
      final raw = globalContext.getProperty(bridgeName.toJS);
      if (raw == null || raw.isUndefinedOrNull || !raw.isA<JSObject>()) return;
      final bridge = raw as JSObject;
      if (!bridge.hasProperty('closeCheckout'.toJS).toDart) return;
      bridge.callMethod<JSAny?>('closeCheckout'.toJS, provider.name.toJS);
    } catch (_) {}
  }

  static String? _nonEmptyString(Object? value) {
    if (value == null) return null;
    final str = value.toString().trim();
    return str.isEmpty ? null : str;
  }

  WebCheckoutOutcome _parseOutcome(
    Object? raw, {
    required String fallbackLabel,
  }) {
    if (raw is! Map) {
      return WebCheckoutOutcome.failed(
        '$fallbackLabel bridge returned an invalid response.',
      );
    }
    final status = _nonEmptyString(raw['status'])?.toLowerCase();
    final transactionId = _nonEmptyString(raw['transactionId']) ??
        _nonEmptyString(raw['checkoutId']);
    final message = _nonEmptyString(raw['errorMessage']) ??
        _nonEmptyString(raw['message']);

    switch (status) {
      case 'completed':
      case 'success':
        return WebCheckoutOutcome.completed(transactionId: transactionId);
      case 'cancelled':
      case 'closed':
        return WebCheckoutOutcome.cancelled(errorMessage: message);
      case 'failed':
      case 'error':
        return WebCheckoutOutcome.failed(
          message ?? '$fallbackLabel checkout failed.',
        );
      default:
        return WebCheckoutOutcome.failed(
          '$fallbackLabel bridge returned unknown status: $status',
        );
    }
  }
}
