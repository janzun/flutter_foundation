import 'package:flutter/material.dart';

/// 标准化 80/15/5 语义化色彩 Token 扩展基类（零默认审美绑定）。
///
/// 宿主 App 在 `app_theme.dart` 中填入 `02_APP_DESIGN.md` 第一章定义的 Light / Dark 色值，
/// 业务页面统一通过 `context.tokens.surface` 等语义名读取，彻底杜绝硬编码 `Color(0xFF...)`。
@immutable
class AppColorTokens extends ThemeExtension<AppColorTokens> {
  /// 80% 主画布底色
  final Color canvas;

  /// 15% 一级卡片/面板表面底色
  final Color surface;

  /// 悬浮层/顶栏/弹窗底色
  final Color surfaceElevated;

  /// 0.5~1px 半透明极细描边色
  final Color borderSubtle;

  /// 5% 品牌主色（Primary CTA 与激活高亮）
  final Color accent;

  /// 主文本色
  final Color textPrimary;

  /// 次级/弱文本色
  final Color textMuted;

  /// 语义状态色
  final Color success;
  final Color warning;
  final Color error;

  const AppColorTokens({
    required this.canvas,
    required this.surface,
    required this.surfaceElevated,
    required this.borderSubtle,
    required this.accent,
    required this.textPrimary,
    required this.textMuted,
    required this.success,
    required this.warning,
    required this.error,
  });

  @override
  AppColorTokens copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceElevated,
    Color? borderSubtle,
    Color? accent,
    Color? textPrimary,
    Color? textMuted,
    Color? success,
    Color? warning,
    Color? error,
  }) {
    return AppColorTokens(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      accent: accent ?? this.accent,
      textPrimary: textPrimary ?? this.textPrimary,
      textMuted: textMuted ?? this.textMuted,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      error: error ?? this.error,
    );
  }

  @override
  AppColorTokens lerp(ThemeExtension<AppColorTokens>? other, double t) {
    if (other is! AppColorTokens) return this;
    return AppColorTokens(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      error: Color.lerp(error, other.error, t)!,
    );
  }
}

/// 快捷读取当前主题下的语义化 Token：`context.tokens.surface`
extension AppColorTokensContext on BuildContext {
  AppColorTokens get tokens {
    final ext = Theme.of(this).extension<AppColorTokens>();
    assert(
      ext != null,
      'AppColorTokens not found in ThemeData.extensions! Please register AppColorTokens in app_theme.dart.',
    );
    return ext!;
  }
}
