import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:core_auth_base/auth.dart';

/// Apple 渠道专用的认证服务实现类 (原生 FaceID / TouchID 授权)
class AppleAuthService extends BaseAuthService {
  AppleAuthService({
    required super.client,
    required super.appId,
    super.debug = kDebugMode,
  });

  /// 渠道默认登录方式即为 Sign in with Apple
  @override
  Future<AuthResult<UserData>> signIn() => signInWithApple();

  /// 重写 Sign in with Apple (iOS 原生授权)
  @override
  Future<AuthResult<UserData>> signInWithApple() async {
    try {
      final rawNonce = client.auth.generateRawNonce();
      final hashedNonce = sha256.convert(utf8.encode(rawNonce)).toString();

      final credential = await SignInWithApple.getAppleIDCredential(
        scopes: [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: hashedNonce,
      );

      if (credential.identityToken == null) {
        return AuthResult.failure(
          AuthErrorCode.oauthFailed,
          'Apple 登录失败：未能获取 identityToken',
        );
      }

      return await runDirectAuth(() async {
        final previousAnonUid = captureAnonymousUidIfAny();
        if (previousAnonUid != null) {
          await persistPendingAnonymousUid(previousAnonUid);
        }

        await client.auth.signInWithIdToken(
          provider: OAuthProvider.apple,
          idToken: credential.identityToken!,
          nonce: rawNonce,
        );

        // Apple 仅在首次授权时下发 givenName / familyName，必须及时回写 Supabase user metadata 防永久丢失
        final nameParts = [
          credential.givenName?.trim(),
          credential.familyName?.trim(),
        ].whereType<String>().where((s) => s.isNotEmpty).toList();
        if (nameParts.isNotEmpty) {
          try {
            await client.auth.updateUser(
              UserAttributes(
                data: {
                  'full_name': nameParts.join(' '),
                  if (credential.givenName != null &&
                      credential.givenName!.trim().isNotEmpty)
                    'given_name': credential.givenName!.trim(),
                  if (credential.familyName != null &&
                      credential.familyName!.trim().isNotEmpty)
                    'family_name': credential.familyName!.trim(),
                },
              ),
            );
          } catch (e) {
            debugPrint(
              'AppleAuthService: failed to sync Apple full name metadata: $e',
            );
          }
        }

        return await syncAndEmit(previousAnonymousUid: previousAnonUid);
      });
    } on SignInWithAppleAuthorizationException catch (e, stack) {
      if (e.code == AuthorizationErrorCode.canceled) {
        return AuthResult.failure(
          AuthErrorCode.oauthCanceled,
          '用户取消了 Apple 登录',
        );
      }
      debugPrint(
        'AppleAuthService.signInWithApple failed (${e.code}): ${e.message}\n$stack',
      );
      return AuthResult.failure(
        AuthErrorCode.oauthFailed,
        'Apple 授权异常 (${e.code.name}): ${e.message}',
      );
    } catch (e, stack) {
      debugPrint('AppleAuthService.signInWithApple failed: $e\n$stack');
      return AuthResult.failure(
        AuthErrorCode.oauthFailed,
        'Apple 登录异常: $e',
      );
    }
  }
}
