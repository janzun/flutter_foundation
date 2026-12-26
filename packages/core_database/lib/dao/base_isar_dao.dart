import 'package:isar_community/isar.dart';
import '../engine/isar_database.dart';

/// 通用实体持久化基类 DAO。
///
/// 封装针对具体集合实体类型 [T] 的常用 CRUD、批量操作、分页与响应式监听。
/// 业务模块可通过继承该类并配合 Isar 生成的 Query 扩展轻松扩展自定义查询。
abstract class BaseIsarDao<T> {
  const BaseIsarDao();

  /// 获取对应的 Isar 数据库实例，默认复用 [IsarDatabase.instance.isar]。
  /// 子类可按需覆盖以指向特定命名实例。
  Isar get isar => IsarDatabase.instance.isar;

  /// 获取对应的 [IsarCollection<T>]。
  IsarCollection<T> get collection => isar.collection<T>();

  /// 保存单个实体（插入或全量更新）。
  /// 返回写入后的自增或分配的主键 ID。
  Future<Id> put(T entity) async {
    final db = isar;
    return await db.writeTxn(() async {
      return await db.collection<T>().put(entity);
    });
  }

  /// 在已有外部写事务中保存单个实体（不自建 writeTxn，防止嵌套事务崩溃）。
  Future<Id> putInTxn(T entity) async {
    return await collection.put(entity);
  }

  /// 批量保存实体（插入或全量更新）。
  /// 返回写入后实体的主键 ID 列表。
  Future<List<Id>> putAll(List<T> entities) async {
    final db = isar;
    return await db.writeTxn(() async {
      return await db.collection<T>().putAll(entities);
    });
  }

  /// 在已有外部写事务中批量保存实体（不自建 writeTxn）。
  Future<List<Id>> putAllInTxn(List<T> entities) async {
    return await collection.putAll(entities);
  }

  /// 根据主键 ID 获取单个实体。找不到返回 null。
  Future<T?> getById(Id id) async {
    return await collection.get(id);
  }

  /// 根据一组主键 ID 批量获取实体。
  Future<List<T?>> getAllByIds(List<Id> ids) async {
    return await collection.getAll(ids);
  }

  /// 查询集合中的所有实体。
  Future<List<T>> getAll() async {
    return await collection.where().findAll();
  }

  /// 分页查询集合实体。
  ///
  /// - [offset]: 偏移量，必须 >= 0。
  /// - [limit]: 每页记录数限制，必须 >= 0（为 0 时直接返回空列表，防负数触发全表加载）。
  Future<List<T>> getPaged({required int offset, required int limit}) async {
    RangeError.checkNotNegative(offset, 'offset');
    RangeError.checkNotNegative(limit, 'limit');
    if (limit == 0) return const [];
    return await collection.where().offset(offset).limit(limit).findAll();
  }

  /// 获取当前集合中的总实体数。
  Future<int> count() async {
    return await collection.count();
  }

  /// 根据主键 ID 删除单个实体。
  /// 若删除成功返回 true，实体不存在返回 false。
  Future<bool> delete(Id id) async {
    final db = isar;
    return await db.writeTxn(() async {
      return await db.collection<T>().delete(id);
    });
  }

  /// 在已有外部写事务中根据主键 ID 删除单个实体（不自建 writeTxn）。
  Future<bool> deleteInTxn(Id id) async {
    return await collection.delete(id);
  }

  /// 根据一组主键 ID 批量删除实体。
  /// 返回实际成功删除的记录数。
  Future<int> deleteAll(List<Id> ids) async {
    final db = isar;
    return await db.writeTxn(() async {
      return await db.collection<T>().deleteAll(ids);
    });
  }

  /// 在已有外部写事务中批量删除实体（不自建 writeTxn）。
  Future<int> deleteAllInTxn(List<Id> ids) async {
    return await collection.deleteAll(ids);
  }

  /// 清空当前实体集合的所有数据。
  Future<void> clear() async {
    final db = isar;
    await db.writeTxn(() async {
      await db.collection<T>().clear();
    });
  }

  /// 在已有外部写事务中清空当前实体集合（不自建 writeTxn）。
  Future<void> clearInTxn() async {
    await collection.clear();
  }

  /// 响应式监听当前集合全量实体的变化，直接输出完整列表流（用于快速绑定 UI 列表）。
  Stream<List<T>> watchAll({bool fireImmediately = true}) {
    return collection.where().watch(fireImmediately: fireImmediately);
  }

  /// 响应式监听当前集合中任意对象增删改的通知流（不含具体数据负载，轻量防抖）。
  Stream<void> watchLazy({bool fireImmediately = false}) {
    return collection.watchLazy(fireImmediately: fireImmediately);
  }

  /// 响应式监听特定主键 ID 实体的变化。
  Stream<T?> watchObject(Id id, {bool fireImmediately = false}) {
    return collection.watchObject(id, fireImmediately: fireImmediately);
  }
}
