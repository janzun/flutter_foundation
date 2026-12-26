import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../model/auth_error_code.dart';
import '../model/auth_result.dart';
import '../model/user_data.dart';

/// 负责通过 PostgreSQL RPC 与中台 `common` / `common_test` 表安全同步与聚合业务用户档案
class UserSyncService {
  final SupabaseClient client;
  final String appId;
  final bool debug;

  const UserSyncService({
    required this.client,
    required this.appId,
    this.debug = kDebugMode,
  });

  String get schema => debug ? 'common_test' : 'common';

  /// 调用 PostgreSQL 函数一次性原子同步并返回 [UserData]
  Future<AuthResult<UserData>> fetchUserProfile() async {
    try {
      final response = await client.schema(schema).rpc(
        'sync_user_profile',
        params: {
          'p_app_id': appId,
        },
      );

      if (response == null) {
        return AuthResult.failure(
          AuthErrorCode.internalError,
          '未能获取服务端响应数据',
        );
      }

      final respMap = Map<String, dynamic>.from(response as Map);
      return AuthResult.fromJson(
        respMap,
        (dataMap) => UserData.fromJson(dataMap),
      );
    } catch (e, stack) {
      debugPrint('UserSyncService.fetchUserProfile(appId: $appId) failed: $e\n$stack');
      return AuthResult.failure(
        AuthErrorCode.internalError,
        '同步用户档案异常: $e',
      );
    }
  }

  /// 将旧匿名访客账号 ([fromSupabaseUid]) 下已持有的全量权益（会员、积分、次数及任意自定义权益）安全合并至当前正式账号
  ///
  /// 返回 `true` 表示服务端确认迁移完成（或无需迁移），返回 `false` 表示发生网络/业务异常，调用方应保留待迁移 UID 以便下次重试。
  Future<bool> migrateAnonymousEntitlements(String fromSupabaseUid) async {
    try {
      final response = await client.schema(schema).rpc(
        'migrate_anonymous_entitlements',
        params: {
          'p_app_id': appId,
          'p_from_supabase_uid': fromSupabaseUid,
        },
      );
      if (response is Map) {
        final code = response['code'];
        if (code is int && code != AuthErrorCode.success) {
          debugPrint(
            'UserSyncService.migrateAnonymousEntitlements returned error code=$code',
          );
          return false;
        }
      }
      return true;
    } catch (e, stack) {
      debugPrint(
        'UserSyncService.migrateAnonymousEntitlements failed: $e\n$stack',
      );
      return false;
    }
  }
}
