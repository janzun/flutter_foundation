import 'dart:convert';
import 'dart:io';
import 'package:core_backup/core_backup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

class _FakeDriveHttpClient extends http.BaseClient {
  String? existingFileId;
  bool sawCreate = false;
  bool sawUpdate = false;
  bool updateIncludedParents = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final uri = request.url.toString();
    final method = request.method;

    // 1. files.list
    if (method == 'GET' && uri.contains('/drive/v3/files?')) {
      final files = existingFileId == null
          ? <Map<String, dynamic>>[]
          : [
              {'id': existingFileId, 'name': 'latest_backup.zip'}
            ];
      return _jsonResponse({'files': files});
    }

    // 2. files.create (multipart upload)
    if (method == 'POST' && uri.contains('/upload/drive/v3/files')) {
      sawCreate = true;
      await request.finalize().drain<void>();
      return _jsonResponse({'id': 'new_file_123', 'name': 'latest_backup.zip'});
    }

    // 3. files.update (PATCH)
    if (method == 'PATCH' && uri.contains('/upload/drive/v3/files/')) {
      sawUpdate = true;
      final bodyBytes = await request.finalize().expand((e) => e).toList();
      final bodyStr = utf8.decode(bodyBytes, allowMalformed: true);
      if (bodyStr.contains('"parents"')) {
        updateIncludedParents = true;
      }
      return _jsonResponse({'id': existingFileId, 'name': 'latest_backup.zip'});
    }

    return _jsonResponse({}, statusCode: 404);
  }

  http.StreamedResponse _jsonResponse(
    Map<String, dynamic> body, {
    int statusCode = 200,
  }) {
    final bytes = utf8.encode(jsonEncode(body));
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      statusCode,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}

void main() {
  group('GoogleDriveBackupProvider', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('gdrive_test_');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('calls files.create when remote file does not exist', () async {
      final client = _FakeDriveHttpClient()..existingFileId = null;
      final provider = GoogleDriveBackupProvider(
        driveApiFactory: () async => drive.DriveApi(client),
      );

      final zipFile = File(p.join(tempDir.path, 'test.zip'));
      await zipFile.writeAsBytes([1, 2, 3, 4]);

      await provider.uploadPackage(
        archiveFile: zipFile,
        manifest: const BackupManifest(
          appId: 'app',
          schemaVersion: 1,
          createdAtMs: 1700000000000,
          sha256: 'abc',
        ),
      );

      expect(client.sawCreate, isTrue);
      expect(client.sawUpdate, isFalse);
    });

    test('calls files.update without parents when fileId already exists', () async {
      final client = _FakeDriveHttpClient()..existingFileId = 'existing_999';
      final provider = GoogleDriveBackupProvider(
        driveApiFactory: () async => drive.DriveApi(client),
      );

      final zipFile = File(p.join(tempDir.path, 'test.zip'));
      await zipFile.writeAsBytes([1, 2, 3, 4]);

      await provider.uploadPackage(
        archiveFile: zipFile,
        manifest: const BackupManifest(
          appId: 'app',
          schemaVersion: 1,
          createdAtMs: 1700000000000,
          sha256: 'abc',
        ),
      );

      expect(client.sawUpdate, isTrue);
      expect(client.sawCreate, isFalse);
      expect(client.updateIncludedParents, isFalse);
    });

    test('maps persistent HTTP 401 to BackupErrorCode.authExpired', () async {
      final unauthClient = _StatusCodeHttpClient(401);
      final provider = GoogleDriveBackupProvider(
        driveApiFactory: () async => drive.DriveApi(unauthClient),
      );

      await expectLater(
        provider.fetchRemoteManifest(),
        throwsA(
          isA<BackupException>().having(
            (e) => e.code,
            'code',
            BackupErrorCode.authExpired,
          ),
        ),
      );
    });
  });
}

class _StatusCodeHttpClient extends http.BaseClient {
  final int statusCode;
  _StatusCodeHttpClient(this.statusCode);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    await request.finalize().drain<void>();
    return http.StreamedResponse(
      Stream<List<int>>.value(
        utf8.encode(jsonEncode({
          'error': {'code': statusCode, 'message': 'Unauthorized'},
        })),
      ),
      statusCode,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}
