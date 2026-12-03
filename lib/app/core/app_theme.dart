/// 应用主题：以 Material 3 的 [ColorScheme] 为**唯一色源**，并支持莫奈取色。
///
/// ## 为什么改成这样
///
/// 改造前主题虽然声明了 `ThemeMode.system`，但绝大多数组件把颜色**写死**成了
/// 深色字面量（`Colors.white` 文字、`Color(0xFF16181D)` 背景 …）。设备一旦处于
/// 浅色模式，就变成「白字压在白卡片上」—— 这就是「白底看不清字」的根因。
///
/// 现在全 App 只认 [AppPalette] 里的语义名（`cBg` / `cSurface` / `cTextMain` …），
/// 具体色值一律由 `ColorScheme` 派生。于是：
/// - 切换明暗：全 App 一起变；
/// - 开启莫奈取色（Android 12+ 壁纸）：中性色跟随壁纸，强调色保持品牌粉色；
/// - 不会再出现某处漏改导致的对比度事故。
///
/// ## 唯一例外：压在图片上的文字
///
/// `cOnImage` / `cImageScrim` 是**刻意与明暗无关**的常量。它们压在照片上，
/// 与页面底色无关 —— 若跟着主题变成浅色，在浅色照片上就会看不清。
library;

import 'package:flutter/material.dart';

/// 统一圆角令牌。
class AppRadius {
  const AppRadius._();

  static const double xs = 6.0;
  static const double sm = 8.0;
  static const double md = 12.0;
  static const double lg = 16.0;
  static const double xl = 24.0;
  static const double pill = 999.0;
}

/// 统一间距令牌。
class AppSpacing {
  const AppSpacing._();

  static const double xxs = 2.0;
  static const double xs = 4.0;
  static const double sm = 8.0;
  static const double md = 12.0;
  static const double lg = 16.0;
  static const double xl = 24.0;
  static const double xxl = 32.0;
}

/// 统一动效令牌。
class AppMotion {
  const AppMotion._();

  static const Duration fast = Duration(milliseconds: 150);
  static const Duration normal = Duration(milliseconds: 250);
  static const Duration slow = Duration(milliseconds: 380);
  static const Curve curve = Curves.easeOutCubic;
}

/// 等宽数字排版辅助（用于时长、进度条、下载速度，避免数字跳动）。
class AppTypography {
  const AppTypography._();

  static const TextStyle tabularDuration = TextStyle(
    fontFeatures: [FontFeature.tabularFigures()],
    fontWeight: FontWeight.w600,
    fontSize: 11,
    letterSpacing: 0.2,
  );
}

/// 可插值语义设计令牌（通过 `ThemeExtension` 注册，支持明暗切换平滑过渡）。
@immutable
class AppColorTokens extends ThemeExtension<AppColorTokens> {
  const AppColorTokens({
    required this.glassSurface,
    required this.glassBorder,
    required this.success,
    required this.successContainer,
    required this.warning,
    required this.warningContainer,
    required this.shimmerBase,
    required this.shimmerHighlight,
    required this.onImage,
    required this.imageScrim,
  });

  final Color glassSurface;
  final Color glassBorder;
  final Color success;
  final Color successContainer;
  final Color warning;
  final Color warningContainer;
  final Color shimmerBase;
  final Color shimmerHighlight;
  final Color onImage;
  final Color imageScrim;

  factory AppColorTokens.light() => const AppColorTokens(
        glassSurface: Color(0xCC14141A),
        glassBorder: Color(0x24FFFFFF),
        success: Color(0xFF1B873F),
        successContainer: Color(0xFFD7F5E0),
        warning: Color(0xFFB25E09),
        warningContainer: Color(0xFFFFECCC),
        shimmerBase: Color(0xFFEBE4E9),
        shimmerHighlight: Color(0xFFFAF7F9),
        onImage: Colors.white,
        imageScrim: Colors.black,
      );

  factory AppColorTokens.dark() => const AppColorTokens(
        glassSurface: Color(0xB814141A),
        glassBorder: Color(0x24FFFFFF),
        success: Color(0xFF4ADE80),
        successContainer: Color(0xFF143521),
        warning: Color(0xFFFBBF24),
        warningContainer: Color(0xFF3A2A10),
        shimmerBase: Color(0xFF1A1A23),
        shimmerHighlight: Color(0xFF303040),
        onImage: Colors.white,
        imageScrim: Colors.black,
      );

  @override
  AppColorTokens copyWith({
    Color? glassSurface,
    Color? glassBorder,
    Color? success,
    Color? successContainer,
    Color? warning,
    Color? warningContainer,
    Color? shimmerBase,
    Color? shimmerHighlight,
    Color? onImage,
    Color? imageScrim,
  }) {
    return AppColorTokens(
      glassSurface: glassSurface ?? this.glassSurface,
      glassBorder: glassBorder ?? this.glassBorder,
      success: success ?? this.success,
      successContainer: successContainer ?? this.successContainer,
      warning: warning ?? this.warning,
      warningContainer: warningContainer ?? this.warningContainer,
      shimmerBase: shimmerBase ?? this.shimmerBase,
      shimmerHighlight: shimmerHighlight ?? this.shimmerHighlight,
      onImage: onImage ?? this.onImage,
      imageScrim: imageScrim ?? this.imageScrim,
    );
  }

  @override
  AppColorTokens lerp(ThemeExtension<AppColorTokens>? other, double t) {
    if (other is! AppColorTokens) return this;
    return AppColorTokens(
      glassSurface: Color.lerp(glassSurface, other.glassSurface, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      success: Color.lerp(success, other.success, t)!,
      successContainer: Color.lerp(successContainer, other.successContainer, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningContainer: Color.lerp(warningContainer, other.warningContainer, t)!,
      shimmerBase: Color.lerp(shimmerBase, other.shimmerBase, t)!,
      shimmerHighlight: Color.lerp(shimmerHighlight, other.shimmerHighlight, t)!,
      onImage: Color.lerp(onImage, other.onImage, t)!,
      imageScrim: Color.lerp(imageScrim, other.imageScrim, t)!,
    );
  }
}

class AppTheme {
  const AppTheme._();

  /// 统一品牌强调色的种子色。
  static const Color brandSeed = Color(0xFFFA7298);
  // Video overlays keep their own high-contrast palette in both theme modes.
  static const Color playerAccent = Color(0xFFFF80AB);
  static const Color playerBuffer = Color(0x88FF80AB);
  static const Color playerGlow = Color(0x4DFF80AB);

  static ThemeData light({ColorScheme? dynamicScheme}) =>
      _build(Brightness.light, dynamicScheme);

  static ThemeData dark({ColorScheme? dynamicScheme}) =>
      _build(Brightness.dark, dynamicScheme);

  /// 深浅模式共用构建器。
  ///
  /// [dynamicScheme] 来自 `DynamicColorBuilder`（莫奈取色）。为空时退回品牌种子色，
  /// 因此在 Windows / Android 12 以下仍然是一套完整可用的 M3 配色。
  static ThemeData _build(Brightness brightness, ColorScheme? dynamicScheme) {
    final isLight = brightness == Brightness.light;
    final brand = ColorScheme.fromSeed(
      seedColor: brandSeed,
      brightness: brightness,
    );
    final base = dynamicScheme ?? brand;

    final Color surface;
    final Color surfaceDim;
    final Color surfaceBright;
    final Color surfaceContainerLowest;
    final Color surfaceContainerLow;
    final Color surfaceContainer;
    final Color surfaceContainerHigh;
    final Color surfaceContainerHighest;

    if (isLight) {
      surface = Colors.white;
      surfaceDim = const Color(0xFFE4DCE0);
      surfaceBright = Colors.white;
      surfaceContainerLowest = Colors.white;
      surfaceContainerLow = const Color(0xFFFBF7F9);
      surfaceContainer = const Color(0xFFF6F0F3);
      surfaceContainerHigh = const Color(0xFFF0E9ED);
      surfaceContainerHighest = const Color(0xFFE9E1E6);
    } else if (dynamicScheme == null) {
      surface = const Color(0xFF0F0F13);
      surfaceDim = const Color(0xFF0A0A0D);
      surfaceBright = const Color(0xFF282830);
      surfaceContainerLowest = const Color(0xFF0A0A0D);
      surfaceContainerLow = const Color(0xFF16161B);
      surfaceContainer = const Color(0xFF1B1B21);
      surfaceContainerHigh = const Color(0xFF232329);
      surfaceContainerHighest = const Color(0xFF2C2C33);
    } else {
      surface = base.surface;
      surfaceDim = base.surfaceDim;
      surfaceBright = base.surfaceBright;
      surfaceContainerLowest = base.surfaceContainerLowest;
      surfaceContainerLow = base.surfaceContainerLow;
      surfaceContainer = base.surfaceContainer;
      surfaceContainerHigh = base.surfaceContainerHigh;
      surfaceContainerHighest = base.surfaceContainerHighest;
    }

    final scheme = base.copyWith(
      surface: surface,
      surfaceDim: surfaceDim,
      surfaceBright: surfaceBright,
      surfaceContainerLowest: surfaceContainerLowest,
      surfaceContainerLow: surfaceContainerLow,
      surfaceContainer: surfaceContainer,
      surfaceContainerHigh: surfaceContainerHigh,
      surfaceContainerHighest: surfaceContainerHighest,
      primary: brand.primary,
      onPrimary: brand.onPrimary,
      primaryContainer: brand.primaryContainer,
      onPrimaryContainer: brand.onPrimaryContainer,
      secondary: brand.secondary,
      onSecondary: brand.onSecondary,
      secondaryContainer: brand.secondaryContainer,
      onSecondaryContainer: brand.onSecondaryContainer,
      tertiary: brand.tertiary,
      onTertiary: brand.onTertiary,
      tertiaryContainer: brand.tertiaryContainer,
      onTertiaryContainer: brand.onTertiaryContainer,
    );

    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
    );
    const buttonTextStyle = TextStyle(fontWeight: FontWeight.w600);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      cardColor: scheme.surfaceContainerLow,
      textTheme: TextTheme(
        titleLarge: TextStyle(
          color: scheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        titleMedium: TextStyle(
          color: scheme.onSurface,
          fontSize: 16,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
        titleSmall: TextStyle(
          color: scheme.onSurface,
          fontSize: 14,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.1,
        ),
        bodyLarge: TextStyle(color: scheme.onSurface),
        bodyMedium: TextStyle(color: scheme.onSurface),
        bodySmall: TextStyle(color: scheme.onSurfaceVariant),
        labelLarge: TextStyle(
          color: scheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(
              alpha: isLight ? 0.5 : 0.35,
            ),
            width: 0.8,
          ),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 68,
        backgroundColor: scheme.surfaceContainer,
        indicatorColor: scheme.primaryContainer,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
            size: 24,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: scheme.surface,
        indicatorColor: scheme.primaryContainer,
        selectedLabelTextStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: scheme.primary,
        ),
        unselectedLabelTextStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: scheme.onSurfaceVariant,
        ),
        selectedIconTheme: IconThemeData(color: scheme.primary),
        unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: scheme.primary,
        unselectedLabelColor: scheme.onSurfaceVariant,
        labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        unselectedLabelStyle: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.label,
        indicator: UnderlineTabIndicator(
          borderRadius: BorderRadius.circular(3),
          borderSide: BorderSide(color: scheme.primary, width: 3),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: buttonShape,
          textStyle: buttonTextStyle,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          shape: buttonShape,
          elevation: 0,
          textStyle: buttonTextStyle,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: buttonShape,
          textStyle: buttonTextStyle,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: buttonShape,
          textStyle: buttonTextStyle,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        selectedColor: scheme.primaryContainer,
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.6),
          width: 0.8,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.xl),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        modalBackgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.xl),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: TextStyle(color: scheme.onSurface),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        iconColor: scheme.onSurfaceVariant,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHigh,
        hintStyle: TextStyle(color: scheme.onSurfaceVariant, fontSize: 14),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        textStyle: TextStyle(color: scheme.onInverseSurface, fontSize: 12),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return scheme.onPrimary;
          return scheme.outline;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return scheme.primary;
          return scheme.surfaceContainerHighest;
        }),
      ),
      badgeTheme: BadgeThemeData(
        backgroundColor: scheme.primary,
        textColor: scheme.onPrimary,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 0.5,
        space: 1,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: scheme.primary),
      extensions: <ThemeExtension<dynamic>>[
        isLight ? AppColorTokens.light() : AppColorTokens.dark(),
      ],
    );
  }
}

/// 全 App 的语义色板。
///
/// **不要再在组件里写 `Color(0x…)` / `Colors.white` 之类字面量** —— 那正是
/// 浅色模式下白字压白底的成因。需要新颜色时先在这里加一个语义名。
extension AppPalette on BuildContext {
  ColorScheme get scheme => Theme.of(this).colorScheme;

  Brightness get _brightness => Theme.of(this).brightness;

  /// 可插值语义设计令牌。
  AppColorTokens get tokens =>
      Theme.of(this).extension<AppColorTokens>() ??
      (_brightness == Brightness.dark
          ? AppColorTokens.dark()
          : AppColorTokens.light());

  /// 页面底色。
  Color get cBg => scheme.surface;

  /// 卡片 / 浮层底色（比页面底稍高一层）。
  Color get cSurface => scheme.surfaceContainerLow;

  /// 次级面：输入框、chip 底、hover 态。
  Color get cSurfaceAlt => scheme.surfaceContainerHigh;

  /// 更高的面：需要与 [cSurfaceAlt] 再拉开一层时用。
  Color get cSurfaceHigh => scheme.surfaceContainerHighest;

  /// 分隔线与描边。
  Color get cBorder => scheme.outlineVariant;

  /// 主文字。
  Color get cTextMain => scheme.onSurface;

  /// 次级文字（说明、时间、计数）。
  Color get cTextSub => scheme.onSurfaceVariant;

  /// 最弱的文字 / 占位符 / 禁用态。
  Color get cTextFaint => scheme.outline;

  /// 强调色（品牌色 / 可点击）。
  Color get cAccent => scheme.primary;

  /// 柔和强调色底（图标圆形底、标签淡底）。
  Color get cAccentSoft => scheme.primary.withValues(alpha: 0.12);

  /// 强调色容器（选中态底、徽标底）。
  Color get cAccentContainer => scheme.primaryContainer;

  /// 强调色容器上的文字。
  Color get cOnAccentContainer => scheme.onPrimaryContainer;

  /// 卡片细描边。
  Color get cCardBorder => scheme.outlineVariant.withValues(
    alpha: _brightness == Brightness.dark ? 0.35 : 0.5,
  );

  /// 卡片阴影色（深色模式下透明）。
  Color get cShadow => _brightness == Brightness.dark
      ? Colors.transparent
      : Colors.black.withValues(alpha: 0.06);

  /// 卡片柔和阴影列表。
  List<BoxShadow> get cCardShadow => _brightness == Brightness.dark
      ? const []
      : [BoxShadow(color: cShadow, blurRadius: 10, offset: const Offset(0, 2))];

  /// 错误色。
  Color get cError => scheme.error;

  /// 提示 / 警告框底色（原先是 Bootstrap 的琥珀色 `#FFF3CD`）。
  Color get cWarningSurface => scheme.tertiaryContainer;

  /// 提示 / 警告框描边。
  Color get cWarningBorder => scheme.tertiary.withValues(alpha: 0.45);

  /// 提示 / 警告框上的文字。
  Color get cOnWarningSurface => scheme.onTertiaryContainer;

  // ---------------------------------------------------------------- 图片叠加
  //
  // 下面两个**刻意不随明暗变化**：它们压在照片上，与页面底色无关。
  // 若跟着主题变成浅色，在浅色照片上就会看不清。

  /// 压在图片上的文字 / 图标色。
  Color get cOnImage => Colors.white;

  /// 压在图片上的压暗层（渐变、scrim）。
  Color get cImageScrim => Colors.black;

  /// 图片占位底色（图片加载中/失败时）。
  Color get cImagePlaceholder => _brightness == Brightness.dark
      ? scheme.surfaceContainerHigh
      : scheme.surfaceContainerHighest;
}
