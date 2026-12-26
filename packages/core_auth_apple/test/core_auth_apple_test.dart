import 'package:core_auth/auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('Auth.initialize binds AppleAuthService and Auth.dispose cleans up', () {
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-anon-key',
    );
    addTearDown(client.dispose);

    Auth.initialize(client: client, appId: 'app-apple', debug: true);
    expect(Auth.isInitialized, isTrue);
    expect(Auth.currentUser, isNull);

    Auth.dispose();
    expect(Auth.isInitialized, isFalse);
  });

  test('Auth exposes registerService and preserves oauthCanceled export', () {
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-anon-key',
    );
    addTearDown(client.dispose);

    final service = AppleAuthService(
      client: client,
      appId: 'app-apple',
      debug: true,
    );
    Auth.registerService(service);
    expect(Auth.isInitialized, isTrue);
    expect(AuthErrorCode.oauthCanceled, equals(20007));

    Auth.dispose();
    expect(service.isDisposed, isTrue);
  });
}
