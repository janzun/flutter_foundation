import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// 跨平台网页链接打开工具（支持 iOS / Android / Web / Desktop）
class BrowserUtil {
  BrowserUtil._();

  /// 打开网页链接。
  ///
  /// - 移动端（iOS / Android）默认使用 `LaunchMode.inAppBrowserView`
  ///   （SFSafariViewController / Chrome Custom Tabs），不跳出 App。
  /// - Web 与桌面端（macOS / Windows / Linux）使用外部/新标签页打开。
  static Future<bool> open(String url, {bool inApp = true}) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        !(uri.isScheme('http') || uri.isScheme('https')) ||
        uri.host.isEmpty) {
      return false;
    }

    final isMobile = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android);
    final mode = (inApp && isMobile)
        ? LaunchMode.inAppBrowserView
        : LaunchMode.externalApplication;

    try {
      return await launchUrl(uri, mode: mode);
    } catch (e) {
      debugPrint('BrowserUtil.open failed: $e');
      return false;
    }
  }
}
