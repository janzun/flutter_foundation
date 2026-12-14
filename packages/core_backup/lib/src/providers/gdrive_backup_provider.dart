import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import '../contracts/backup_cloud_provider.dart';
import '../models/backup_manifest.dart';
import '../models/backup_result.dart';
import '../models/backup_state.dart';

/// Android / cross-platform Google Drive hidden `appDataFolder` adapter.
class GoogleDriveBackupProvider implements BackupCloudProvider {
  GoogleDriveBackupProvider({
    GoogleSignIn? googleSignIn,
    Future<drive.DriveApi?> Function()? driveApiFactory,
  })  : _googleSignIn = googleSignIn ??
            GoogleSignIn(scopes: const [drive.DriveApi.driveAppdataScope]),
        _driveApiFactory = driveApiFactory;

  static const String _appDataFolder = 'appDataFolder';
  static const String _manifestFileName = 'manifest.json';
  static const String _archiveFileName = 'latest_backup.zip';

  final GoogleSignIn _googleSignIn;
  final Future<drive.DriveApi?> Function()? _driveApiFactory;
  drive.DriveApi? _cachedApi;

  @override
  String get providerId => 'google_drive';

  @override
  Future<bool> ensureAuthorized({bool silentOnly = true}) async {
    if (_driveApiFactory != null) {
      _cachedApi ??= await _driveApiFactory();
      return _cachedApi != null;
    }

    try {
      GoogleSignInAccount? account = _googleSignIn.currentUser;
      account ??= await _googleSignIn.signInSilently();

      if (account == null && !silentOnly) {
        account = await _googleSignIn.signIn();
      }
      if (account == null) return false;

      if (!silentOnly) {
        final hasScope = await _googleSignIn.canAccessScopes(
          const [drive.DriveApi.driveAppdataScope],
        );
        if (!hasScope) {
          final granted = await _googleSignIn.requestScopes(
            const [drive.DriveApi.driveAppdataScope],
          );
          if (!granted) return false;
        }
      }

      final client = await _googleSignIn.authenticatedClient();
      if (client == null) return false;

      _cachedApi = drive.DriveApi(client);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> disconnect() async {
    _cachedApi = null;
    if (_driveApiFactory == null) {
      try {
        await _googleSignIn.disconnect();
      } catch (_) {
        await _googleSignIn.signOut();
      }
    }
  }

  @override
  Future<BackupManifest?> fetchRemoteManifest() async {
    final api = await _requireApi();
    final fileId = await _findFileId(api, _manifestFileName);
    if (fileId == null) return null;

    final media = await api.files.get(
      fileId,
      downloadOptions: drive.DownloadOptions.fullMedia,
    );
    if (media is! drive.Media) return null;

    final bytes = await media.stream.expand((chunk) => chunk).toList();
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) return null;
    return BackupManifest.fromJson(decoded);
  }

  @override
  Future<void> uploadPackage({
    required File archiveFile,
    required BackupManifest manifest,
    void Function(double progress)? onProgress,
  }) async {
    final api = await _requireApi();

    // 1. Upload or overwrite archive.
    final totalBytes = await archiveFile.length();
    var sentBytes = 0;
    final archiveStream = archiveFile.openRead().map((chunk) {
      sentBytes += chunk.length;
      if (totalBytes > 0) {
        onProgress?.call((sentBytes / totalBytes).clamp(0.0, 1.0));
      }
      return chunk;
    });

    await _upsertFile(
      api: api,
      fileName: _archiveFileName,
      media: drive.Media(archiveStream, totalBytes),
      mimeType: 'application/zip',
    );

    // 2. Upload or overwrite manifest.json.
    final manifestBytes = utf8.encode(jsonEncode(manifest.toJson()));
    await _upsertFile(
      api: api,
      fileName: _manifestFileName,
      media: drive.Media(
        Stream<List<int>>.value(manifestBytes),
        manifestBytes.length,
      ),
      mimeType: 'application/json',
    );
  }

  @override
  Future<void> downloadPackage({
    required File targetFile,
    void Function(double progress)? onProgress,
  }) async {
    final api = await _requireApi();
    final fileId = await _findFileId(api, _archiveFileName);
    if (fileId == null) {
      throw const BackupException(
        BackupErrorCode.remoteNotFound,
        'No backup archive found in Google Drive appDataFolder.',
      );
    }

    final media = await api.files.get(
      fileId,
      downloadOptions: drive.DownloadOptions.fullMedia,
    );
    if (media is! drive.Media) {
      throw const BackupException(
        BackupErrorCode.providerError,
        'Unexpected response while downloading from Google Drive.',
      );
    }

    if (!targetFile.parent.existsSync()) {
      await targetFile.parent.create(recursive: true);
    }

    final sink = targetFile.openWrite();
    final totalBytes = media.length ?? 0;
    var received = 0;
    try {
      await for (final chunk in media.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (totalBytes > 0) {
          onProgress?.call((received / totalBytes).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  Future<drive.DriveApi> _requireApi() async {
    if (_cachedApi != null) return _cachedApi!;
    final ok = await ensureAuthorized(silentOnly: true);
    if (!ok || _cachedApi == null) {
      throw const BackupException(
        BackupErrorCode.authExpired,
        'Google Drive authorization required.',
      );
    }
    return _cachedApi!;
  }

  Future<String?> _findFileId(drive.DriveApi api, String fileName) async {
    final list = await api.files.list(
      spaces: _appDataFolder,
      q: "name = '$fileName' and '$_appDataFolder' in parents and trashed = false",
      orderBy: 'modifiedTime desc',
      pageSize: 1,
      $fields: 'files(id, name)',
    );
    final files = list.files;
    if (files == null || files.isEmpty) return null;
    return files.first.id;
  }

  Future<void> _upsertFile({
    required drive.DriveApi api,
    required String fileName,
    required drive.Media media,
    required String mimeType,
  }) async {
    final existingId = await _findFileId(api, fileName);
    if (existingId != null) {
      // Do NOT pass `parents` on files.update in Drive API v3.
      final metadata = drive.File()
        ..name = fileName
        ..mimeType = mimeType;
      await api.files.update(metadata, existingId, uploadMedia: media);
    } else {
      final metadata = drive.File()
        ..name = fileName
        ..mimeType = mimeType
        ..parents = const [_appDataFolder];
      await api.files.create(metadata, uploadMedia: media);
    }
  }
}
