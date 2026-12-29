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

  /// 是否开启调试日志，默认取 [kDebugMode]（不再切换 Schema，统一读写 `common`）
  final bool debug;

  /// 当前激活的数据库 Schema（已收敛为单 `common` Schema）
  String get schema => 'common';

  static const String _pendingAnonymousUidKey =
      'core_auth_pending_anonymous_uid';

  /// 档案同步中枢 (非空)
  final UserSyncService syncService;

  final StreamController<UserData?> _userDataController =
      StreamController<UserData?>.broadcast();
  UserData? _currentUser;
  String? _currentSupabaseUid;
  StreamSubscription<AuthState>? _authSubscription;
  Future<AuthResult<UserData>>? _ongoingRetryRefresh;
  Future<AuthResult<UserData>>? _inFlightSync;
  int _directAuthInProgressCount = 0;
  int _syncEpoch = 0;
  bool _isDisposed = false;

  BaseAuthService({
    required this.client,
    required this.appId,
    this.debug = kDebugMode,
  }) : syncService = UserSyncService(
          client: client,
          appId: appId,
          debug: debug,
        ) {
    _authSubscription = client.auth.onAuthStateChange.listen(
      _onAuthStateChanged,
      onError: _onAuthStateError,
    );
  }

  /// 当前登录用户的全量业务档案 (内存只读快照，未登录为 null)
  UserData? get currentUser => _currentUser;

  /// 用户业务数据响应式流
  Stream<UserData?> get userDataStream => _userDataController.stream;

  /// 是否已释放
  bool get isDisposed => _isDisposed;

  void _emitUser(UserData? user, {String? supabaseUid}) {
    if (_isDisposed || _userDataController.isClosed) return;
    // 避免 signOut 等路径连续两次向流发射重复的 null
    if (user == null && _currentUser == null && _currentSupabaseUid == null) {
      return;
    }
    _currentUser = user;
    _currentSupabaseUid = user == null ? null : supabaseUid;
    _userDataController.add(user);
  }

  /// 释放资源
  @mustCallSuper
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _syncEpoch++;
    _ongoingRetryRefresh = null;
    _authSubscription?.cancel();
    _authSubscription = null;
    if (!_userDataController.isClosed) {
      _userDataController.close();
    }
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
      final pendingAnonUid = await peekPendingAnonymousUid();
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
    } on AuthRetryableFetchException catch (e, stack) {
      debugPrint('BaseAuthService.sendEmailOtp network failure: $e\n$stack');
      return AuthResult.failure(AuthErrorCode.internalError, '网络异常，发送验证码失败');
    } on AuthException catch (e, stack) {
      debugPrint('BaseAuthService.sendEmailOtp auth failure: ${e.message}\n$stack');
      final status = int.tryParse(e.statusCode ?? '');
      final code = (status != null && status >= 400 && status < 500)
          ? AuthErrorCode.otpInvalid
          : AuthErrorCode.internalError;
      return AuthResult.failure(code, '发送验证码失败: ${e.message}');
    } catch (e, stack) {
      debugPrint('BaseAuthService.sendEmailOtp failed: $e\n$stack');
      return AuthResult.failure(AuthErrorCode.internalError, '发送验证码失败: $e');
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
        if (previousAnonUid != null) {
          await persistPendingAnonymousUid(previousAnonUid);
        }
        final res = await client.auth.verifyOTP(
          email: email.trim(),
          token: token.trim(),
          type: OtpType.email,
        );
        if (res.user == null) {
          return AuthResult.failure(AuthErrorCode.otpInvalid, '邮箱验证码校验失败');
        }
        return await syncAndEmit(previousAnonymousUid: previousAnonUid);
      });
    } on AuthRetryableFetchException catch (e, stack) {
      debugPrint('BaseAuthService.signInWithEmailOtp network failure: $e\n$stack');
      return AuthResult.failure(AuthErrorCode.internalError, '网络异常，请稍后重试');
    } on AuthException catch (e, stack) {
      debugPrint('BaseAuthService.signInWithEmailOtp auth failure: ${e.message}\n$stack');
      final status = int.tryParse(e.statusCode ?? '');
      if (status != null && status >= 500) {
        return AuthResult.failure(AuthErrorCode.internalError, '服务暂时不可用，请稍后重试');
      }
      return AuthResult.failure(AuthErrorCode.otpInvalid, '验证码错误或已过期');
    } catch (e, stack) {
      debugPrint('BaseAuthService.signInWithEmailOtp failed: $e\n$stack');
      return AuthResult.failure(AuthErrorCode.internalError, '邮箱登录异常: $e');
    }
  }

  /// 主动刷新当前用户的业务档案、会员权益与积分余额
  Future<AuthResult<UserData>> refreshProfile() async {
    if (client.auth.currentUser == null) {
      _emitUser(null);
      return AuthResult.failure(AuthErrorCode.unauthorized, '当前未登录');
    }
    final pendingAnonUid = await peekPendingAnonymousUid();
    return await syncAndEmit(previousAnonymousUid: pendingAnonUid);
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

    final startEpoch = _syncEpoch;
    final startUid = client.auth.currentUser?.id;
    final future = _runRefreshProfileWithRetry(delays, startEpoch, startUid);
    _ongoingRetryRefresh = future;
    future.whenComplete(() {
      if (identical(_ongoingRetryRefresh, future)) {
        _ongoingRetryRefresh = null;
      }
    });
    return future;
  }

  bool _isTerminalAuthError(int code) {
    return code == AuthErrorCode.unauthorized ||
        code == AuthErrorCode.userBlocked ||
        code == AuthErrorCode.appNotFound;
  }

  Future<AuthResult<UserData>> _runRefreshProfileWithRetry(
    List<Duration> delays,
    int startEpoch,
    String? startUid,
  ) async {
    final previousEntitlements = _currentUser?.entitlements;
    AuthResult<UserData> latestResult = await refreshProfile();

    bool shouldStop(AuthResult<UserData> res) {
      if (_isDisposed ||
          _syncEpoch != startEpoch ||
          client.auth.currentUser?.id != startUid) {
        return true;
      }
      if (res.isSuccess) {
        return _hasEntitlementsChanged(
          previousEntitlements,
          res.data?.entitlements,
        );
      }
      return _isTerminalAuthError(res.code);
    }

    if (shouldStop(latestResult)) {
      return latestResult;
    }

    for (final delay in delays) {
      await Future<void>.delayed(delay);
      if (_isDisposed ||
          _syncEpoch != startEpoch ||
          client.auth.currentUser?.id != startUid) {
        return AuthResult.failure(AuthErrorCode.unauthorized, '会话已变更，停止刷新');
      }
      latestResult = await refreshProfile();
      if (shouldStop(latestResult)) {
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
    // 无序集合比对，避免 PostgreSQL jsonb_agg 行顺序变动误触发提前退出
    final beforeSet = Set<EntitlementInfo>.from(before);
    final afterSet = Set<EntitlementInfo>.from(after);
    return beforeSet.length != afterSet.length || !beforeSet.containsAll(afterSet);
  }

  /// 退出当前登录态
  Future<void> signOut() async {
    _syncEpoch++;
    _ongoingRetryRefresh = null;
    await persistPendingAnonymousUid(null);
    try {
      await client.auth.signOut();
    } catch (e, stack) {
      debugPrint('BaseAuthService.signOut failed: $e\n$stack');
    } finally {
      _emitUser(null);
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

  /// 只读查询待迁移的匿名 UID（不立即清除，待迁移确认成功后再删除以防弱网丢权益）
  @protected
  Future<String?> peekPendingAnonymousUid() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final uid = prefs.getString(_pendingAnonymousUidKey);
      return (uid != null && uid.isNotEmpty) ? uid : null;
    } catch (e, stack) {
      debugPrint('BaseAuthService.peekPendingAnonymousUid failed: $e\n$stack');
      return null;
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
  /// - 串行化并发同步请求，杜绝 Web OAuth 冷启动 `restoreSession` 与 `ReplaySubject(signedIn)` 竞态；
  /// - 校验单调 `_syncEpoch` 与当前 Supabase UID，防止登出或切号后在途旧请求复活已登出用户；
  /// - 仅在匿名权益迁移确认成功后才清除持久化待迁移 UID，并保留首次建档的 `isNewUser` 标记。
  @protected
  Future<AuthResult<UserData>> syncAndEmit({
    String? previousAnonymousUid,
  }) async {
    if (_isDisposed) {
      return AuthResult.failure(AuthErrorCode.unauthorized, '认证服务已释放');
    }

    // 复用在途同步避免并发争抢，除非调用方带来了新的待迁移匿名 UID
    final existing = _inFlightSync;
    if (existing != null &&
        (previousAnonymousUid == null || previousAnonymousUid.isEmpty)) {
      return existing;
    }

    final future = _performSyncAndEmit(previousAnonymousUid: previousAnonymousUid);
    _inFlightSync = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightSync, future)) {
        _inFlightSync = null;
      }
    }
  }

  Future<AuthResult<UserData>> _performSyncAndEmit({
    String? previousAnonymousUid,
  }) async {
    final startEpoch = _syncEpoch;
    final startUid = client.auth.currentUser?.id;
    if (startUid == null) {
      _emitUser(null);
      return AuthResult.failure(AuthErrorCode.unauthorized, '当前未登录');
    }

    final effectivePrevAnonUid =
        (previousAnonymousUid != null && previousAnonymousUid.isNotEmpty)
            ? previousAnonymousUid
            : await peekPendingAnonymousUid();

    var result = await syncService.fetchUserProfile();

    // 校验在途期间是否发生登出/切号/销毁
    if (_isDisposed ||
        _syncEpoch != startEpoch ||
        client.auth.currentUser?.id != startUid) {
      return AuthResult.failure(AuthErrorCode.unauthorized, '会话已变更');
    }

    if (result.isSuccess &&
        effectivePrevAnonUid != null &&
        effectivePrevAnonUid.isNotEmpty &&
        startUid != effectivePrevAnonUid) {
      final wasNewUser = result.data?.isNewUser ?? false;
      final migrated =
          await syncService.migrateAnonymousEntitlements(effectivePrevAnonUid);
      if (migrated) {
        // 仅在服务端确认迁移成功后才清理持久化匿名 UID
        await persistPendingAnonymousUid(null);
        final refreshed = await syncService.fetchUserProfile();
        if (_isDisposed ||
            _syncEpoch != startEpoch ||
            client.auth.currentUser?.id != startUid) {
          return AuthResult.failure(AuthErrorCode.unauthorized, '会话已变更');
        }
        if (refreshed.isSuccess && refreshed.data != null) {
          result = AuthResult.success(
            refreshed.data!.copyWith(isNewUser: wasNewUser),
          );
        }
      }
    } else if (result.isSuccess &&
        effectivePrevAnonUid != null &&
        effectivePrevAnonUid == startUid) {
      // 仍是同一个匿名账号，无需清理（保留待后续真正转正时迁移）
    }

    if (_isDisposed ||
        _syncEpoch != startEpoch ||
        client.auth.currentUser?.id != startUid) {
      return AuthResult.failure(AuthErrorCode.unauthorized, '会话已变更');
    }

    if (result.isSuccess) {
      _emitUser(result.data, supabaseUid: startUid);
    } else if (result.code == AuthErrorCode.userBlocked) {
      // 账号被封禁：强制登出 Supabase 并清空本地状态
      _syncEpoch++;
      _ongoingRetryRefresh = null;
      await persistPendingAnonymousUid(null);
      try {
        await client.auth.signOut();
      } catch (_) {}
      _emitUser(null);
    } else if (_currentSupabaseUid != null && _currentSupabaseUid != startUid) {
      // 底层账号已变更但新档案拉取失败，清理旧账号的残留内存快照防止脑裂
      _emitUser(null);
    }
    return result;
  }

  void _onAuthStateChanged(AuthState state) {
    if (_isDisposed) return;
    if (state.event == AuthChangeEvent.signedOut) {
      _syncEpoch++;
      _ongoingRetryRefresh = null;
      _emitUser(null);
    } else if (state.event == AuthChangeEvent.signedIn &&
        _directAuthInProgressCount == 0 &&
        state.session?.user != null) {
      _handleExternalSignedIn();
    } else if (state.event == AuthChangeEvent.tokenRefreshed &&
        state.session?.user != null) {
      syncAndEmit().catchError((Object e, StackTrace stack) {
        debugPrint('BaseAuthService._onAuthStateChanged failed: $e\n$stack');
        return AuthResult<UserData>.failure(AuthErrorCode.internalError, '$e');
      });
    }
  }

  void _onAuthStateError(Object error, StackTrace stackTrace) {
    debugPrint(
      'BaseAuthService.onAuthStateChange stream error (handled): $error\n$stackTrace',
    );
  }

  Future<void> _handleExternalSignedIn() async {
    try {
      final pendingAnonUid = await peekPendingAnonymousUid();
      await syncAndEmit(previousAnonymousUid: pendingAnonUid);
    } catch (e, stack) {
      debugPrint('BaseAuthService._handleExternalSignedIn failed: $e\n$stack');
    }
  }
}
