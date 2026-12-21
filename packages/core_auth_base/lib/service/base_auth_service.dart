import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../model/auth_error_code.dart';
import '../model/auth_result.dart';
import '../model/entitlement_info.dart';
import '../model/user_data.dart';
import 'user_sync_service.dart';

/// 认证与业务用户档案服务抽象基类
///
/// 托管底层 Supabase 认证生命周期、会话监听、`common` 数据表原子同步
/// 以及 [userDataStream] 响应式状态流。
abstract class BaseAuthService {
  /// SupabaseClient 客户端实例 (非空)
  final SupabaseClient client;

  /// 当前应用在 common.apps 中的唯一 UUID (非空)
  final String appId;

  /// 是否使用测试环境 (`common_test` Schema)，默认取 [kDebugMode]
  final bool debug;

  /// 当前激活的数据库 Schema
  String get schema => debug ? 'common_test' : 'common';

  static const String _pendingAnonymousUidKey =
      'core_auth_pending_anonymous_uid';

  /// 档案同步中枢 (非空)
  final UserSyncService syncService;

  final StreamController<UserData?> _userDataController =
      StreamController<UserData?>.broadcast();
  UserData? _currentUser;
  StreamSubscription<AuthState>? _authSubscription;
  Future<AuthResult<UserData>>? _ongoingRetryRefresh;
  int _directAuthInProgressCount = 0;

  BaseAuthService({
    required this.client,
    required this.appId,
    this.debug = kDebugMode,
  }) : syncService = UserSyncService(
          client: client,
          appId: appId,
          debug: debug,
        ) {
    _authSubscription = client.auth.onAuthStateChange.listen(_onAuthStateChanged);
  }

  /// 当前登录用户的全量业务档案 (内存只读快照，未登录为 null)
  UserData? get currentUser => _currentUser;

  /// 用户业务数据响应式流
  Stream<UserData?> get userDataStream => _userDataController.stream;

  /// 释放资源
  @mustCallSuper
  void dispose() {
    _authSubscription?.cancel();
    _userDataController.close();
  }

  // =========================================================================
  // 1. 通用内置实现 (所有渠道包自动继承)
  // =========================================================================

  /// 静默恢复已有会话 (冷启动专属)
  ///
  /// 若用户此前已登录且本地 Session 有效，则自动拉取并刷新业务档案；
  /// 若用户尚未登录，则直接返回 [AuthErrorCode.unauthorized]，绝不隐式自动创建匿名账号。
  Future<AuthResult<UserData>> restoreSession() async {
    final currentSupabaseUser = client.auth.currentUser;
    if (currentSupabaseUser != null) {
      final pendingAnonUid = await consumePendingAnonymousUid();
      return await syncAndEmit(previousAnonymousUid: pendingAnonUid);
    }
    return AuthResult.failure(AuthErrorCode.unauthorized, '当前未登录');
  }

  /// 匿名登录
  Future<AuthResult<UserData>> signInAnonymously() async {
    try {
      return await runDirectAuth(() async {
        final res = await client.auth.signInAnonymously();
        if (res.user == null) {
          return AuthResult.failure(
            AuthErrorCode.internalError,
            '匿名登录失败：未能获取用户凭证',
          );
        }
        return await syncAndEmit();
      });
    } catch (e, stack) {
      debugPrint('BaseAuthService.signInAnonymously failed: $e\n$stack');
      return AuthResult.failure(AuthErrorCode.internalError, '匿名登录异常: $e');
    }
  }

  /// 发送邮箱 6 位动态验证码 (OTP)
  Future<AuthResult<void>> sendEmailOtp({required String email}) async {
    try {
      await client.auth.signInWithOtp(
        email: email.trim(),
        shouldCreateUser: true,
      );
      return AuthResult.success(null);
    } catch (e, stack) {
      debugPrint('BaseAuthService.sendEmailOtp(email: $email) failed: $e\n$stack');
      return AuthResult.failure(AuthErrorCode.otpInvalid, '发送验证码失败: $e');
    }
  }

  /// 邮箱验证码 (OTP) 登录 / 免密注册 (全自动处理转正或老账号登录及全量资产合并)
  Future<AuthResult<UserData>> signInWithEmailOtp({
    required String email,
    required String token,
  }) async {
    try {
      return await runDirectAuth(() async {
        final previousAnonUid = captureAnonymousUidIfAny();
        final res = await client.auth.verifyOTP(
          email: email.trim(),
          token: token.trim(),
          type: OtpType.email,
        );
        if (res.user == null && client.auth.currentUser == null) {
          return AuthResult.failure(AuthErrorCode.otpInvalid, '邮箱验证码校验失败');
        }
        return await syncAndEmit(previousAnonymousUid: previousAnonUid);
      });
    } catch (e, stack) {
      debugPrint('BaseAuthService.signInWithEmailOtp(email: $email) failed: $e\n$stack');
      return AuthResult.failure(AuthErrorCode.otpInvalid, '验证码错误或已过期');
    }
  }

  /// 主动刷新当前用户的业务档案、会员权益与积分余额
  Future<AuthResult<UserData>> refreshProfile() async {
    if (client.auth.currentUser == null) {
      _currentUser = null;
      _userDataController.add(null);
      return AuthResult.failure(AuthErrorCode.unauthorized, '当前未登录');
    }
    return await syncAndEmit();
  }

  /// 带退避重试的档案刷新（用于支付或恢复购买后等待 Webhook 异步落库）
  ///
  /// 默认依次等待 `1s -> 2s -> 4s -> 8s -> 15s`（覆盖约 30 秒异步窗口），一旦检测到权益列表较刷新前发生变动即提前结束。
  Future<AuthResult<UserData>> refreshProfileWithRetry({
    List<Duration> delays = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 15),
    ],
  }) {
    final existing = _ongoingRetryRefresh;
    if (existing != null) return existing;

    final future = _runRefreshProfileWithRetry(delays);
    _ongoingRetryRefresh = future;
    future.whenComplete(() {
      if (identical(_ongoingRetryRefresh, future)) {
        _ongoingRetryRefresh = null;
      }
    });
    return future;
  }

  Future<AuthResult<UserData>> _runRefreshProfileWithRetry(
    List<Duration> delays,
  ) async {
    final previousEntitlements = _currentUser?.entitlements;
    AuthResult<UserData> latestResult = await refreshProfile();
    if (!latestResult.isSuccess ||
        _hasEntitlementsChanged(previousEntitlements, latestResult.data?.entitlements)) {
      return latestResult;
    }

    for (final delay in delays) {
      await Future<void>.delayed(delay);
      latestResult = await refreshProfile();
      if (!latestResult.isSuccess ||
          _hasEntitlementsChanged(previousEntitlements, latestResult.data?.entitlements)) {
        break;
      }
    }
    return latestResult;
  }

  bool _hasEntitlementsChanged(
    List<EntitlementInfo>? before,
    List<EntitlementInfo>? after,
  ) {
    if (before == null || after == null) return before != after;
    if (before.length != after.length) return true;
    for (var i = 0; i < before.length; i++) {
      if (before[i] != after[i]) return true;
    }
    return false;
  }

  /// 退出当前登录态
  Future<void> signOut() async {
    try {
      await client.auth.signOut();
    } catch (e, stack) {
      debugPrint('BaseAuthService.signOut failed: $e\n$stack');
    } finally {
      _currentUser = null;
      _userDataController.add(null);
    }
  }

  // =========================================================================
  // 2. 待渠道包按需重写的虚方法 (默认返回未支持)
  // =========================================================================

  /// 渠道默认一键登录 (由具体渠道包重写，例如 Apple 登录、Google 登录或国内手机号一键登录)
  Future<AuthResult<UserData>> signIn() async =>
      AuthResult.failure(AuthErrorCode.oauthFailed, '当前渠道未实现默认登录方法');

  /// Sign in with Apple 登录 (由 core_auth_apple 重写)
  Future<AuthResult<UserData>> signInWithApple() async =>
      AuthResult.failure(AuthErrorCode.oauthFailed, '当前渠道未提供 Apple 登录实现');

  /// Google 登录 (由 core_auth_google 重写)
  Future<AuthResult<UserData>> signInWithGoogle() async =>
      AuthResult.failure(AuthErrorCode.oauthFailed, '当前渠道未提供 Google 登录实现');

  // =========================================================================
  // 3. 内部状态同步与辅助
  // =========================================================================

  /// 若当前处于匿名访客登录态，捕获并返回其 Supabase UID（供后续正式登录时迁移全量资产）
  @protected
  String? captureAnonymousUidIfAny() {
    final currentAuthUser = client.auth.currentUser;
    if (currentAuthUser != null && currentAuthUser.isAnonymous) {
      return currentAuthUser.id;
    }
    return null;
  }

  /// 在直接登录流程（如 `verifyOTP`、`signInWithIdToken`）期间抑制重复的 `signedIn` 事件同步
  @protected
  Future<T> runDirectAuth<T>(Future<T> Function() action) async {
    _directAuthInProgressCount++;
    try {
      return await action();
    } finally {
      _directAuthInProgressCount--;
    }
  }

  /// 在发起跨页 OAuth 重定向（如 Web `signInWithOAuth`）前持久化匿名 UID，供回调后合并资产
  @protected
  Future<void> persistPendingAnonymousUid(String? uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (uid != null && uid.isNotEmpty) {
        await prefs.setString(_pendingAnonymousUidKey, uid);
      } else {
        await prefs.remove(_pendingAnonymousUidKey);
      }
    } catch (e, stack) {
      debugPrint('BaseAuthService.persistPendingAnonymousUid failed: $e\n$stack');
    }
  }

  /// 读取并清除跨页 OAuth 重定向前保存的匿名 UID
  @protected
  Future<String?> consumePendingAnonymousUid() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final uid = prefs.getString(_pendingAnonymousUidKey);
      if (uid != null) {
        await prefs.remove(_pendingAnonymousUidKey);
      }
      return (uid != null && uid.isNotEmpty) ? uid : null;
    } catch (e, stack) {
      debugPrint('BaseAuthService.consumePendingAnonymousUid failed: $e\n$stack');
      return null;
    }
  }

  /// 同步数据库档案并触发 [userDataStream] 广播
  ///
  /// 若传入了 [previousAnonymousUid] 且登录后的新账号 UID 与之不同，
  /// 则在首次同步建档后自动调用 `migrate_anonymous_entitlements` 将匿名期持有的全量权益（会员、积分、次数等）合并至正式账号。
  @protected
  Future<AuthResult<UserData>> syncAndEmit({
    String? previousAnonymousUid,
  }) async {
    var result = await syncService.fetchUserProfile();
    final currentUid = client.auth.currentUser?.id;

    if (result.isSuccess &&
        previousAnonymousUid != null &&
        previousAnonymousUid.isNotEmpty &&
        currentUid != null &&
        currentUid != previousAnonymousUid) {
      await syncService.migrateAnonymousEntitlements(previousAnonymousUid);
      result = await syncService.fetchUserProfile();
    }

    if (result.isSuccess) {
      _currentUser = result.data;
      _userDataController.add(result.data);
    }
    return result;
  }

  void _onAuthStateChanged(AuthState state) {
    if (state.event == AuthChangeEvent.signedOut) {
      _currentUser = null;
      _userDataController.add(null);
    } else if (state.event == AuthChangeEvent.signedIn &&
        _directAuthInProgressCount == 0 &&
        state.session?.user != null) {
      _handleExternalSignedIn();
    } else if (state.event == AuthChangeEvent.tokenRefreshed &&
        state.session?.user != null) {
      syncAndEmit().catchError((e, stack) {
        debugPrint('BaseAuthService._onAuthStateChanged failed: $e\n$stack');
        return AuthResult<UserData>.failure(AuthErrorCode.internalError, '$e');
      });
    }
  }

  Future<void> _handleExternalSignedIn() async {
    try {
      final pendingAnonUid = await consumePendingAnonymousUid();
      await syncAndEmit(previousAnonymousUid: pendingAnonUid);
    } catch (e, stack) {
      debugPrint('BaseAuthService._handleExternalSignedIn failed: $e\n$stack');
    }
  }
}
