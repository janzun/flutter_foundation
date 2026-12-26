import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:isar_community/isar.dart';

/// Isar 数据库引擎生命周期管理类。
///
/// 遵循低耦合设计：
/// 1. 不依赖外部路径工具（不调用 PathUtil），由调用方显式传入持久化路径 [directory]。
/// 2. 串行化并发 `init()` / `close()` 调用，规避底层 FFI 打开竞态与句柄泄漏。
/// 3. 启动时自动检测并恢复还原中途崩溃遗留的 `.rollback_tmp` 文件，杜绝真库丢失。
class IsarDatabase {
  IsarDatabase._();

  static final IsarDatabase instance = IsarDatabase._();

  Isar? _isar;
  String? _currentDirectory;
  Set<String> _currentSchemaNames = const {};
  int _lastMaxSizeMiB = Isar.defaultMaxSizeMiB;
  bool _lastRelaxedDurability = true;
  bool _lastInspector = false;
  CompactCondition? _lastCompactOnLaunch;

  Future<void> _lifecycleQueue = Future<void>.value();

  Future<T> _enqueueLifecycle<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _lifecycleQueue = _lifecycleQueue.catchError((_) {}).then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  /// 获取当前已初始化的默认 [Isar] 实例。
  ///
  /// 若未初始化则抛出 [StateError]。
  Isar get isar {
    final current = _isar;
    if (current == null || !current.isOpen) {
      throw StateError(
        'IsarDatabase is not initialized or has been closed. '
        'Call IsarDatabase.instance.init() first.',
      );
    }
    return current;
  }

  /// 检查数据库是否已就绪且处于打开状态。
  bool get isOpen => _isar?.isOpen ?? false;

  /// 最近一次初始化的配置参数（供快照还原回滚时无损沿用）。
  int get lastMaxSizeMiB => _lastMaxSizeMiB;
  bool get lastRelaxedDurability => _lastRelaxedDurability;
  bool get lastInspector => _lastInspector;
  CompactCondition? get lastCompactOnLaunch => _lastCompactOnLaunch;

  static String _normalizeDir(String dir) {
    var d = dir.trim();
    while (d.length > 1 && (d.endsWith('/') || d.endsWith('\\'))) {
      d = d.substring(0, d.length - 1);
    }
    try {
      final directory = Directory(d);
      if (directory.existsSync()) {
        return directory.resolveSymbolicLinksSync();
      }
    } catch (_) {}
    return d;
  }

  static String _joinPath(String dir, String fileName) {
    final sep = Platform.pathSeparator;
    final cleanDir = dir.endsWith('/') || dir.endsWith('\\')
        ? dir.substring(0, dir.length - 1)
        : dir;
    return '$cleanDir$sep$fileName';
  }

  /// 若上一次快照还原中途进程崩溃导致主库缺失但 `.rollback_tmp` 犹在，启动前自动恢复真库
  static Future<void> _recoverOrphanedRollbackIfNeeded(
    String directory,
    String name,
  ) async {
    try {
      final baseFile = File(_joinPath(directory, '$name.isar'));
      if (await baseFile.exists()) return;

      final dir = Directory(directory);
      if (!await dir.exists()) return;

      final prefix = '$name.isar.';
      File? newestRollback;
      DateTime? newestMod;

      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final fileName = entity.uri.pathSegments.isNotEmpty
            ? entity.uri.pathSegments.last
            : '';
        if (fileName == '$name.isar.rollback_tmp' ||
            (fileName.startsWith(prefix) && fileName.endsWith('.rollback_tmp'))) {
          final stat = await entity.stat();
          if (stat.size > 0 &&
              (newestMod == null || stat.modified.isAfter(newestMod))) {
            newestMod = stat.modified;
            newestRollback = entity;
          }
        }
      }

      if (newestRollback != null) {
        final lockFile = File(_joinPath(directory, '$name.isar.lock'));
        if (await lockFile.exists()) {
          try {
            await lockFile.delete();
          } catch (_) {}
        }
        await newestRollback.rename(baseFile.path);
      }
    } catch (e) {
      debugPrint('IsarDatabase._recoverOrphanedRollbackIfNeeded warning: $e');
    }
  }

  /// 初始化并打开 Isar 数据库（并发调用自动串行化防 FFI 竞态）。
  Future<Isar> init({
    required String directory,
    required List<CollectionSchema<dynamic>> schemas,
    String name = Isar.defaultName,
    int maxSizeMiB = Isar.defaultMaxSizeMiB,
    bool relaxedDurability = true,
    bool inspector = false,
    CompactCondition? compactOnLaunch,
  }) {
    if (schemas.isEmpty) {
      throw ArgumentError.value(schemas, 'schemas', 'At least one schema is required.');
    }
    if (name.trim().isEmpty ||
        name.startsWith('_') ||
        name.contains('/') ||
        name.contains('\\') ||
        name.contains('..')) {
      throw ArgumentError.value(name, 'name', 'Invalid Isar database name.');
    }

    return _enqueueLifecycle(() async {
      final normalizedDir = _normalizeDir(directory);
      final requestedSchemaNames = schemas.map((s) => s.name).toSet();

      // 若同名实例已打开，校验目录与 Schema 兼容性后复用
      final existingInstance = Isar.getInstance(name);
      if (existingInstance != null && existingInstance.isOpen) {
        final existingDir = existingInstance.directory != null
            ? _normalizeDir(existingInstance.directory!)
            : _currentDirectory;
        if (existingDir != null && existingDir != normalizedDir) {
          throw StateError(
            'Isar instance "$name" is already open at "$existingDir", '
            'cannot reopen at different directory "$normalizedDir".',
          );
        }
        if (_currentSchemaNames.isNotEmpty &&
            !_currentSchemaNames.containsAll(requestedSchemaNames)) {
          throw StateError(
            'Isar instance "$name" is already open with schemas $_currentSchemaNames, '
            'missing requested schemas: ${requestedSchemaNames.difference(_currentSchemaNames)}.',
          );
        }
        _isar = existingInstance;
        return existingInstance;
      }

      // 若当前单例正持有其他名称的已打开实例，先关闭防止句柄泄漏
      final previous = _isar;
      if (previous != null && previous.isOpen && previous.name != name) {
        await previous.close();
        _isar = null;
      }

      final targetDir = Directory(directory);
      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }

      await _recoverOrphanedRollbackIfNeeded(directory, name);

      final openedIsar = await Isar.open(
        schemas,
        directory: directory,
        name: name,
        maxSizeMiB: maxSizeMiB,
        relaxedDurability: relaxedDurability,
        inspector: inspector,
        compactOnLaunch: compactOnLaunch,
      );

      _isar = openedIsar;
      _currentDirectory = _normalizeDir(directory);
      _currentSchemaNames = requestedSchemaNames;
      _lastMaxSizeMiB = maxSizeMiB;
      _lastRelaxedDurability = relaxedDurability;
      _lastInspector = inspector;
      _lastCompactOnLaunch = compactOnLaunch;
      return openedIsar;
    });
  }

  /// 关闭当前数据库（并发安全）。
  ///
  /// [deleteFromDisk]: 若为 true，关闭同时删除磁盘上的所有数据文件，默认 false。
  Future<bool> close({bool deleteFromDisk = false}) {
    return _enqueueLifecycle(() async {
      final current = _isar;
      if (current == null || !current.isOpen) {
        _isar = null;
        _currentDirectory = null;
        _currentSchemaNames = const {};
        return true;
      }

      final success = await current.close(deleteFromDisk: deleteFromDisk);
      if (success || !current.isOpen) {
        _isar = null;
        _currentDirectory = null;
        _currentSchemaNames = const {};
      }
      return success;
    });
  }

  /// 清空当前数据库中的所有集合数据（不删除数据库文件结构）。
  Future<void> clearAll() async {
    final current = isar;
    await current.writeTxn(() async {
      await current.clear();
    });
  }

  /// 执行异步写事务（支持跨多个 DAO 编排原子操作）。
  ///
  /// - [callback]: 包含写操作的异步闭包。
  /// - [silent]: 若为 true，不触发任何 watcher 通知。
  Future<T> writeTxn<T>(
    Future<T> Function() callback, {
    bool silent = false,
  }) async {
    final current = isar;
    return await current.writeTxn<T>(callback, silent: silent);
  }

  /// 执行异步只读事务。
  Future<T> txn<T>(Future<T> Function() callback) async {
    final current = isar;
    return await current.txn<T>(callback);
  }

  /// 获取当前数据库集合数据占用的总磁盘字节大小。
  Future<int> getSize({bool includeIndexes = false, bool includeLinks = false}) async {
    final current = isar;
    return await current.getSize(
      includeIndexes: includeIndexes,
      includeLinks: includeLinks,
    );
  }
}
