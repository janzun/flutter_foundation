import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// 跨 App 复用的客服邮件唤起与诊断信息预填工具
class SupportEmailUtil {
  SupportEmailUtil._();

  static const String defaultSupportEmail = 'support@janzun.com';

  /// 唤起系统邮件客户端；若设备未配置邮箱，自动弹出复制邮箱兜底提示框
  static Future<void> send({
    required BuildContext context,
    required String appName,
    String supportEmail = defaultSupportEmail,
    String category = 'Support',
    String? planStatus,
    String? userId,
    Map<String, String>? extraDiagnostics,
    String fallbackDialogTitle = 'Contact Support',
  }) async {
    final env = await _collectEnvironmentInfo();
    final subject =
        '[$appName $category] v${env.appVersion} (${env.platformName})';

    final buffer = StringBuffer()
      ..writeln()
      ..writeln()
      ..writeln()
      ..writeln('--- Diagnostic Info (Please keep) ---')
      ..writeln('App: $appName v${env.appVersion} (Build ${env.buildNumber})')
      ..writeln('Device: ${env.deviceModel} (${env.osVersion})');

    if (planStatus != null && planStatus.trim().isNotEmpty) {
      buffer.writeln('Plan: $planStatus');
    }
    if (userId != null && userId.trim().isNotEmpty) {
      buffer.writeln('User ID: $userId');
    }
    if (extraDiagnostics != null && extraDiagnostics.isNotEmpty) {
      extraDiagnostics.forEach((key, value) {
        buffer.writeln('$key: $value');
      });
    }

    // 严格使用 Uri.encodeComponent 避免空格被编码为 '+'
    final mailtoUri = Uri(
      scheme: 'mailto',
      path: supportEmail,
      query: 'subject=${Uri.encodeComponent(subject)}'
          '&body=${Uri.encodeComponent(buffer.toString())}',
    );

    try {
      final launched = await launchUrl(
        mailtoUri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && context.mounted) {
        await _showFallbackDialog(
          context,
          supportEmail,
          title: fallbackDialogTitle,
        );
      }
    } catch (_) {
      if (context.mounted) {
        await _showFallbackDialog(
          context,
          supportEmail,
          title: fallbackDialogTitle,
        );
      }
    }
  }

  /// 自动采集基础应用与硬件环境（无任何敏感个人隐私）
  static Future<_EnvDiagnostics> _collectEnvironmentInfo() async {
    String appVersion = '1.0.0';
    String buildNumber = '1';
    try {
      final pkg = await PackageInfo.fromPlatform();
      if (pkg.version.isNotEmpty) appVersion = pkg.version;
      if (pkg.buildNumber.isNotEmpty) buildNumber = pkg.buildNumber;
    } catch (_) {}

    String platformName = 'Unknown';
    String osVersion = '';
    String deviceModel = 'Unknown Device';

    try {
      if (kIsWeb) {
        platformName = 'Web';
        osVersion = 'Web';
        deviceModel = 'Browser';
      } else {
        switch (defaultTargetPlatform) {
          case TargetPlatform.iOS:
            platformName = 'iOS';
            final ios = await DeviceInfoPlugin().iosInfo;
            deviceModel = ios.utsname.machine;
            osVersion = 'iOS ${ios.systemVersion}';
          case TargetPlatform.android:
            platformName = 'Android';
            final android = await DeviceInfoPlugin().androidInfo;
            deviceModel = '${android.manufacturer} ${android.model}'.trim();
            osVersion = 'Android ${android.version.release}';
          case TargetPlatform.macOS:
            platformName = 'macOS';
            final mac = await DeviceInfoPlugin().macOsInfo;
            deviceModel = mac.model;
            osVersion = 'macOS ${mac.osRelease}';
          default:
            platformName = defaultTargetPlatform.name;
            osVersion = defaultTargetPlatform.name;
        }
      }
    } catch (_) {}

    return _EnvDiagnostics(
      appVersion: appVersion,
      buildNumber: buildNumber,
      platformName: platformName,
      osVersion: osVersion,
      deviceModel: deviceModel,
    );
  }

  /// 未安装邮件客户端时的标准兜底弹窗
  static Future<void> _showFallbackDialog(
    BuildContext context,
    String email, {
    required String title,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(
          'No email app was found on this device. Please reach out to us at:\n\n$email',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: email));
              if (ctx.mounted) {
                Navigator.of(ctx).pop();
              }
              if (context.mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  const SnackBar(
                    content: Text('Support email copied to clipboard'),
                  ),
                );
              }
            },
            child: const Text('Copy Email'),
          ),
        ],
      ),
    );
  }
}

class _EnvDiagnostics {
  final String appVersion;
  final String buildNumber;
  final String platformName;
  final String osVersion;
  final String deviceModel;

  const _EnvDiagnostics({
    required this.appVersion,
    required this.buildNumber,
    required this.platformName,
    required this.osVersion,
    required this.deviceModel,
  });
}
