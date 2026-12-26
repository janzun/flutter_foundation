import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../model/device_context.dart';

/// 设备硬件与环境上下文采集服务
///
/// ⚠️【合规注意】：
/// 1. 本服务采集设备硬件特征（如 Android Build、iOS utsname、IDFV/UUID），
///    **严禁在用户明示同意《隐私政策》与《用户协议》之前调用**。
/// 2. 本服务内部实现**单例强缓存（Fetch Once & Cache Forever）**机制，
///    在 App 运行全生命周期内仅在首次调用时读取一次平台硬件接口，后续永久驻留内存复用，
///    严禁且杜绝高频重复调用底层系统硬件 API，规避隐私检测告警并提升打点性能。
class DeviceCollector {
  DeviceCollector._();

  static DeviceContext? _cachedContext;
  static Future<DeviceContext>? _inFlightFuture;
  static const String _prefKeyDeviceId = 'core_analytics_device_id';

  /// 获取或采集设备上下文信息（全生命周期单例只采集一次，并发调用自动复用在途 Future）
  ///
  /// - [channel]: 应用分发渠道 (如 'appstore', 'google_play', 'xiaomi')
  /// - [customDeviceId]: 外部指定的设备 ID (可选，若不传则由本地持久化 UUID 维护)
  static Future<DeviceContext> collectOnce({
    String? channel,
    String? customDeviceId,
  }) async {
    // 若已缓存，直接返回内存快照，绝不触发平台插件调用
    if (_cachedContext != null) {
      return _cachedContext!;
    }
    if (_inFlightFuture != null) {
      return _inFlightFuture!;
    }

    final future = _collectInternal(
      channel: channel,
      customDeviceId: customDeviceId,
    );
    _inFlightFuture = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightFuture, future)) {
        _inFlightFuture = null;
      }
    }
  }

  static Future<DeviceContext> _collectInternal({
    String? channel,
    String? customDeviceId,
  }) async {
    // 优先独立读取或持久化 deviceId，避免后续硬件接口异常导致设备 ID 丢失轮转
    final deviceId = customDeviceId ?? await _getOrCreateDeviceId();

    try {
      // 1. 读取应用信息 (package_info_plus)
      final packageInfo = await PackageInfo.fromPlatform();
      final appVersion = packageInfo.version;
      final buildNumber = packageInfo.buildNumber;

      // 2. 读取硬件与操作系统平台信息 (device_info_plus)
      final deviceInfoPlugin = DeviceInfoPlugin();
      String platformName = 'unknown';
      String deviceBrand = 'unknown';
      String deviceModel = 'unknown';
      String osVersion = 'unknown';

      if (kIsWeb) {
        platformName = 'web';
        final webInfo = await deviceInfoPlugin.webBrowserInfo;
        deviceBrand = webInfo.browserName.name;
        // 避免上报 300+ 字符原始 userAgent 造成单条体积膨胀或字段超长
        deviceModel = webInfo.browserName.name;
        osVersion = webInfo.platform ?? 'web';
      } else if (defaultTargetPlatform == TargetPlatform.android) {
        platformName = 'android';
        final androidInfo = await deviceInfoPlugin.androidInfo;
        deviceBrand = androidInfo.brand.isNotEmpty ? androidInfo.brand : 'Android';
        deviceModel = androidInfo.model.isNotEmpty ? androidInfo.model : 'Unknown';
        osVersion = 'Android ${androidInfo.version.release} (SDK ${androidInfo.version.sdkInt})';
      } else if (defaultTargetPlatform == TargetPlatform.iOS) {
        platformName = 'ios';
        final iosInfo = await deviceInfoPlugin.iosInfo;
        deviceBrand = 'Apple';
        deviceModel = iosInfo.utsname.machine.isNotEmpty ? iosInfo.utsname.machine : iosInfo.model;
        osVersion = '${iosInfo.systemName} ${iosInfo.systemVersion}';
      } else if (defaultTargetPlatform == TargetPlatform.macOS) {
        platformName = 'macos';
        final macInfo = await deviceInfoPlugin.macOsInfo;
        deviceBrand = 'Apple';
        deviceModel = macInfo.model;
        osVersion = 'macOS ${macInfo.osRelease}';
      } else if (defaultTargetPlatform == TargetPlatform.windows) {
        platformName = 'windows';
        final winInfo = await deviceInfoPlugin.windowsInfo;
        deviceBrand = 'PC';
        // 严禁采集 computerName（含用户姓名/主机名 PII），仅采集非个人系统型号
        deviceModel = winInfo.productName.isNotEmpty ? winInfo.productName : 'Windows PC';
        osVersion = 'Windows ${winInfo.displayVersion}';
      }

      // 3. 读取屏幕分辨率与语言环境 (PlatformDispatcher)
      final dispatcher = WidgetsBinding.instance.platformDispatcher;
      int? screenWidth;
      int? screenHeight;
      if (dispatcher.views.isNotEmpty) {
        final physicalSize = dispatcher.views.first.physicalSize;
        screenWidth = physicalSize.width.toInt();
        screenHeight = physicalSize.height.toInt();
      }

      final locale = dispatcher.locale;
      final countryCode = locale.countryCode;
      final language = locale.toLanguageTag();

      final context = DeviceContext(
        deviceId: deviceId,
        deviceBrand: deviceBrand,
        deviceModel: deviceModel,
        platform: platformName,
        osVersion: osVersion,
        appVersion: appVersion,
        buildNumber: buildNumber,
        channel: channel,
        screenWidth: screenWidth,
        screenHeight: screenHeight,
        countryCode: countryCode,
        language: language,
      );
      _cachedContext = context;
      return context;
    } catch (e, stack) {
      debugPrint('DeviceCollector.collectOnce failed: $e\n$stack');
      // 异常兜底不永久写入 _cachedContext，允许后续重试采集完整环境信息
      return DeviceContext(
        deviceId: deviceId,
        deviceBrand: 'unknown',
        deviceModel: 'unknown',
        platform: kIsWeb ? 'web' : defaultTargetPlatform.name.toLowerCase(),
        osVersion: 'unknown',
        appVersion: '1.0.0',
        buildNumber: '1',
        channel: channel,
      );
    }
  }

  /// 获取或持久化生成设备 ID
  static Future<String> _getOrCreateDeviceId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var id = prefs.getString(_prefKeyDeviceId);
      if (id == null || id.isEmpty) {
        id = const Uuid().v4();
        await prefs.setString(_prefKeyDeviceId, id);
      }
      return id;
    } catch (_) {
      return const Uuid().v4();
    }
  }

  /// 仅用于单元测试清理缓存
  @visibleForTesting
  static void resetCacheForTesting() {
    _cachedContext = null;
    _inFlightFuture = null;
  }
}
