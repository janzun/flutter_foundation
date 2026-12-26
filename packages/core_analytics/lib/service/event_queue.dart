import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../model/analytics_event.dart';

/// 内存事件调度与批量上报队列
///
/// 核心特性：
/// 1. 批量上限 30 条切片且总 Payload < 100KB，符合网关协议；
/// 2. 批量阈值 (默认 20 条) 触发，队列上限 [maxQueueSize] 防止断网 OOM；
/// 3. 定时调度 (默认 15s) 轮询；
/// 4. 失败退避重试（指数退避，杜绝断网/异常死循环打爆 CPU 与网关；非重试 4xx 丢弃防队头阻塞）；
/// 5. 单条序列化异常隔离，杜绝 `_isFlushing` 永久死锁。
class EventQueue {
  final String endpoint;
  final int batchSize;
  final Duration flushInterval;
  final int maxQueueSize;
  final http.Client _client;
  final bool _ownsClient;

  final List<AnalyticsEvent> _queue = [];
  Timer? _timer;
  Timer? _backoffTimer;
  Future<void>? _activeFlush;
  bool _pendingImmediateFlush = false;
  bool _pendingDrainAll = false;
  bool _isDisposed = false;
  bool _lastFlushFailed = false;
  int _consecutiveFailures = 0;

  static const int _maxPayloadBytes = 100 * 1024;
  static const int _maxBatchItems = 30;
  static const int _maxBackoffSeconds = 60;

  EventQueue({
    required this.endpoint,
    int batchSize = 20,
    Duration flushInterval = const Duration(seconds: 15),
    int maxQueueSize = 500,
    http.Client? client,
  })  : batchSize = batchSize < 1 ? 1 : batchSize,
        flushInterval = flushInterval < const Duration(seconds: 1)
            ? const Duration(seconds: 1)
            : flushInterval,
        maxQueueSize = maxQueueSize < 1 ? 1 : maxQueueSize,
        _client = client ?? http.Client(),
        _ownsClient = client == null;

  @visibleForTesting
  int get pendingCount => _queue.length;

  /// 启动定时器轮询
  void start() {
    if (_isDisposed) return;
    _startTimer();
  }

  /// 事件入队（超出 [maxQueueSize] 时淘汰最旧事件防 OOM）
  void enqueue(AnalyticsEvent event, {bool isImmediate = false}) {
    if (_isDisposed) return;

    if (_queue.length >= maxQueueSize) {
      _queue.removeRange(0, _queue.length - maxQueueSize + 1);
    }
    _queue.add(event);

    if (isImmediate || _queue.length >= batchSize) {
      if (_activeFlush != null) {
        _pendingImmediateFlush = true;
      } else if (_backoffTimer == null || isImmediate) {
        _backoffTimer?.cancel();
        _backoffTimer = null;
        unawaited(flush());
      }
    }
  }

  /// 清空并批量上报（[drainAll] 为 true 时循环清空所有批次直到队列为空或遇可重试网络错误）
  Future<void> flush({bool drainAll = false}) async {
    if (_isDisposed) return;
    if (drainAll) {
      _pendingDrainAll = true;
    }

    if (_activeFlush != null) {
      _pendingImmediateFlush = true;
      await _activeFlush;
      if (!_isDisposed &&
          !_lastFlushFailed &&
          _queue.isNotEmpty &&
          (_pendingDrainAll || _pendingImmediateFlush)) {
        final nextDrain = _pendingDrainAll;
        _pendingDrainAll = false;
        _pendingImmediateFlush = false;
        await flush(drainAll: nextDrain);
      } else {
        _pendingDrainAll = false;
        _pendingImmediateFlush = false;
      }
      return;
    }

    if (_queue.isEmpty) {
      _pendingDrainAll = false;
      return;
    }

    _backoffTimer?.cancel();
    _backoffTimer = null;

    final completer = Completer<void>();
    _activeFlush = completer.future;

    var shouldChainNext = false;
    var shouldScheduleBackoff = false;
    _lastFlushFailed = false;

    try {
      while (!_isDisposed && _queue.isNotEmpty) {
        final encodedBatch = _prepareBatch();
        if (encodedBatch == null) {
          // 所有超长或不可序列化事件已被清洗移除
          break;
        }

        final (count, payloadBody) = encodedBatch;
        final result = await _sendBatch(payloadBody);

        if (result == _SendOutcome.success) {
          _consecutiveFailures = 0;
          final removeCount = count <= _queue.length ? count : _queue.length;
          _queue.removeRange(0, removeCount);

          if (drainAll || _pendingDrainAll) {
            continue;
          }
          if (_queue.length >= batchSize || _pendingImmediateFlush) {
            _pendingImmediateFlush = false;
            shouldChainNext = true;
          }
          break;
        } else if (result == _SendOutcome.dropBatch) {
          // 不可重试的 4xx 客户端错误：丢弃该批避免永久队头阻塞
          _consecutiveFailures = 0;
          final removeCount = count <= _queue.length ? count : _queue.length;
          _queue.removeRange(0, removeCount);
          if (drainAll || _pendingDrainAll) {
            continue;
          }
          break;
        } else {
          // 可重试的网络/超时/5xx/429 错误：停止本轮循环并进入指数退避，绝不紧循环重试
          _consecutiveFailures++;
          _lastFlushFailed = true;
          shouldScheduleBackoff = true;
          break;
        }
      }
    } catch (e) {
      debugPrint('[Analytics] Unexpected flush error: $e');
      _consecutiveFailures++;
      _lastFlushFailed = true;
      shouldScheduleBackoff = true;
    } finally {
      _activeFlush = null;
      _pendingDrainAll = false;
      if (!completer.isCompleted) {
        completer.complete();
      }
    }

    if (_isDisposed) return;

    if (shouldScheduleBackoff) {
      _scheduleBackoff();
    } else if (shouldChainNext && _queue.isNotEmpty) {
      unawaited(flush());
    }
  }

  /// 切片准备单批 UTF-8 编码后的 JSON 数组字符串；自动隔离不可序列化或超 100KB 的异常单条事件
  (int, String)? _prepareBatch() {
    final List<String> serializedItems = [];
    int currentBytes = 2; // '[]'.length = 2
    int i = 0;

    while (i < _queue.length && serializedItems.length < _maxBatchItems) {
      String itemStr;
      try {
        itemStr = jsonEncode(_queue[i].toJson());
      } catch (e) {
        debugPrint('[Analytics] Dropping unserializable event (${_queue[i].eventName}): $e');
        _queue.removeAt(i);
        continue;
      }

      final itemBytes = utf8.encode(itemStr).length + (serializedItems.isNotEmpty ? 1 : 0);

      // 修正 off-by-2 边界：必须以 currentBytes + itemBytes > _maxPayloadBytes 判定单条超限
      if (serializedItems.isEmpty && currentBytes + itemBytes > _maxPayloadBytes) {
        debugPrint('[Analytics] Single event exceeds 100KB limit, dropping.');
        _queue.removeAt(i);
        continue;
      }

      if (currentBytes + itemBytes > _maxPayloadBytes) {
        break;
      }

      serializedItems.add(itemStr);
      currentBytes += itemBytes;
      i++;
    }

    if (serializedItems.isEmpty) return null;
    return (serializedItems.length, '[${serializedItems.join(',')}]');
  }

  Future<_SendOutcome> _sendBatch(String payloadBody) async {
    try {
      final response = await _client
          .post(
            Uri.parse(endpoint),
            headers: const {'Content-Type': 'application/json'},
            body: payloadBody,
          )
          .timeout(const Duration(seconds: 8));

      final code = response.statusCode;
      if (code == 200 || code == 202) {
        return _SendOutcome.success;
      }
      // 408 Request Timeout / 429 Too Many Requests / 5xx 属于可重试异常
      if (code == 408 || code == 429 || code >= 500) {
        debugPrint('[Analytics] flush retryable HTTP $code');
        return _SendOutcome.retryableFailure;
      }
      // 其余 4xx (如 400/413/422) 重试必败，丢弃当前批防队头永久阻塞
      debugPrint('[Analytics] flush rejected with HTTP $code, dropping batch');
      return _SendOutcome.dropBatch;
    } catch (e) {
      debugPrint('[Analytics] flush failed (network/timeout): $e');
      return _SendOutcome.retryableFailure;
    }
  }

  void _scheduleBackoff() {
    if (_isDisposed || _queue.isEmpty) return;
    _backoffTimer?.cancel();
    final exponent = _consecutiveFailures > 6 ? 6 : _consecutiveFailures;
    final delaySec = (1 << exponent).clamp(2, _maxBackoffSeconds);
    _backoffTimer = Timer(Duration(seconds: delaySec), () {
      _backoffTimer = null;
      if (!_isDisposed && _queue.isNotEmpty) {
        unawaited(flush());
      }
    });
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(flushInterval, (_) {
      if (_backoffTimer == null) {
        unawaited(flush());
      }
    });
  }

  void dispose() {
    _isDisposed = true;
    _timer?.cancel();
    _timer = null;
    _backoffTimer?.cancel();
    _backoffTimer = null;
    if (_ownsClient) {
      _client.close();
    }
  }
}

enum _SendOutcome { success, retryableFailure, dropBatch }
