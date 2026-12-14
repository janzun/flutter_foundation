import 'backup_manifest.dart';
import 'backup_state.dart';

/// Exception thrown internally or by providers with a structured [BackupErrorCode].
class BackupException implements Exception {
  final BackupErrorCode code;
  final String message;
  final Object? cause;

  const BackupException(this.code, this.message, {this.cause});

  @override
  String toString() => 'BackupException(${code.name}): $message';
}

/// Result wrapper returned by public [Backup] operations without throwing.
class BackupResult<T> {
  final T? data;
  final BackupErrorCode? errorCode;
  final String? errorMessage;

  const BackupResult._({
    this.data,
    this.errorCode,
    this.errorMessage,
  });

  const BackupResult.ok(T value) : this._(data: value);

  const BackupResult.err(BackupErrorCode code, String message)
      : this._(errorCode: code, errorMessage: message);

  bool get isOk => errorCode == null;
  bool get isErr => errorCode != null;

  R fold<R>(
    R Function(T data) onOk,
    R Function(BackupErrorCode code, String message) onErr,
  ) {
    if (isOk) {
      return onOk(data as T);
    }
    return onErr(errorCode!, errorMessage ?? 'Unknown backup error');
  }
}

/// Metadata returned by [Backup.checkRemoteBackup].
class RemoteBackupProbe {
  final bool exists;
  final BackupManifest? manifest;
  final String providerId;

  const RemoteBackupProbe({
    required this.exists,
    required this.providerId,
    this.manifest,
  });
}
