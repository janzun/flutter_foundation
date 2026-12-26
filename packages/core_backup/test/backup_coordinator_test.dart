import 'dart:async';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:core_backup/core_backup.dart';
import 'package:core_backup/src/engine/backup_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDataSource extends BackupDataSource {
  String content = 'initial_db_state';
  int exportCount = 0;

  @override
  Future<void> exportToStaging(Directory stagingDir) async {
    exportCount++;
    await File(p.join(stagingDir.path, 'db.txt')).writeAsString(content);
  }

  @override
  Future<void> restoreFromStaging(
    Directory stagingDir,
    BackupManifest manifest,
  ) async {
    content = await File(p.join(stagingDir.path, 'db.txt')).readAsString();
  }
}

class _FakeCloudProvider implements BackupCloudProvider {
  @override
  String get providerId => 'google_drive';

  bool authorized = true;
  bool lastSilentOnly = true;
  BackupManifest? remoteManifest;
  File? uploadedZipCopy;
  Completer<void>? uploadGate;
  final Directory storageDir;

  _FakeCloudProvider(this.storageDir);

  @override
  Future<bool> ensureAuthorized({bool silentOnly = true}) async {
    lastSilentOnly = silentOnly;
    return authorized;
  }

  @override
  Future<void> disconnect() async {
    authorized = false;
  }

  @override
  Future<BackupManifest?> fetchRemoteManifest() async => remoteManifest;

  @override
  Future<void> uploadPackage({
    required File archiveFile,
    required BackupManifest manifest,
    void Function(double progress)? onProgress,
  }) async {
    if (uploadGate != null) {
      await uploadGate!.future;
    }
    final dest = File(p.join(storageDir.path, 'remote_latest.zip'));
    await archiveFile.copy(dest.path);
    uploadedZipCopy = dest;
    remoteManifest = manifest;
    onProgress?.call(1.0);
  }

  @override
  Future<void> downloadPackage({
    required File targetFile,
    void Function(double progress)? onProgress,
  }) async {
    await uploadedZipCopy!.copy(targetFile.path);
    onProgress?.call(1.0);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  late _FakeDataSource dataSource;
  late _FakeCloudProvider provider;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempRoot = Directory.systemTemp.createTempSync('coordinator_test_');
    dataSource = _FakeDataSource();
    provider = _FakeCloudProvider(tempRoot);
  });

  tearDown(() async {
    if (tempRoot.existsSync()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('isPro == false blocks manual syncNow and skips markDirty', () async {
    final coordinator = BackupCoordinator(
      config: BackupConfig(
        appId: 'app_1',
        isPro: () => false,
        excludeFromSystemBackupWhenPro: false,
      ),
      dataSource: dataSource,
      provider: provider,
      tempDirProvider: () async => tempRoot,
      connectivityChecker: () async => [ConnectivityResult.wifi],
    );
    await coordinator.initialize();

    await coordinator.markDirty();
    expect(dataSource.exportCount, 0);

    final res = await coordinator.syncNow();
    expect(res.isErr, isTrue);
    expect(res.errorCode, BackupErrorCode.notPro);
    await coordinator.dispose();
  });

  test('silentOnly auth failure transitions to BackupAuthExpired', () async {
    provider.authorized = false;
    final coordinator = BackupCoordinator(
      config: BackupConfig(
        appId: 'app_2',
        isPro: () => true,
        excludeFromSystemBackupWhenPro: false,
        debounceDuration: Duration.zero,
      ),
      dataSource: dataSource,
      provider: provider,
      tempDirProvider: () async => tempRoot,
      connectivityChecker: () async => [ConnectivityResult.wifi],
    );
    await coordinator.initialize();

    final res = await coordinator.syncNow(allowInteractiveAuth: false);
    expect(res.isErr, isTrue);
    expect(res.errorCode, BackupErrorCode.authExpired);
    expect(provider.lastSilentOnly, isTrue);
    expect(coordinator.stateNotifier.value, isA<BackupAuthExpired>());
    await coordinator.dispose();
  });

  test('single-flight lock rejects concurrent syncNow calls', () async {
    provider.uploadGate = Completer<void>();
    final coordinator = BackupCoordinator(
      config: BackupConfig(
        appId: 'app_3',
        isPro: () => true,
        excludeFromSystemBackupWhenPro: false,
      ),
      dataSource: dataSource,
      provider: provider,
      tempDirProvider: () async => tempRoot,
      connectivityChecker: () async => [ConnectivityResult.wifi],
    );
    await coordinator.initialize();

    final firstFuture = coordinator.syncNow();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final secondRes = await coordinator.syncNow();
    expect(secondRes.isErr, isTrue);

    provider.uploadGate!.complete();
    final firstRes = await firstFuture;
    expect(firstRes.isOk, isTrue);
    await coordinator.dispose();
  });

  test('full cloud sync and restore roundtrip cleans up staging', () async {
    final coordinator = BackupCoordinator(
      config: BackupConfig(
        appId: 'app_4',
        isPro: () => true,
        excludeFromSystemBackupWhenPro: false,
      ),
      dataSource: dataSource,
      provider: provider,
      tempDirProvider: () async => tempRoot,
      connectivityChecker: () async => [ConnectivityResult.wifi],
    );
    await coordinator.initialize();

    dataSource.content = 'precious_user_data';
    final syncRes = await coordinator.syncNow();
    expect(syncRes.isOk, isTrue);

    dataSource.content = 'corrupted_local_state';
    final restoreRes = await coordinator.restoreFromCloud();
    expect(restoreRes.isOk, isTrue);
    expect(dataSource.content, 'precious_user_data');
    expect(coordinator.stateNotifier.value, isA<BackupIdle>());
    await coordinator.dispose();
  });

  test('single-flight lock blocks concurrent syncNow even before async isPro resolves', () async {
    final proGate = Completer<bool>();
    final coordinator = BackupCoordinator(
      config: BackupConfig(
        appId: 'app_5',
        isPro: () => proGate.future,
        excludeFromSystemBackupWhenPro: false,
      ),
      dataSource: dataSource,
      provider: provider,
      tempDirProvider: () async => tempRoot,
      connectivityChecker: () async => [ConnectivityResult.wifi],
    );
    await coordinator.initialize();

    final firstFuture = coordinator.syncNow();
    final secondRes = await coordinator.syncNow();
    expect(secondRes.isErr, isTrue);
    expect(secondRes.errorCode, BackupErrorCode.providerError);

    proGate.complete(true);
    final firstRes = await firstFuture;
    expect(firstRes.isOk, isTrue);
    await coordinator.dispose();
  });

  test('markDirty during in-flight sync preserves dirty flag', () async {
    provider.uploadGate = Completer<void>();
    final coordinator = BackupCoordinator(
      config: BackupConfig(
        appId: 'app_6',
        isPro: () => true,
        excludeFromSystemBackupWhenPro: false,
        debounceDuration: const Duration(hours: 1),
      ),
      dataSource: dataSource,
      provider: provider,
      tempDirProvider: () async => tempRoot,
      connectivityChecker: () async => [ConnectivityResult.wifi],
    );
    await coordinator.initialize();

    final syncFuture = coordinator.syncNow();
    await Future<void>.delayed(const Duration(milliseconds: 30));

    // Mutate while upload is still running
    await coordinator.markDirty();
    provider.uploadGate!.complete();
    final res = await syncFuture;
    expect(res.isOk, isTrue);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('core_backup_dirty_app_6'), isTrue);
    await coordinator.dispose();
  });

  test('restoreFromCloud rejects invalid remote sha256 and handles authExpired', () async {
    final coordinator = BackupCoordinator(
      config: BackupConfig(
        appId: 'app_7',
        isPro: () => true,
        excludeFromSystemBackupWhenPro: false,
      ),
      dataSource: dataSource,
      provider: provider,
      tempDirProvider: () async => tempRoot,
      connectivityChecker: () async => [ConnectivityResult.wifi],
    );
    await coordinator.initialize();

    provider.remoteManifest = const BackupManifest(
      appId: 'app_7',
      schemaVersion: 1,
      createdAtMs: 1700000000000,
      sha256: '',
    );
    final invalidRes = await coordinator.restoreFromCloud();
    expect(invalidRes.isErr, isTrue);
    expect(invalidRes.errorCode, BackupErrorCode.corruptArchive);

    provider.authorized = false;
    final authRes = await coordinator.restoreFromCloud();
    expect(authRes.isErr, isTrue);
    expect(authRes.errorCode, BackupErrorCode.authExpired);
    expect(coordinator.stateNotifier.value, isA<BackupAuthExpired>());
    await coordinator.dispose();
  });

  test('exportLocalZip and importLocalZip validate appId and clear dirty flag', () async {
    final coordinator = BackupCoordinator(
      config: BackupConfig(
        appId: 'app_8',
        isPro: () => true,
        excludeFromSystemBackupWhenPro: false,
        debounceDuration: const Duration(hours: 1),
      ),
      dataSource: dataSource,
      provider: provider,
      tempDirProvider: () async => tempRoot,
      connectivityChecker: () async => [ConnectivityResult.wifi],
    );
    await coordinator.initialize();

    dataSource.content = 'local_export_data';
    final exportRes = await coordinator.exportLocalZip(
      customFileName: 'local_export.zip',
    );
    expect(exportRes.isOk, isTrue);

    await coordinator.markDirty();
    dataSource.content = 'wiped';
    final importRes = await coordinator.importLocalZip(exportRes.data!);
    expect(importRes.isOk, isTrue);
    expect(dataSource.content, 'local_export_data');
    expect((coordinator.stateNotifier.value as BackupIdle).lastManifest?.appId, 'app_8');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('core_backup_dirty_app_8'), isFalse);
    await coordinator.dispose();
  });
}
