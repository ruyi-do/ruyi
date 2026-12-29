import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';

/// Design tokens for the light macOS workbench palette.
class RuyiColors {
  const RuyiColors._();

  static const Color bgCanvas = Color(0xFFFFFFFF);
  static const Color bgSidebar = Color(0xFFF6F7F9);
  static const Color bgRail = Color(0xFFF2F3F6);
  static const Color bgSubtle = Color(0xFFECEEF2);
  static const Color bgHover = Color(0xFFE7E9EE);
  static const Color bgUserBubble = Color(0xFFE8EAEE);
  static const Color bgCode = Color(0xFFF7F8FA);
  static const Color bgDiffAdded = Color(0xFFE6F6EC);
  static const Color bgDiffRemoved = Color(0xFFFDECEC);
  static const Color bgDiffHunk = Color(0xFFEBF3FE);

  static const Color borderHairline = Color(0xFFE5E7EB);
  static const Color borderStrong = Color(0xFFD1D5DB);

  static const Color textPrimary = Color(0xFF111827);
  static const Color textSecondary = Color(0xFF4B5563);
  static const Color textMuted = Color(0xFF6B7280);

  static const Color accent = Color(0xFF285943);
  static const Color accentSoft = Color(0xFFE8F1EC);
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
    bgCanvas: Color(0xFF141619),
    bgSidebar: Color(0xFF1B1D22),
    bgRail: Color(0xFF17191D),
    bgSubtle: Color(0xFF252830),
    bgHover: Color(0xFF2C3039),
    bgUserBubble: Color(0xFF262A33),
    bgCode: Color(0xFF1A1C21),
    bgDiffAdded: Color(0xFF132A1E),
    bgDiffRemoved: Color(0xFF2D171B),
    bgDiffHunk: Color(0xFF17253B),
    borderHairline: Color(0xFF2B2E36),
    borderStrong: Color(0xFF3C414C),
    textPrimary: Color(0xFFF3F4F6),
    textSecondary: Color(0xFFB4BAC6),
    textMuted: Color(0xFF7B8291),
    accent: Color(0xFF3E8E68),
    accentSoft: Color(0xFF1D3328),
    blue: Color(0xFF60A5FA),
    success: Color(0xFF22C55E),
    warning: Color(0xFFFBBF24),
    warningBg: Color(0xFF2B2312),
    warningBorder: Color(0xFF785A1D),
    error: Color(0xFFF87171),
    errorBg: Color(0xFF2C1719),
    errorBorder: Color(0xFF7F2D32),
    diffAddedText: Color(0xFF6EE7B7),
    diffRemovedText: Color(0xFFFCA5A5),
    diffHunkText: Color(0xFF93C5FD),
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

  AppLocalizations get l10n =>
      AppLocalizations.of(this) ?? lookupAppLocalizations(const Locale('en'));
}

ThemeData _buildTheme(Brightness brightness, RuyiPalette palette) {
  final isDark = brightness == Brightness.dark;
  final base = isDark
      ? ThemeData.dark(useMaterial3: true)
      : ThemeData.light(useMaterial3: true);
  final colorScheme = (isDark ? const ColorScheme.dark() : const ColorScheme.light()).copyWith(
    primary: palette.accent,
    onPrimary: Colors.white,
    secondary: palette.blue,
    surface: palette.bgCanvas,
    onSurface: palette.textPrimary,
    outline: palette.borderHairline,
    error: palette.error,
  );

  return base.copyWith(
    colorScheme: colorScheme,
    scaffoldBackgroundColor: palette.bgCanvas,
    dividerColor: palette.borderHairline,
    dividerTheme: DividerThemeData(
      color: palette.borderHairline,
      thickness: 1,
      space: 1,
    ),
    cardColor: palette.bgCanvas,
    dialogTheme: DialogThemeData(
      backgroundColor: palette.bgCanvas,
      surfaceTintColor: Colors.transparent,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: palette.bgCanvas,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: palette.borderHairline),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: palette.accent,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: palette.textPrimary,
        side: BorderSide(color: palette.borderStrong),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: palette.textSecondary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: palette.bgCanvas,
      hintStyle: TextStyle(color: palette.textMuted, fontSize: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: palette.borderStrong),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: palette.borderHairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: palette.accent, width: 1.5),
      ),
    ),
    extensions: <ThemeExtension<dynamic>>[palette],
  );
}

ThemeData buildRuyiLightTheme() => _buildTheme(Brightness.light, RuyiPalette.light);

ThemeData buildRuyiDarkTheme() => _buildTheme(Brightness.dark, RuyiPalette.dark);
