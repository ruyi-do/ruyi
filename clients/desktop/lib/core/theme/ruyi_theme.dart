import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import 'ruyi_theme_config.dart';
import 'ruyi_tokens.dart';

export 'ruyi_icons.dart';
export 'ruyi_theme_config.dart';
export 'ruyi_tokens.dart';

/// Design tokens for the light macOS workbench palette.
class RuyiColors {
  const RuyiColors._();

  static const Color bgCanvas = Color(0xFFFFFFFF);
  static const Color bgSidebar = Color(0xFFF6F7F9);
  static const Color bgRail = Color(0xFFEFF1F4);
  static const Color bgSubtle = Color(0xFFECEFF3);
  static const Color bgHover = Color(0xFFE3E7ED);
  static const Color bgUserBubble = Color(0xFFF2F4F7);
  static const Color bgCode = Color(0xFFF6F8FA);
  static const Color bgDiffAdded = Color(0xFFE6F6EC);
  static const Color bgDiffRemoved = Color(0xFFFDECEC);
  static const Color bgDiffHunk = Color(0xFFEBF3FE);

  static const Color borderHairline = Color(0xFFE8EAEE);
  static const Color borderStrong = Color(0xFFD0D5DD);

  static const Color textPrimary = Color(0xFF101828);
  static const Color textSecondary = Color(0xFF475467);
  static const Color textMuted = Color(0xFF667085);

  static const Color accent = Color(0xFF2B5B60);
  static const Color accentSoft = Color(0xFFE7F0F0);
  static const Color blue = Color(0xFF2563EB);
  static const Color success = Color(0xFF16A34A);
  static const Color warning = Color(0xFFD97706);
  static const Color warningBg = Color(0xFFFFFBEB);
  static const Color warningBorder = Color(0xFFF59E0B);
  static const Color error = Color(0xFFDC2626);
  static const Color errorBg = Color(0xFFFEF2F2);
  static const Color errorBorder = Color(0xFFFCA5A5);

  static const Color diffAddedText = Color(0xFF166534);
  static const Color diffRemovedText = Color(0xFF991B1B);
  static const Color diffHunkText = Color(0xFF1D4ED8);
}

@immutable
class RuyiPalette extends ThemeExtension<RuyiPalette> {
  const RuyiPalette({
    required this.bgCanvas,
    required this.bgSidebar,
    required this.bgRail,
    required this.bgSubtle,
    required this.bgHover,
    required this.bgUserBubble,
    required this.bgCode,
    required this.bgDiffAdded,
    required this.bgDiffRemoved,
    required this.bgDiffHunk,
    required this.borderHairline,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentSoft,
    required this.blue,
    required this.success,
    required this.warning,
    required this.warningBg,
    required this.warningBorder,
    required this.error,
    required this.errorBg,
    required this.errorBorder,
    required this.diffAddedText,
    required this.diffRemovedText,
    required this.diffHunkText,
  });

  final Color bgCanvas;
  final Color bgSidebar;
  final Color bgRail;
  final Color bgSubtle;
  final Color bgHover;
  final Color bgUserBubble;
  final Color bgCode;
  final Color bgDiffAdded;
  final Color bgDiffRemoved;
  final Color bgDiffHunk;
  final Color borderHairline;
  final Color borderStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;
  final Color accentSoft;
  final Color blue;
  final Color success;
  final Color warning;
  final Color warningBg;
  final Color warningBorder;
  final Color error;
  final Color errorBg;
  final Color errorBorder;
  final Color diffAddedText;
  final Color diffRemovedText;
  final Color diffHunkText;

  static const RuyiPalette light = RuyiPalette(
    bgCanvas: RuyiColors.bgCanvas,
    bgSidebar: RuyiColors.bgSidebar,
    bgRail: RuyiColors.bgRail,
    bgSubtle: RuyiColors.bgSubtle,
    bgHover: RuyiColors.bgHover,
    bgUserBubble: RuyiColors.bgUserBubble,
    bgCode: RuyiColors.bgCode,
    bgDiffAdded: RuyiColors.bgDiffAdded,
    bgDiffRemoved: RuyiColors.bgDiffRemoved,
    bgDiffHunk: RuyiColors.bgDiffHunk,
    borderHairline: RuyiColors.borderHairline,
    borderStrong: RuyiColors.borderStrong,
    textPrimary: RuyiColors.textPrimary,
    textSecondary: RuyiColors.textSecondary,
    textMuted: RuyiColors.textMuted,
    accent: RuyiColors.accent,
    accentSoft: RuyiColors.accentSoft,
    blue: RuyiColors.blue,
    success: RuyiColors.success,
    warning: RuyiColors.warning,
    warningBg: RuyiColors.warningBg,
    warningBorder: RuyiColors.warningBorder,
    error: RuyiColors.error,
    errorBg: RuyiColors.errorBg,
    errorBorder: RuyiColors.errorBorder,
    diffAddedText: RuyiColors.diffAddedText,
    diffRemovedText: RuyiColors.diffRemovedText,
    diffHunkText: RuyiColors.diffHunkText,
  );

  static const RuyiPalette dark = RuyiPalette(
    bgCanvas: Color(0xFF161920),
    bgSidebar: Color(0xFF12151B),
    bgRail: Color(0xFF0E1015),
    bgSubtle: Color(0xFF1F242E),
    bgHover: Color(0xFF262C38),
    bgUserBubble: Color(0xFF222733),
    bgCode: Color(0xFF12151B),
    bgDiffAdded: Color(0xFF132A1E),
    bgDiffRemoved: Color(0xFF2D171B),
    bgDiffHunk: Color(0xFF17253B),
    borderHairline: Color(0xFF252A34),
    borderStrong: Color(0xFF343B48),
    textPrimary: Color(0xFFF2F4F7),
    textSecondary: Color(0xFFBCC3D0),
    textMuted: Color(0xFF868E9D),
    accent: Color(0xFF4F9A9E),
    accentSoft: Color(0xFF172A2D),
    blue: Color(0xFF60A5FA),
    success: Color(0xFF22C55E),
    warning: Color(0xFFFBBF24),
    warningBg: Color(0xFF261F10),
    warningBorder: Color(0xFF5E4718),
    error: Color(0xFFF87171),
    errorBg: Color(0xFF281518),
    errorBorder: Color(0xFF6E272C),
    diffAddedText: Color(0xFF6EE7B7),
    diffRemovedText: Color(0xFFFCA5A5),
    diffHunkText: Color(0xFF93C5FD),
  );

  /// High-contrast light palette (WCAG AAA body text and stronger borders).
  static const RuyiPalette highContrastLight = RuyiPalette(
    bgCanvas: Color(0xFFFFFFFF),
    bgSidebar: Color(0xFFF3F4F6),
    bgRail: Color(0xFFEBEDF1),
    bgSubtle: Color(0xFFE5E7EB),
    bgHover: Color(0xFFD8DCE3),
    bgUserBubble: Color(0xFFE5E7EB),
    bgCode: Color(0xFFF4F5F7),
    bgDiffAdded: Color(0xFFDCFCE7),
    bgDiffRemoved: Color(0xFFFEE2E2),
    bgDiffHunk: Color(0xFFDBEAFE),
    borderHairline: Color(0xFF9CA3AF),
    borderStrong: Color(0xFF4B5563),
    textPrimary: Color(0xFF000000),
    textSecondary: Color(0xFF1F2937),
    textMuted: Color(0xFF374151),
    accent: Color(0xFF17452F),
    accentSoft: Color(0xFFD5EFE1),
    blue: Color(0xFF1D4ED8),
    success: Color(0xFF166534),
    warning: Color(0xFF92400E),
    warningBg: Color(0xFFFEF3C7),
    warningBorder: Color(0xFFB45309),
    error: Color(0xFFB91C1C),
    errorBg: Color(0xFFFEE2E2),
    errorBorder: Color(0xFFDC2626),
    diffAddedText: Color(0xFF14532D),
    diffRemovedText: Color(0xFF7F1D1D),
    diffHunkText: Color(0xFF1E40AF),
  );

  /// High-contrast dark palette.
  static const RuyiPalette highContrastDark = RuyiPalette(
    bgCanvas: Color(0xFF000000),
    bgSidebar: Color(0xFF0C0E12),
    bgRail: Color(0xFF080A0D),
    bgSubtle: Color(0xFF1B1E26),
    bgHover: Color(0xFF2A2F3A),
    bgUserBubble: Color(0xFF1F232C),
    bgCode: Color(0xFF0D0F14),
    bgDiffAdded: Color(0xFF0E2A1B),
    bgDiffRemoved: Color(0xFF351419),
    bgDiffHunk: Color(0xFF122A4D),
    borderHairline: Color(0xFF6B7280),
    borderStrong: Color(0xFF9CA3AF),
    textPrimary: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFE5E7EB),
    textMuted: Color(0xFFC4C9D4),
    accent: Color(0xFF5CCB90),
    accentSoft: Color(0xFF123624),
    blue: Color(0xFF93C5FD),
    success: Color(0xFF4ADE80),
    warning: Color(0xFFFCD34D),
    warningBg: Color(0xFF33250A),
    warningBorder: Color(0xFFD97706),
    error: Color(0xFFFCA5A5),
    errorBg: Color(0xFF3B1418),
    errorBorder: Color(0xFFEF4444),
    diffAddedText: Color(0xFF86EFAC),
    diffRemovedText: Color(0xFFFECACA),
    diffHunkText: Color(0xFFBFDBFE),
  );

  @override
  RuyiPalette copyWith({
    Color? bgCanvas,
    Color? bgSidebar,
    Color? bgRail,
    Color? bgSubtle,
    Color? bgHover,
    Color? bgUserBubble,
    Color? bgCode,
    Color? bgDiffAdded,
    Color? bgDiffRemoved,
    Color? bgDiffHunk,
    Color? borderHairline,
    Color? borderStrong,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? accent,
    Color? accentSoft,
    Color? blue,
    Color? success,
    Color? warning,
    Color? warningBg,
    Color? warningBorder,
    Color? error,
    Color? errorBg,
    Color? errorBorder,
    Color? diffAddedText,
    Color? diffRemovedText,
    Color? diffHunkText,
  }) {
    return RuyiPalette(
      bgCanvas: bgCanvas ?? this.bgCanvas,
      bgSidebar: bgSidebar ?? this.bgSidebar,
      bgRail: bgRail ?? this.bgRail,
      bgSubtle: bgSubtle ?? this.bgSubtle,
      bgHover: bgHover ?? this.bgHover,
      bgUserBubble: bgUserBubble ?? this.bgUserBubble,
      bgCode: bgCode ?? this.bgCode,
      bgDiffAdded: bgDiffAdded ?? this.bgDiffAdded,
      bgDiffRemoved: bgDiffRemoved ?? this.bgDiffRemoved,
      bgDiffHunk: bgDiffHunk ?? this.bgDiffHunk,
      borderHairline: borderHairline ?? this.borderHairline,
      borderStrong: borderStrong ?? this.borderStrong,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      blue: blue ?? this.blue,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      warningBg: warningBg ?? this.warningBg,
      warningBorder: warningBorder ?? this.warningBorder,
      error: error ?? this.error,
      errorBg: errorBg ?? this.errorBg,
      errorBorder: errorBorder ?? this.errorBorder,
      diffAddedText: diffAddedText ?? this.diffAddedText,
      diffRemovedText: diffRemovedText ?? this.diffRemovedText,
      diffHunkText: diffHunkText ?? this.diffHunkText,
    );
  }

  @override
  RuyiPalette lerp(covariant RuyiPalette? other, double t) {
    if (other is! RuyiPalette) return this;
    return RuyiPalette(
      bgCanvas: Color.lerp(bgCanvas, other.bgCanvas, t)!,
      bgSidebar: Color.lerp(bgSidebar, other.bgSidebar, t)!,
      bgRail: Color.lerp(bgRail, other.bgRail, t)!,
      bgSubtle: Color.lerp(bgSubtle, other.bgSubtle, t)!,
      bgHover: Color.lerp(bgHover, other.bgHover, t)!,
      bgUserBubble: Color.lerp(bgUserBubble, other.bgUserBubble, t)!,
      bgCode: Color.lerp(bgCode, other.bgCode, t)!,
      bgDiffAdded: Color.lerp(bgDiffAdded, other.bgDiffAdded, t)!,
      bgDiffRemoved: Color.lerp(bgDiffRemoved, other.bgDiffRemoved, t)!,
      bgDiffHunk: Color.lerp(bgDiffHunk, other.bgDiffHunk, t)!,
      borderHairline: Color.lerp(borderHairline, other.borderHairline, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      blue: Color.lerp(blue, other.blue, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningBg: Color.lerp(warningBg, other.warningBg, t)!,
      warningBorder: Color.lerp(warningBorder, other.warningBorder, t)!,
      error: Color.lerp(error, other.error, t)!,
      errorBg: Color.lerp(errorBg, other.errorBg, t)!,
      errorBorder: Color.lerp(errorBorder, other.errorBorder, t)!,
      diffAddedText: Color.lerp(diffAddedText, other.diffAddedText, t)!,
      diffRemovedText: Color.lerp(diffRemovedText, other.diffRemovedText, t)!,
      diffHunkText: Color.lerp(diffHunkText, other.diffHunkText, t)!,
    );
  }
}

extension RuyiThemeX on BuildContext {
  RuyiPalette get palette =>
      Theme.of(this).extension<RuyiPalette>() ?? RuyiPalette.light;

  RuyiTokens get tokens =>
      Theme.of(this).extension<RuyiTokens>() ??
      RuyiTokens.forColors(
        textPrimary: palette.textPrimary,
        textSecondary: palette.textSecondary,
        textMuted: palette.textMuted,
        overlayColor: const Color(0xFF000000),
      );

  /// User-configured monospace code style (respects code font family and size).
  TextStyle get monoStyle => tokens.mono;

  AppLocalizations get l10n =>
      AppLocalizations.of(this) ?? lookupAppLocalizations(const Locale('en'));
}

/// Tonal button style (soft accent background, accent foreground — no M3 purple).
ButtonStyle ruyiTonalButtonStyle(RuyiPalette palette) {
  final isDark = palette.bgCanvas.computeLuminance() < 0.3;
  final onSoft = isDark ? palette.textPrimary : palette.accent;
  return ButtonStyle(
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return palette.bgSubtle;
      if (states.contains(WidgetState.hovered)) {
        return Color.lerp(palette.accentSoft, palette.accent, 0.12);
      }
      return palette.accentSoft;
    }),
    foregroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return palette.textMuted;
      return onSoft;
    }),
    side: WidgetStatePropertyAll(BorderSide(color: palette.borderHairline)),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(RuyiRadius.md)),
    ),
    textStyle: const WidgetStatePropertyAll(
      TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
    ),
  );
}

class _NoTransitionsBuilder extends PageTransitionsBuilder {
  const _NoTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      child;
}

ThemeData _buildTheme(
  Brightness brightness,
  RuyiPalette basePalette, {
  RuyiThemeConfig config = const RuyiThemeConfig(),
}) {
  final isDark = brightness == Brightness.dark;
  final reduceMotion = config.reduceMotion;
  final (resolvedAccent, resolvedAccentSoft) = config.resolveAccent(
    brightness,
    baseCanvas: basePalette.bgCanvas,
  );
  final palette = basePalette.copyWith(
    accent: resolvedAccent,
    accentSoft: resolvedAccentSoft,
  );
  final base = isDark
      ? ThemeData.dark(useMaterial3: true)
      : ThemeData.light(useMaterial3: true);
  final onAccent = palette.accent.computeLuminance() > 0.32
      ? const Color(0xFF08130D)
      : Colors.white;

  // Explicitly define every M3 color role so no default lavender/purple leaks.
  final colorScheme = (isDark ? const ColorScheme.dark() : const ColorScheme.light())
      .copyWith(
    brightness: brightness,
    primary: palette.accent,
    onPrimary: onAccent,
    primaryContainer: palette.accentSoft,
    onPrimaryContainer: isDark ? palette.textPrimary : palette.accent,
    primaryFixed: palette.accentSoft,
    primaryFixedDim: palette.accentSoft,
    onPrimaryFixed: palette.textPrimary,
    onPrimaryFixedVariant: palette.textSecondary,
    secondary: palette.blue,
    onSecondary: isDark ? palette.bgCanvas : Colors.white,
    secondaryContainer: palette.bgSubtle,
    onSecondaryContainer: palette.textPrimary,
    secondaryFixed: palette.bgSubtle,
    secondaryFixedDim: palette.bgSubtle,
    onSecondaryFixed: palette.textPrimary,
    onSecondaryFixedVariant: palette.textSecondary,
    tertiary: palette.blue,
    onTertiary: isDark ? palette.bgCanvas : Colors.white,
    tertiaryContainer: palette.bgSubtle,
    onTertiaryContainer: palette.textPrimary,
    tertiaryFixed: palette.bgSubtle,
    tertiaryFixedDim: palette.bgSubtle,
    onTertiaryFixed: palette.textPrimary,
    onTertiaryFixedVariant: palette.textSecondary,
    error: palette.error,
    onError: palette.error.computeLuminance() > 0.4 ? palette.textPrimary : Colors.white,
    errorContainer: palette.errorBg,
    onErrorContainer: palette.error,
    surface: palette.bgCanvas,
    onSurface: palette.textPrimary,
    surfaceDim: palette.bgSubtle,
    surfaceBright: palette.bgCanvas,
    surfaceContainerLowest: palette.bgCanvas,
    surfaceContainerLow: palette.bgSidebar,
    surfaceContainer: palette.bgSubtle,
    surfaceContainerHigh: palette.bgHover,
    surfaceContainerHighest: palette.bgSubtle,
    onSurfaceVariant: palette.textSecondary,
    inverseSurface: palette.textPrimary,
    onInverseSurface: palette.bgCanvas,
    inversePrimary: palette.accentSoft,
    outline: palette.borderStrong,
    outlineVariant: palette.borderHairline,
    shadow: const Color(0xFF000000),
    scrim: const Color(0x80000000),
    surfaceTint: Colors.transparent,
  );

  final uiFamily = config.uiFontFamily?.trim();
  final baseTextTheme = (uiFamily != null && uiFamily.isNotEmpty)
      ? base.textTheme.apply(
          fontFamily: uiFamily,
          bodyColor: palette.textPrimary,
          displayColor: palette.textPrimary,
        )
      : base.textTheme.apply(
          bodyColor: palette.textPrimary,
          displayColor: palette.textPrimary,
        );
  final textTheme = baseTextTheme
      .copyWith(
        bodyLarge: RuyiTextStyles.body.copyWith(
          color: palette.textPrimary,
          fontFamily: uiFamily?.isNotEmpty == true ? uiFamily : null,
        ),
        bodyMedium: RuyiTextStyles.body.copyWith(
          color: palette.textPrimary,
          fontFamily: uiFamily?.isNotEmpty == true ? uiFamily : null,
        ),
        bodySmall: RuyiTextStyles.bodySmall.copyWith(
          color: palette.textSecondary,
          fontFamily: uiFamily?.isNotEmpty == true ? uiFamily : null,
        ),
        titleLarge: RuyiTextStyles.section.copyWith(
          color: palette.textPrimary,
          fontFamily: uiFamily?.isNotEmpty == true ? uiFamily : null,
        ),
        titleMedium: const TextStyle(fontSize: 14.5, height: 20 / 14.5, fontWeight: FontWeight.w600)
            .copyWith(
              color: palette.textPrimary,
              fontFamily: uiFamily?.isNotEmpty == true ? uiFamily : null,
            ),
        titleSmall: const TextStyle(fontSize: 13, height: 18 / 13, fontWeight: FontWeight.w600)
            .copyWith(
              color: palette.textPrimary,
              fontFamily: uiFamily?.isNotEmpty == true ? uiFamily : null,
            ),
        labelLarge: const TextStyle(fontSize: 13, height: 18 / 13, fontWeight: FontWeight.w600)
            .copyWith(
              color: palette.textPrimary,
              fontFamily: uiFamily?.isNotEmpty == true ? uiFamily : null,
            ),
        labelMedium: RuyiTextStyles.caption.copyWith(
          color: palette.textSecondary,
          fontWeight: FontWeight.w500,
          fontFamily: uiFamily?.isNotEmpty == true ? uiFamily : null,
        ),
        labelSmall: const TextStyle(fontSize: 11.5, height: 16 / 11.5, fontWeight: FontWeight.w400)
            .copyWith(
              color: palette.textMuted,
              fontFamily: uiFamily?.isNotEmpty == true ? uiFamily : null,
            ),
      );

  final baseTokens = RuyiTokens.forColors(
    textPrimary: palette.textPrimary,
    textSecondary: palette.textSecondary,
    textMuted: palette.textMuted,
    overlayColor: isDark ? const Color(0xFF000000) : const Color(0xFF0F172A),
    reduceMotion: reduceMotion,
  );
  final tokens = baseTokens.copyWith(
    mono: baseTokens.mono.copyWith(
      fontFamily: config.codeFontFamily,
      fontSize: config.codeFontSize,
      fontFamilyFallback: <String>[
        config.codeFontFamily,
        ...RuyiTextStyles.monoFallback,
      ],
    ),
  );

  return base.copyWith(
    brightness: brightness,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: palette.bgCanvas,
    canvasColor: palette.bgCanvas,
    cardColor: palette.bgCanvas,
    dividerColor: palette.borderHairline,
    splashFactory: NoSplash.splashFactory,
    splashColor: Colors.transparent,
    highlightColor: Colors.transparent,
    hoverColor: palette.bgHover,
    focusColor: palette.accentSoft,
    disabledColor: tokens.textDisabled,
    textTheme: textTheme,
    primaryTextTheme: textTheme,
    iconTheme: IconThemeData(color: palette.textSecondary, size: 18),
    dividerTheme: DividerThemeData(
      color: palette.borderHairline,
      thickness: 1,
      space: 1,
    ),
    cardTheme: CardThemeData(
      color: palette.bgCanvas,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: RuyiRadius.radiusMd,
        side: BorderSide(color: palette.borderHairline),
      ),
    ),
    appBarTheme: AppBarThemeData(
      backgroundColor: palette.bgCanvas,
      foregroundColor: palette.textPrimary,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: palette.bgCanvas,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: RuyiTextStyles.title.copyWith(color: palette.textPrimary),
      contentTextStyle: RuyiTextStyles.bodySmall.copyWith(color: palette.textSecondary),
      shape: RoundedRectangleBorder(
        borderRadius: RuyiRadius.radiusLg,
        side: BorderSide(color: palette.borderHairline),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: palette.bgCanvas,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shadowColor: const Color(0xFF000000).withValues(alpha: isDark ? 0.50 : 0.12),
      menuPadding: const EdgeInsets.symmetric(vertical: 5),
      textStyle: RuyiTextStyles.bodySmall.copyWith(
        color: palette.textPrimary,
        fontWeight: FontWeight.w400,
      ),
      labelTextStyle: WidgetStatePropertyAll(
        RuyiTextStyles.bodySmall.copyWith(
          color: palette.textPrimary,
          fontSize: 12.5,
          fontWeight: FontWeight.w400,
        ),
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: palette.borderHairline),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return palette.accentSoft;
          return Colors.transparent;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return palette.accent;
          if (states.contains(WidgetState.disabled)) return palette.textMuted;
          return palette.textSecondary;
        }),
        side: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BorderSide(color: palette.accent);
          }
          return BorderSide(color: palette.borderStrong);
        }),
        overlayColor: WidgetStatePropertyAll(palette.accentSoft),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
        ),
        visualDensity: VisualDensity.compact,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: palette.bgCanvas,
      disabledColor: palette.bgSubtle,
      selectedColor: palette.accentSoft,
      checkmarkColor: palette.accent,
      labelStyle: TextStyle(fontSize: 12, color: palette.textSecondary),
      secondaryLabelStyle: TextStyle(fontSize: 12, color: palette.accent),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      side: BorderSide(color: palette.borderHairline),
      shape: RoundedRectangleBorder(borderRadius: RuyiRadius.radiusSm),
      surfaceTintColor: Colors.transparent,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return palette.accent.computeLuminance() > 0.4 ? palette.bgCanvas : Colors.white;
        }
        return palette.textMuted;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return palette.accent;
        return palette.bgSubtle;
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return Colors.transparent;
        return palette.borderStrong;
      }),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: palette.textPrimary,
      unselectedLabelColor: palette.textSecondary,
      labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      unselectedLabelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
      indicatorColor: palette.accent,
      indicatorSize: TabBarIndicatorSize.tab,
      dividerColor: palette.borderHairline,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.dragged)) {
          return palette.textMuted.withValues(alpha: 0.65);
        }
        return palette.borderStrong.withValues(alpha: 0.65);
      }),
      trackColor: WidgetStatePropertyAll(Colors.transparent),
      thumbVisibility: const WidgetStatePropertyAll(false),
      radius: const Radius.circular(99),
      thickness: const WidgetStatePropertyAll(6),
      crossAxisMargin: 2,
      mainAxisMargin: 4,
    ),
    tooltipTheme: TooltipThemeData(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF242936) : const Color(0xFF181D26),
        borderRadius: RuyiRadius.radiusSm,
        border: Border.all(
          color: isDark ? const Color(0xFF3A4152) : const Color(0xFF2A3140),
        ),
        boxShadow: tokens.elevationMid,
      ),
      textStyle: const TextStyle(
        color: Color(0xFFF9FAFB),
        fontSize: 11.5,
        height: 15 / 11.5,
        fontWeight: FontWeight.w500,
      ),
      waitDuration: const Duration(milliseconds: 420),
      showDuration: const Duration(seconds: 2),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: palette.accent,
      linearTrackColor: palette.bgSubtle,
      circularTrackColor: palette.bgSubtle,
    ),
    listTileTheme: ListTileThemeData(
      tileColor: Colors.transparent,
      iconColor: palette.textSecondary,
      textColor: palette.textPrimary,
      dense: true,
      shape: RoundedRectangleBorder(borderRadius: RuyiRadius.radiusSm),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: palette.bgCanvas,
      contentTextStyle: RuyiTextStyles.bodySmall.copyWith(color: palette.textPrimary),
      shape: RoundedRectangleBorder(
        borderRadius: RuyiRadius.radiusMd,
        side: BorderSide(color: palette.borderHairline),
      ),
    ),
    pageTransitionsTheme: reduceMotion
        ? const PageTransitionsTheme(
            builders: <TargetPlatform, PageTransitionsBuilder>{
              TargetPlatform.android: _NoTransitionsBuilder(),
              TargetPlatform.iOS: _NoTransitionsBuilder(),
              TargetPlatform.macOS: _NoTransitionsBuilder(),
              TargetPlatform.windows: _NoTransitionsBuilder(),
              TargetPlatform.linux: _NoTransitionsBuilder(),
            },
          )
        : base.pageTransitionsTheme,
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return palette.bgSubtle;
          if (states.contains(WidgetState.hovered)) {
            return Color.lerp(palette.accent, Colors.white, isDark ? 0.12 : 0.08);
          }
          if (states.contains(WidgetState.pressed)) {
            return Color.lerp(palette.accent, Colors.black, 0.10);
          }
          return palette.accent;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return palette.textMuted;
          return onAccent;
        }),
        overlayColor: WidgetStatePropertyAll(onAccent.withValues(alpha: 0.08)),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(0),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        ),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(RuyiRadius.md)),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(palette.textPrimary),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered)) return palette.bgHover.withValues(alpha: 0.6);
          return Colors.transparent;
        }),
        side: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered)) return BorderSide(color: palette.textMuted.withValues(alpha: 0.6));
          return BorderSide(color: palette.borderStrong);
        }),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(RuyiRadius.md)),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return palette.textMuted;
          if (states.contains(WidgetState.hovered)) return palette.textPrimary;
          return palette.textSecondary;
        }),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered)) return palette.bgHover.withValues(alpha: 0.55);
          return Colors.transparent;
        }),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(RuyiRadius.md)),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: palette.bgCanvas,
      labelStyle: TextStyle(fontSize: 12.5, color: palette.textSecondary),
      hintStyle: TextStyle(color: palette.textMuted, fontSize: 12.5),
      helperStyle: TextStyle(fontSize: 11.5, color: palette.textMuted),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        borderSide: BorderSide(color: palette.borderStrong),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        borderSide: BorderSide(color: palette.borderHairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        borderSide: BorderSide(color: palette.accent, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        borderSide: BorderSide(color: palette.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        borderSide: BorderSide(color: palette.error, width: 1.5),
      ),
    ),
    extensions: <ThemeExtension<dynamic>>[palette, tokens],
  );
}

ThemeData buildRuyiLightTheme({
  bool highContrast = false,
  bool reduceMotion = false,
  RuyiThemeConfig? config,
}) {
  final effective = (config ?? const RuyiThemeConfig()).copyWith(
    contrast: config?.contrast ??
        (highContrast ? RuyiContrast.high : RuyiContrast.standard),
    reduceMotion: config?.reduceMotion ?? reduceMotion,
  );
  return _buildTheme(
    Brightness.light,
    effective.highContrast ? RuyiPalette.highContrastLight : RuyiPalette.light,
    config: effective,
  );
}

ThemeData buildRuyiDarkTheme({
  bool highContrast = false,
  bool reduceMotion = false,
  RuyiThemeConfig? config,
}) {
  final effective = (config ?? const RuyiThemeConfig()).copyWith(
    contrast: config?.contrast ??
        (highContrast ? RuyiContrast.high : RuyiContrast.standard),
    reduceMotion: config?.reduceMotion ?? reduceMotion,
  );
  return _buildTheme(
    Brightness.dark,
    effective.highContrast ? RuyiPalette.highContrastDark : RuyiPalette.dark,
    config: effective,
  );
}
