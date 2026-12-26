import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:isar_community/isar.dart';
import '../engine/isar_database.dart';

/// Isar 数据库快照与单库导入/导出工具。
///
/// 遵循单一职责与低耦合原则：
/// 1. 仅负责 Isar 数据库自身的快照导出（临时文件 + 原子重命名覆盖）与快照恢复。
/// 2. 不依赖任何 UI、路径服务或分享逻辑。
/// 3. 与外部复合备份工具（如 `core_backup`）解耦对接。
class IsarSnapshotUtil {
  IsarSnapshotUtil._();

  static int _tempSeq = 0;
  static final Map<String, Future<void>> _restoreLocks = {};

  static String _joinPath(String dir, String fileName) {
    final sep = Platform.pathSeparator;
    final cleanDir = dir.endsWith('/') || dir.endsWith('\\')
        ? dir.substring(0, dir.length - 1)
        : dir;
    return '$cleanDir$sep$fileName';
  }

  static String _canonicalOrNormalized(String path) {
    try {
      final f = File(path);
      if (f.existsSync()) return f.resolveSymbolicLinksSync();
      final parent = f.parent;
      if (parent.existsSync()) {
        final name = f.uri.pathSegments.isNotEmpty
            ? f.uri.pathSegments.last
            : path;
        return _joinPath(parent.resolveSymbolicLinksSync(), name);
      }
    } catch (_) {}
    return path;
  }

  static Future<T> _withRestoreLock<T>(
    String dbName,
    Future<T> Function() action,
  ) {
    final prev = _restoreLocks[dbName] ?? Future<void>.value();
    final completer = Completer<T>();
    final next = prev.catchError((_) {}).then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    _restoreLocks[dbName] = next;
    next.whenComplete(() {
      if (identical(_restoreLocks[dbName], next)) {
        _restoreLocks.remove(dbName);
      }
    });
    return completer.future;
  }

  /// 为当前打开的 Isar 数据库创建原子快照文件。
  ///
  /// - [targetSnapshotFilePath]: 快照目标文件的绝对路径（如 `/path/to/snapshot.isar`）。
  /// - [isar]: 可选。若不提供则使用默认单例 [IsarDatabase.instance.isar]。
  ///
  /// 先写入同目录唯一临时文件再原子重命名，失败时保留已有旧快照且绝不误删活库文件。
  static Future<File> createSnapshot({
    required String targetSnapshotFilePath,
    Isar? isar,
  }) async {
    if (targetSnapshotFilePath.trim().isEmpty) {
      throw ArgumentError.value(
        targetSnapshotFilePath,
        'targetSnapshotFilePath',
        'Target snapshot path must not be empty.',
      );
    }

    final activeIsar = isar ?? IsarDatabase.instance.isar;
    if (!activeIsar.isOpen) {
      throw StateError(
        'Cannot create snapshot: Isar instance "${activeIsar.name}" is closed.',
      );
    }

    final targetFile = File(targetSnapshotFilePath);
    final parentDir = targetFile.parent;
    if (!await parentDir.exists()) {
      await parentDir.create(recursive: true);
    }

    // 防止目标路径指向当前活库或其锁文件
    final livePath = activeIsar.path;
    if (livePath != null && livePath.isNotEmpty) {
      final targetCanon = _canonicalOrNormalized(targetSnapshotFilePath);
      final liveCanon = _canonicalOrNormalized(livePath);
      final lockCanon = _canonicalOrNormalized('$livePath.lock');
      if (targetCanon == liveCanon || targetCanon == lockCanon) {
        throw ArgumentError(
          'Target snapshot path cannot point to the live Isar database or lock file.',
        );
      }
    }

    final tempPath =
        '$targetSnapshotFilePath.${DateTime.now().microsecondsSinceEpoch}.${_tempSeq++}.snap_tmp';
    final tempFile = File(tempPath);

    try {
      await activeIsar.copyToFile(tempPath);
      return await tempFile.rename(targetSnapshotFilePath);
    } catch (_) {
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// 从外部快照文件还原 Isar 数据库，并重新打开数据库就绪。
  ///
  /// 具备工业级原子回滚与防毁库保障：
  /// 1. 前置校验快照有效性、路径非自引用、Schema 与 dbName 合法性，并先把快照拷贝到目标同目录暂存文件；
  /// 2. 串行锁下安全关闭当前同名实例（校验多 Isolate 是否完全关闭），绝不误关无关命名库；
  /// 3. 将旧库重命名为唯一 `.rollback_tmp`，本地原子重命名暂存快照就位；
  /// 4. 打开并校验新库，仅在打开成功后于独立容错块清理回滚文件；
  /// 5. 若打开失败，关闭残留句柄、清除损坏主库与 `.isar.lock`、还原回滚文件并重连旧库，再向上抛出原异常。
  static Future<Isar> restoreFromSnapshot({
    required File sourceSnapshotFile,
    required String directory,
    required List<CollectionSchema<dynamic>> schemas,
    String dbName = Isar.defaultName,
    int? maxSizeMiB,
    bool? relaxedDurability,
    bool? inspector,
    CompactCondition? compactOnLaunch,
  }) async {
    if (schemas.isEmpty) {
      throw ArgumentError.value(schemas, 'schemas', 'At least one schema is required.');
    }
    if (dbName.trim().isEmpty ||
        dbName.startsWith('_') ||
        dbName.contains('/') ||
        dbName.contains('\\') ||
        dbName.contains('..')) {
      throw ArgumentError.value(dbName, 'dbName', 'Invalid Isar database name.');
    }
    if (!await sourceSnapshotFile.exists()) {
      throw ArgumentError(
        'Source snapshot file does not exist: ${sourceSnapshotFile.path}',
      );
    }
    final sourceLength = await sourceSnapshotFile.length();
    if (sourceLength <= 0) {
      throw ArgumentError(
        'Source snapshot file is empty: ${sourceSnapshotFile.path}',
      );
    }

    return _withRestoreLock(dbName, () async {
      final targetDir = Directory(directory);
      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }

      final baseIsarFile = File(_joinPath(targetDir.path, '$dbName.isar'));
      final lockFile = File(_joinPath(targetDir.path, '$dbName.isar.lock'));
      final ts = '${DateTime.now().microsecondsSinceEpoch}_${_tempSeq++}';
      final stagingFile = File(_joinPath(targetDir.path, '$dbName.isar.$ts.staging_tmp'));
      final rollbackFile = File(_joinPath(targetDir.path, '$dbName.isar.$ts.rollback_tmp'));

      // 路径别名保护：严禁源快照指向主库或锁文件本身
      final srcCanon = _canonicalOrNormalized(sourceSnapshotFile.path);
      final baseCanon = _canonicalOrNormalized(baseIsarFile.path);
      final lockCanon = _canonicalOrNormalized(lockFile.path);
      if (srcCanon == baseCanon || srcCanon == lockCanon) {
        throw ArgumentError(
          'Source snapshot file cannot be the active database or lock file itself.',
        );
      }

      // 1. 先拷贝快照到同目录暂存文件，将后续动活库窗口缩至瞬间本地 rename
      await sourceSnapshotFile.copy(stagingFile.path);

      final isManagingDefault =
          IsarDatabase.instance.isOpen && IsarDatabase.instance.isar.name == dbName;
      final resolvedMaxSizeMiB =
          maxSizeMiB ?? IsarDatabase.instance.lastMaxSizeMiB;
      final resolvedRelaxedDurability =
          relaxedDurability ?? IsarDatabase.instance.lastRelaxedDurability;
      final resolvedInspector =
          inspector ?? IsarDatabase.instance.lastInspector;
      final resolvedCompact =
          compactOnLaunch ?? IsarDatabase.instance.lastCompactOnLaunch;

      var hadExistingDb = false;
      var movedToRollback = false;

      try {
        // 2. 安全关闭目标同名实例（校验多 Isolate 是否全部关闭）
        if (isManagingDefault) {
          final closed = await IsarDatabase.instance.close();
          if (!closed) {
            throw StateError(
              'Database "$dbName" is still open in another isolate and cannot be restored safely.',
            );
          }
        }
        final existingInstance = Isar.getInstance(dbName);
        if (existingInstance != null && existingInstance.isOpen) {
          final closed = await existingInstance.close();
          if (!closed) {
            throw StateError(
              'Database "$dbName" is still open in another isolate and cannot be restored safely.',
            );
          }
        }

        if (await lockFile.exists()) {
          await lockFile.delete();
        }

        hadExistingDb = await baseIsarFile.exists();

        // 3. 将旧库重命名为唯一回滚备份（绝不提前删除旧库或历史回滚文件）
        if (hadExistingDb) {
          await baseIsarFile.rename(rollbackFile.path);
          movedToRollback = true;
        }

        // 4. 原子就位暂存快照并重新打开验证
        await stagingFile.rename(baseIsarFile.path);

        final Isar newIsar;
        if (isManagingDefault || !IsarDatabase.instance.isOpen) {
          newIsar = await IsarDatabase.instance.init(
            directory: directory,
            schemas: schemas,
            name: dbName,
            maxSizeMiB: resolvedMaxSizeMiB,
            relaxedDurability: resolvedRelaxedDurability,
            inspector: resolvedInspector,
            compactOnLaunch: resolvedCompact,
          );
        } else {
          newIsar = await Isar.open(
            schemas,
            directory: directory,
            name: dbName,
            maxSizeMiB: resolvedMaxSizeMiB,
            relaxedDurability: resolvedRelaxedDurability,
            inspector: resolvedInspector,
            compactOnLaunch: resolvedCompact,
          );
        }

        // 5. 新库已成功打开：在独立容错块中清理回滚备份，绝不进入回滚分支误删活库
        if (movedToRollback && await rollbackFile.exists()) {
          try {
            await rollbackFile.delete();
          } catch (cleanupErr) {
            debugPrint(
              'IsarSnapshotUtil: best-effort cleanup of rollback file failed: $cleanupErr',
            );
          }
        }

        return newIsar;
      } catch (e) {
        // 清理未消费的暂存快照
        if (await stagingFile.exists()) {
          try {
            await stagingFile.delete();
          } catch (_) {}
        }

        // 6. 还原失败自动回滚：先确保无打开句柄，再清坏库与锁文件，还原旧库
        try {
          final stray = Isar.getInstance(dbName);
          if (stray != null && stray.isOpen) {
            await stray.close();
          }
        } catch (_) {}

        if (movedToRollback) {
          if (await baseIsarFile.exists()) {
            try {
              await baseIsarFile.delete();
            } catch (_) {}
          }
          if (await lockFile.exists()) {
            try {
              await lockFile.delete();
            } catch (_) {}
          }

          if (hadExistingDb && await rollbackFile.exists()) {
            try {
              await rollbackFile.rename(baseIsarFile.path);
              if (isManagingDefault || !IsarDatabase.instance.isOpen) {
                await IsarDatabase.instance.init(
                  directory: directory,
                  schemas: schemas,
                  name: dbName,
                  maxSizeMiB: resolvedMaxSizeMiB,
                  relaxedDurability: resolvedRelaxedDurability,
                  inspector: resolvedInspector,
                  compactOnLaunch: resolvedCompact,
                );
              }
            } catch (rollbackErr) {
              debugPrint(
                'IsarSnapshotUtil: rollback failed after restore error ($e): $rollbackErr',
              );
            }
          }
        }

        rethrow;
      }
    });
  }
}
