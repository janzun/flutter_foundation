import 'dart:io';
import 'package:core_database/core_database.dart';
import 'package:flutter_test/flutter_test.dart';

class _DummyEntity {}

class _DummyDao extends BaseIsarDao<_DummyEntity> {
  const _DummyDao();
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('core_database_test_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('IsarDatabase lifecycle guards', () {
    test('throws StateError when accessed before init', () {
      expect(IsarDatabase.instance.isOpen, isFalse);
      expect(() => IsarDatabase.instance.isar, throwsStateError);
    });

    test('rejects empty schemas and unsafe database names', () {
      expect(
        () => IsarDatabase.instance.init(
          directory: tempDir.path,
          schemas: const [],
        ),
        throwsArgumentError,
      );

      for (final badName in ['', '   ', '_internal', 'a/b', r'a\b', '../db']) {
        expect(
          () => IsarDatabase.instance.init(
            directory: tempDir.path,
            schemas: const [],
            name: badName,
          ),
          throwsArgumentError,
        );
      }
    });

    test('close is idempotent when unopened', () async {
      expect(await IsarDatabase.instance.close(), isTrue);
    });
  });

  group('BaseIsarDao guards', () {
    const dao = _DummyDao();

    test('getPaged validates negative offset/limit and short-circuits limit == 0', () async {
      await expectLater(
        () => dao.getPaged(offset: -1, limit: 10),
        throwsRangeError,
      );
      await expectLater(
        () => dao.getPaged(offset: 0, limit: -5),
        throwsRangeError,
      );
      expect(await dao.getPaged(offset: 0, limit: 0), isEmpty);
    });
  });

  group('IsarSnapshotUtil guards', () {
    test('createSnapshot rejects empty target path and unopened database', () async {
      await expectLater(
        IsarSnapshotUtil.createSnapshot(targetSnapshotFilePath: '   '),
        throwsArgumentError,
      );
      await expectLater(
        IsarSnapshotUtil.createSnapshot(
          targetSnapshotFilePath: '${tempDir.path}/snap.isar',
        ),
        throwsStateError,
      );
    });

    test('restoreFromSnapshot validates schemas, dbName, file existence & emptiness', () async {
      final missingFile = File('${tempDir.path}/missing.isar');
      final emptyFile = File('${tempDir.path}/empty.isar')..writeAsBytesSync(const []);

      await expectLater(
        IsarSnapshotUtil.restoreFromSnapshot(
          sourceSnapshotFile: missingFile,
          directory: tempDir.path,
          schemas: const [],
        ),
        throwsArgumentError,
      );

      await expectLater(
        IsarSnapshotUtil.restoreFromSnapshot(
          sourceSnapshotFile: emptyFile,
          directory: tempDir.path,
          schemas: const [],
          dbName: '../escape',
        ),
        throwsArgumentError,
      );
    });
  });
}
