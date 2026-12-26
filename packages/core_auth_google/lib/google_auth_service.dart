import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:core_auth_base/auth.dart';

/// Google 渠道专用的认证服务实现类（混合方案）
///
/// - 移动端（Android / iOS）：原生 Google Sign-In 获取 `idToken` 后交换 Supabase 会话
/// - Web 端：通过 Supabase `signInWithOAuth(OAuthProvider.google)` 重定向授权，回调后由
///   [BaseAuthService] 监听 `AuthChangeEvent.signedIn` 自动完成档案同步与匿名资产迁移
class GoogleAuthService extends BaseAuthService {
  /// 用于 Android 平台获取 Google idToken 的 OAuth Web 客户端 ID (Web Client ID)
  final String? serverClientId;

  /// 用于 Web 端 Supabase OAuth 回调的 `redirectTo` 地址（留空则使用 Supabase 后台默认 Site URL）
  final String? redirectTo;

  GoogleSignIn? _googleSignIn;

  GoogleAuthService({
    required super.client,
    required super.appId,
    super.debug = kDebugMode,
    this.serverClientId,
    this.redirectTo,
  });

  GoogleSignIn _getOrCreateGoogleSignIn() {
    if (_googleSignIn != null) return _googleSignIn!;
    const envServerClientId = String.fromEnvironment(
      'GOOGLE_SERVER_CLIENT_ID',
      defaultValue: '',
    );
    final resolvedServerClientId =
        (serverClientId != null && serverClientId!.isNotEmpty)
            ? serverClientId
            : (envServerClientId.isNotEmpty ? envServerClientId : null);

    _googleSignIn = GoogleSignIn(
      serverClientId: resolvedServerClientId,
      scopes: ['email', 'profile'],
    );
    return _googleSignIn!;
  }

  /// 退出登录（同步清理原生 Google Sign-In 缓存账号，确保下次登录可重新选择账号）
  @override
  Future<void> signOut() async {
    if (!kIsWeb) {
      try {
        await _getOrCreateGoogleSignIn().signOut();
      } catch (e) {
        debugPrint('GoogleAuthService.signOut native GoogleSignIn failed: $e');
      }
    }
    await super.signOut();
  }

  /// 渠道默认登录方式即为 Google 登录
  @override
  Future<AuthResult<UserData>> signIn() => signInWithGoogle();

  /// Google 登录（移动端走原生 Google Sign-In，Web 端走 Supabase OAuth）
  @override
  Future<AuthResult<UserData>> signInWithGoogle() async {
    if (kIsWeb) {
      return await _signInWithGoogleWeb();
    }
    return await _signInWithGoogleNative();
  }

  /// Web 端：通过 Supabase OAuth 发起 Google 授权重定向
  Future<AuthResult<UserData>> _signInWithGoogleWeb() async {
    try {
      final previousAnonUid = captureAnonymousUidIfAny();
      await persistPendingAnonymousUid(previousAnonUid);

      final resolvedRedirectTo =
          (redirectTo != null && redirectTo!.isNotEmpty) ? redirectTo : null;

      final launched = await client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: resolvedRedirectTo,
      );

      if (!launched) {
        await consumePendingAnonymousUid();
        return AuthResult.failure(
          AuthErrorCode.oauthFailed,
          '未能拉起 Google Web 登录页',
        );
      }

      return AuthResult.failure(
        AuthErrorCode.oauthPending,
        '正在跳转 Google 登录页…',
      );
    } catch (e, stack) {
      await consumePendingAnonymousUid();
      debugPrint('GoogleAuthService._signInWithGoogleWeb failed: $e\n$stack');
      return AuthResult.failure(
        AuthErrorCode.oauthFailed,
        'Google 登录异常: $e',
      );
    }
  }

  /// 移动端：通过原生 Google Sign-In 获取 idToken 后交换 Supabase 会话
  Future<AuthResult<UserData>> _signInWithGoogleNative() async {
    try {
      final googleSignIn = _getOrCreateGoogleSignIn();

      final googleUser = await googleSignIn.signIn();
      if (googleUser == null) {
        return AuthResult.failure(
          AuthErrorCode.oauthCanceled,
          '用户取消了 Google 登录',
        );
      }

      final googleAuth = await googleUser.authentication;
      if (googleAuth.idToken == null) {
        return AuthResult.failure(
          AuthErrorCode.oauthFailed,
          'Google 登录失败：未能获取 idToken',
        );
      }

      return await runDirectAuth(() async {
        final previousAnonUid = captureAnonymousUidIfAny();
        if (previousAnonUid != null) {
          await persistPendingAnonymousUid(previousAnonUid);
        }

        await client.auth.signInWithIdToken(
          provider: OAuthProvider.google,
          idToken: googleAuth.idToken!,
          accessToken: googleAuth.accessToken,
        );

        return await syncAndEmit(previousAnonymousUid: previousAnonUid);
      });
    } catch (e, stack) {
      debugPrint('GoogleAuthService._signInWithGoogleNative failed: $e\n$stack');
      return AuthResult.failure(
        AuthErrorCode.oauthFailed,
        'Google 登录异常: $e',
      );
    }
  }
}
