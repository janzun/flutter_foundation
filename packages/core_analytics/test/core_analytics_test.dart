import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:core_analytics/analytics.dart';
import 'package:core_analytics/analytics_impl.dart';
import 'package:core_analytics/service/event_queue.dart';

AnalyticsEvent _makeEvent(String name, {Map<String, dynamic> props = const {}}) {
  return AnalyticsEvent(
    appId: 'app-1',
    eventType: EventType.action.value,
    eventName: name,
    properties: props,
    occurredTime: DateTime.utc(2026, 1, 1),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EventType Tests', () {
    test('6 standard event types match protocol', () {
      expect(EventType.lifecycle.value, 'lifecycle');
      expect(EventType.pageView.value, 'page_view');
      expect(EventType.impression.value, 'impression');
      expect(EventType.action.value, 'action');
      expect(EventType.conversion.value, 'conversion');
      expect(EventType.error.value, 'error');
    });
  });

  group('EventNames Tests', () {
    test('Standard EventNames constants match protocol', () {
      expect(EventNames.appInstall, 'app_install');
      expect(EventNames.appLaunch, 'app_launch');
      expect(EventNames.appShow, 'app_show');
      expect(EventNames.appHide, 'app_hide');
      expect(EventNames.pageView, 'page_view');
      expect(EventNames.clickPay, 'click_pay');
      expect(EventNames.paymentSuccess, 'payment_success');
    });
  });

  group('AnalyticsEvent Serialization Tests', () {
    test('AnalyticsEvent.toJson produces correct structure matching POST /v1/events schema', () {
      final now = DateTime.now().toUtc();
      final event = AnalyticsEvent(
        appId: 'test-app-uuid',
        userId: 'test-user-123',
        deviceId: 'device-abc-456',
        sessionId: 'session-xyz-789',
        eventType: EventType.action.value,
        eventName: EventNames.clickPay,
        pageName: 'HomeScreen',
        properties: {'duration': 120, 'mode': 'fast'},
        platform: 'ios',
        deviceBrand: 'Apple',
        deviceModel: 'iPhone 16 Pro',
        osVersion: 'iOS 18.2',
        appVersion: '1.0.0',
        channel: 'appstore',
        screenWidth: 1179,
        screenHeight: 2556,
        networkType: 'wifi',
        language: 'zh-CN',
        isDebug: true,
        occurredTime: now,
      );

      final json = event.toJson();

      expect(json.containsKey('id'), isFalse);
      expect(json['app_id'], 'test-app-uuid');
      expect(json['user_id'], 'test-user-123');
      expect(json['device_id'], 'device-abc-456');
      expect(json['session_id'], 'session-xyz-789');
      expect(json['event_type'], 'action');
      expect(json['event_name'], 'click_pay');
      expect(json['page_name'], 'HomeScreen');
      expect(json['properties'], {'duration': 120, 'mode': 'fast'});
      expect(json['platform'], 'ios');
      expect(json['device_brand'], 'Apple');
      expect(json['device_model'], 'iPhone 16 Pro');
      expect(json['os_version'], 'iOS 18.2');
      expect(json['app_version'], '1.0.0');
      expect(json['channel'], 'appstore');
      expect(json['screen_width'], 1179);
      expect(json['screen_height'], 2556);
      expect(json['network_type'], 'wifi');
      expect(json['language'], 'zh-CN');
      expect(json['is_debug'], isTrue);
      expect(json['occurred_time'], now.toIso8601String());
    });
  });

  group('EventQueue Robustness & Regression Tests', () {
    test('drops unserializable event without deadlocking flush', () async {
      final sentBatches = <List<dynamic>>[];
      final client = MockClient((req) async {
        sentBatches.add(jsonDecode(req.body) as List<dynamic>);
        return http.Response('', 202);
      });

      final queue = EventQueue(
        endpoint: 'https://test.janzun.com/v1/events',
        batchSize: 10,
        client: client,
      );
      addTearDown(queue.dispose);

      // Poison pill with DateTime (non-JSON-encodable)
      queue.enqueue(_makeEvent('bad_event', props: {'when': DateTime.now()}));
      queue.enqueue(_makeEvent('good_event'));

      await queue.flush(drainAll: true);
      expect(sentBatches.length, 1);
      expect((sentBatches.first.first as Map)['event_name'], 'good_event');
      expect(queue.pendingCount, 0);
    });

    test('drops 102,399-byte single event cleanly without off-by-2 deadlock', () async {
      final sentBatches = <List<dynamic>>[];
      final client = MockClient((req) async {
        sentBatches.add(jsonDecode(req.body) as List<dynamic>);
        return http.Response('', 200);
      });

      final queue = EventQueue(
        endpoint: 'https://test.janzun.com/v1/events',
        batchSize: 10,
        client: client,
      );
      addTearDown(queue.dispose);

      // Construct an event whose serialized UTF-8 byte length is exactly 102,399
      final base = _makeEvent('edge', props: {'blob': ''});
      final baseLen = utf8.encode(jsonEncode(base.toJson())).length;
      final padLen = 102399 - baseLen;
      queue.enqueue(_makeEvent('edge', props: {'blob': 'a' * padLen}));
      queue.enqueue(_makeEvent('after_edge'));

      await queue.flush(drainAll: true);
      expect(sentBatches.length, 1);
      expect((sentBatches.first.first as Map)['event_name'], 'after_edge');
      expect(queue.pendingCount, 0);
    });

    test('5xx error does not enter infinite tight spin loop; 400 drops batch', () async {
      var calls = 0;
      var statusToReturn = 500;
      final client = MockClient((req) async {
        calls++;
        return http.Response('err', statusToReturn);
      });

      final queue = EventQueue(
        endpoint: 'https://test.janzun.com/v1/events',
        batchSize: 2,
        client: client,
      );
      addTearDown(queue.dispose);

      queue.enqueue(_makeEvent('e1'));
      queue.enqueue(_makeEvent('e2'));
      queue.enqueue(_makeEvent('e3'));

      await queue.flush();
      // Should attempt only once, not spin-loop even though pendingCount >= batchSize
      expect(calls, 1);
      expect(queue.pendingCount, 3);

      // Non-retryable 400 drops the rejected batch instead of permanently blocking
      statusToReturn = 400;
      await queue.flush(drainAll: true);
      expect(queue.pendingCount, 0);
    });

    test('flush(drainAll: true) drains > 30 events across multiple batches and caps maxQueueSize', () async {
      final sentNames = <String>[];
      final client = MockClient((req) async {
        final list = jsonDecode(req.body) as List<dynamic>;
        for (final item in list) {
          sentNames.add((item as Map)['event_name'] as String);
        }
        return http.Response('', 200);
      });

      final queue = EventQueue(
        endpoint: 'https://test.janzun.com/v1/events',
        batchSize: 100,
        maxQueueSize: 40,
        client: client,
      );
      addTearDown(queue.dispose);

      for (var i = 0; i < 45; i++) {
        queue.enqueue(_makeEvent('ev_$i'));
      }
      expect(queue.pendingCount, 40);

      await queue.flush(drainAll: true);
      expect(queue.pendingCount, 0);
      expect(sentNames.length, 40);
      expect(sentNames.first, 'ev_5');
      expect(sentNames.last, 'ev_44');
    });
  });

  group('Sanitization & RouteObserver Tests', () {
    test('sanitizeErrorMessage redacts emails, Bearer tokens, and query secrets', () {
      const raw =
          'Auth failed for user@example.com with Bearer eyJhbGciOi.abc123 at https://api.test/x?token=sec123&ok=1';
      final cleaned = AnalyticsImpl.sanitizeErrorMessage(raw);
      expect(cleaned.contains('user@example.com'), isFalse);
      expect(cleaned.contains('eyJhbGciOi'), isFalse);
      expect(cleaned.contains('sec123'), isFalse);
      expect(cleaned.contains('ok=1'), isTrue);
    });

    test('AnalyticsRouteObserver maintains stack on push/pop/remove/replace and nameExtractor', () {
      final observer = AnalyticsRouteObserver(
        nameExtractor: (r) => 'custom:${r.settings.name}',
      );
      addTearDown(observer.dispose);

      final r1 = MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/home'),
        builder: (_) => const SizedBox.shrink(),
      );
      final r2 = MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/detail'),
        builder: (_) => const SizedBox.shrink(),
      );
      final r3 = MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/settings'),
        builder: (_) => const SizedBox.shrink(),
      );

      observer.didPush(r1, null);
      expect(observer.currentPage, 'custom:/home');

      observer.didPush(r2, r1);
      expect(observer.currentPage, 'custom:/detail');

      // Replacing a non-top route (r1) must not overwrite currentPage (r2)
      observer.didReplace(newRoute: r3, oldRoute: r1);
      expect(observer.currentPage, 'custom:/detail');

      // Removing top route falls back to r3
      observer.didRemove(r2, r3);
      expect(observer.currentPage, 'custom:/settings');
    });
  });
}
