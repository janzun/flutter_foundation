/// Metadata describing a single backup archive.
class BackupManifest {
  /// Application identifier that created this backup.
  final String appId;

  /// Data schema version for forward/backward compatibility checks.
  final int schemaVersion;

  /// Optional application version string.
  final String? appVersion;

  /// Optional device name where the backup originated.
  final String? deviceName;

  /// UTC epoch milliseconds when the backup was created.
  final int createdAtMs;

  /// Lowercase hex SHA-256 digest of the `.zip` archive bytes.
  final String sha256;

  /// Archive file size in bytes.
  final int sizeBytes;

  /// Optional application-specific summary metrics (e.g., item counts).
  final Map<String, dynamic> summary;

  const BackupManifest({
    required this.appId,
    required this.schemaVersion,
    this.appVersion,
    this.deviceName,
    required this.createdAtMs,
    required this.sha256,
    this.sizeBytes = 0,
    this.summary = const {},
  });

  DateTime get createdAt =>
      DateTime.fromMillisecondsSinceEpoch(createdAtMs, isUtc: true);

  BackupManifest copyWith({
    String? appId,
    int? schemaVersion,
    String? appVersion,
    String? deviceName,
    int? createdAtMs,
    String? sha256,
    int? sizeBytes,
    Map<String, dynamic>? summary,
  }) {
    return BackupManifest(
      appId: appId ?? this.appId,
      schemaVersion: schemaVersion ?? this.schemaVersion,
      appVersion: appVersion ?? this.appVersion,
      deviceName: deviceName ?? this.deviceName,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      sha256: sha256 ?? this.sha256,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      summary: summary ?? this.summary,
    );
  }

  Map<String, dynamic> toJson() => {
        'appId': appId,
        'schemaVersion': schemaVersion,
        if (appVersion != null) 'appVersion': appVersion,
        if (deviceName != null) 'deviceName': deviceName,
        'createdAtMs': createdAtMs,
        'sha256': sha256,
        'sizeBytes': sizeBytes,
        'summary': summary,
      };

  factory BackupManifest.fromJson(Map<String, dynamic> json) {
    return BackupManifest(
      appId: json['appId'] as String? ?? '',
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
      appVersion: json['appVersion'] as String?,
      deviceName: json['deviceName'] as String?,
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      sha256: json['sha256'] as String? ?? '',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      summary: (json['summary'] as Map<String, dynamic>?) ?? const {},
    );
  }
}
