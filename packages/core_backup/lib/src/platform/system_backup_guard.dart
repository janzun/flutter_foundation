import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Controls OS-level backup exclusion (`NSURLIsExcludedFromBackupKey`) on iOS and macOS.
class SystemBackupGuard {
  SystemBackupGuard._();

  static const MethodChannel _channel =
      MethodChannel('com.janzun.core_backup/system_guard');

  /// Sets `NSURLIsExcludedFromBackupKey` for every existing path in [paths].
  ///
  /// Safely no-ops on non-Apple platforms (Android, Windows, Linux) and isolates per-path native errors.
  static Future<void> setExcludedFromBackup({
    required List<String> paths,
    required bool excluded,
  }) async {
    if (!Platform.isIOS && !Platform.isMacOS) return;
    if (paths.isEmpty) return;

    for (final path in paths) {
      if (path.isEmpty) continue;
      if (!File(path).existsSync() && !Directory(path).existsSync()) {
        continue;
      }
      try {
        await _channel.invokeMethod<void>('setExcludedFromBackup', {
          'path': path,
          'excluded': excluded,
        });
      } on MissingPluginException {
        // Ignore if native plugin is not registered (e.g., unit tests).
      } on PlatformException catch (e) {
        debugPrint(
          'SystemBackupGuard.setExcludedFromBackup warning for "$path": ${e.code} ${e.message}',
        );
      }
    }
  }
}
