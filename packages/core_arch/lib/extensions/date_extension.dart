import 'package:intl/intl.dart';

/// 出海与国际化时间格式化扩展
extension DateExtension on DateTime {
  /// 格式化为国际标准日期字符串（默认形如 "Nov 10, 2026"）
  String toFormattedDate({String pattern = 'MMM d, yyyy', String? locale}) {
    return DateFormat(pattern, locale).format(this);
  }

  /// 格式化为包含时间的完整字符串（形如 "Nov 10, 2026 20:30"）
  String toFormattedDateTime({
    String pattern = 'MMM d, yyyy HH:mm',
    String? locale,
  }) {
    return DateFormat(pattern, locale).format(this);
  }

  /// 转换为 UTC ISO-8601 标准字符串（适合向云端/服务端传输）
  String toUtcIso8601String() {
    return toUtc().toIso8601String();
  }

  /// 西方习惯友好时间差（例如 "Just now", "5m ago", "2h ago", "Yesterday", "Oct 24"）
  String timeAgo({String? locale}) {
    final now = DateTime.now();
    final localThis = toLocal();
    final difference = now.difference(localThis);

    if (difference.isNegative) {
      return localThis.toFormattedDate(locale: locale);
    }

    if (difference.inSeconds < 60) {
      return 'Just now';
    } else if (difference.inMinutes < 60) {
      return '${difference.inMinutes}m ago';
    } else if (difference.inHours < 24) {
      return '${difference.inHours}h ago';
    } else if (difference.inDays == 1 || localThis.isYesterday) {
      return 'Yesterday';
    } else if (difference.inDays < 7) {
      return '${difference.inDays}d ago';
    } else if (localThis.year == now.year) {
      return DateFormat('MMM d', locale).format(localThis);
    } else {
      return DateFormat('MMM d, yyyy', locale).format(localThis);
    }
  }

  /// 是否为今天
  bool get isToday {
    final now = DateTime.now();
    return toLocal().isSameDay(now);
  }

  /// 是否为昨天（使用日历日期计算，避免夏令时 23/25 小时日偏差）
  bool get isYesterday {
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    return toLocal().isSameDay(yesterday);
  }

  /// 是否为同一天
  bool isSameDay(DateTime other) {
    final a = toLocal();
    final b = other.toLocal();
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }
}
