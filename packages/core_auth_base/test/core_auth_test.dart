import 'package:flutter_test/flutter_test.dart';
import 'package:core_auth_base/auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('AuthResult & Models Test', () {
    test('AuthResult.success returns isSuccess == true', () {
      final res = AuthResult.success('test_data');
      expect(res.isSuccess, isTrue);
      expect(res.isFailure, isFalse);
      expect(res.code, equals(AuthErrorCode.success));
      expect(res.data, equals('test_data'));
    });

    test('AuthResult.failure returns isFailure == true and error code', () {
      final res = AuthResult<String>.failure(
        AuthErrorCode.unauthorized,
        '未登录',
      );
      expect(res.isSuccess, isFalse);
      expect(res.isFailure, isTrue);
      expect(res.code, equals(20001));
      expect(res.data, isNull);
    });

    test('UserData deserialization from minimal server JSON with entitlements', () {
      final mockJson = {
        'id': '7c9e6679-7425-40de-944b-e07fc1f90ae7',
        'is_anonymous': false,
        'is_new_user': true,
        'email': 'alex@example.com',
        'display_name': 'alex',
        'avatar_url': null,
        'entitlements': [
          {
            'type': 'membership',
            'code': 'pro',
            'status': 'active',
            'tier': 'pro',
            'billing_cycle': 'monthly',
            'balance': 0.0,
            'expire_at':
                DateTime.now().add(const Duration(days: 30)).toIso8601String(),
          },
          {
            'type': 'points',
            'code': 'standard_point',
            'status': 'active',
            'balance': 100.0,
          },
          {
            'type': 'quota',
            'code': 'ai_summary',
            'status': 'active',
            'balance': 5.0,
          }
        ],
      };

      final user = UserData.fromJson(mockJson);
      expect(user.id, equals('7c9e6679-7425-40de-944b-e07fc1f90ae7'));
      expect(user.displayName, equals('alex'));
      expect(user.isNewUser, isTrue);
      expect(user.isPro, isTrue);
      expect(user.proTier, equals('pro'));
      expect(user.pointsBalance, equals(100));
      expect(user.getBalance('ai_summary'), equals(5.0));
      expect(user.entitlements.length, equals(3));
    });

    test('UserData handles empty entitlements safely', () {
      final mockJson = {
        'id': '7c9e6679-7425-40de-944b-e07fc1f90ae7',
        'is_anonymous': true,
        'is_new_user': false,
        'display_name': '访客',
        'entitlements': [],
      };

      final user = UserData.fromJson(mockJson);
      expect(user.isPro, isFalse);
      expect(user.proTier, isNull);
      expect(user.pointsBalance, equals(0));
      expect(user.entitlements, isEmpty);
    });

    test('UserData.pointsBalance and getBalance filter out expired and inactive entitlements', () {
      final past = DateTime.now().subtract(const Duration(days: 1)).toIso8601String();
      final future = DateTime.now().add(const Duration(days: 1)).toIso8601String();
      final user = UserData.fromJson({
        'id': 'u-1',
        'display_name': 'Tester',
        'entitlements': [
          {
            'type': 'points',
            'code': 'standard_point',
            'status': 'frozen',
            'balance': 500.0,
          },
          {
            'type': 'points',
            'code': 'standard_point',
            'status': 'active',
            'balance': 300.0,
            'expire_at': past,
          },
          {
            'type': 'quota',
            'code': 'ai_calls',
            'status': 'active',
            'balance': 99.0,
            'expire_at': past,
          },
          {
            'type': 'quota',
            'code': 'ai_calls_valid',
            'status': 'active',
            'balance': 12.0,
            'expire_at': future,
          },
        ],
      });

      expect(user.pointsBalance, equals(0));
      expect(user.getBalance('ai_calls'), equals(0.0));
      expect(user.getBalance('ai_calls_valid'), equals(12.0));
    });
  });

  group('Auth Lifecycle & ErrorCode Tests', () {
    test('Auth.initialize disposes previous service and Auth.dispose resets isInitialized', () {
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-anon-key',
      );
      addTearDown(client.dispose);

      final first = _TestAuthService(client: client, appId: 'app-1');
      final second = _TestAuthService(client: client, appId: 'app-1');

      Auth.registerService(first);
      expect(Auth.isInitialized, isTrue);
      expect(first.isDisposed, isFalse);

      Auth.registerService(second);
      expect(first.isDisposed, isTrue);
      expect(second.isDisposed, isFalse);

      Auth.dispose();
      expect(second.isDisposed, isTrue);
      expect(Auth.isInitialized, isFalse);
    });

    test('oauthCanceled is distinct from oauthFailed and oauthPending', () {
      expect(AuthErrorCode.oauthCanceled, equals(20007));
      expect(AuthErrorCode.oauthCanceled, isNot(AuthErrorCode.oauthFailed));
      expect(AuthErrorCode.oauthCanceled, isNot(AuthErrorCode.oauthPending));
    });

    test('signOut clears pending anonymous uid and does not throw after dispose', () async {
      SharedPreferences.setMockInitialValues({});
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-anon-key',
      );
      addTearDown(client.dispose);

      final service = _TestAuthService(client: client, appId: 'app-1');
      await service.savePendingAnon('anon-to-clear');
      expect(await service.peekPendingAnon(), equals('anon-to-clear'));

      await service.signOut();
      expect(await service.peekPendingAnon(), isNull);

      service.dispose();
      // Calling refreshProfile / signOut after dispose must not throw StateError
      await service.signOut();
      final res = await service.syncNow();
      expect(res.isFailure, isTrue);
    });
  });

  group('DefaultAuthService unimplemented OAuth fallback Test', () {
    test('signInWithApple and signInWithGoogle return failure safely without throwing', () async {
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-anon-key',
      );
      Auth.initialize(client: client, appId: 'test-app-id', debug: true);

      final appleRes = await Auth.signInWithApple();
      expect(appleRes.isFailure, isTrue);
      expect(appleRes.code, equals(AuthErrorCode.oauthFailed));

      final googleRes = await Auth.signInWithGoogle();
      expect(googleRes.isFailure, isTrue);
      expect(googleRes.code, equals(AuthErrorCode.oauthFailed));

      client.dispose();
    });
  });

  group('OAuth redirect helpers Test', () {
    test('oauthPending error code is distinct from oauthFailed', () {
      expect(AuthErrorCode.oauthPending, equals(20006));
      expect(AuthErrorCode.oauthPending, isNot(equals(AuthErrorCode.oauthFailed)));
    });

    test('persistPendingAnonymousUid and consumePendingAnonymousUid round-trip and clear', () async {
      SharedPreferences.setMockInitialValues({});
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-anon-key',
      );
      final service = _TestAuthService(
        client: client,
        appId: 'test-app-id',
        debug: true,
      );

      await service.savePendingAnon('anon-uid-123');
      expect(await service.takePendingAnon(), equals('anon-uid-123'));
      // Consuming a second time returns null
      expect(await service.takePendingAnon(), isNull);

      // Saving empty/null clears existing value
      await service.savePendingAnon('anon-uid-456');
      await service.savePendingAnon(null);
      expect(await service.takePendingAnon(), isNull);

      service.dispose();
      client.dispose();
    });

    test('runDirectAuth executes action and returns its result', () async {
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-anon-key',
      );
      final service = _TestAuthService(
        client: client,
        appId: 'test-app-id',
        debug: true,
      );

      final result = await service.executeDirect(() async => 42);
      expect(result, equals(42));

      service.dispose();
      client.dispose();
    });
  });
}

class _TestAuthService extends BaseAuthService {
  _TestAuthService({
    required super.client,
    required super.appId,
    super.debug = true,
  });

  Future<void> savePendingAnon(String? uid) => persistPendingAnonymousUid(uid);

  Future<String?> peekPendingAnon() => peekPendingAnonymousUid();

  Future<String?> takePendingAnon() => consumePendingAnonymousUid();

  Future<AuthResult<UserData>> syncNow() => syncAndEmit();

  Future<T> executeDirect<T>(Future<T> Function() action) => runDirectAuth(action);
}
