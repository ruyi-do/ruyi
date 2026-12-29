import 'package:material_ui/material_ui.dart';

/// Design tokens matching the Qoder-inspired light macOS workbench aesthetic.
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
  static const Color textMuted = Color(0xFF9CA3AF);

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

ThemeData buildRuyiLightTheme() {
  const colorScheme = ColorScheme.light(
    primary: RuyiColors.accent,
    onPrimary: Colors.white,
    secondary: RuyiColors.blue,
    surface: RuyiColors.bgCanvas,
    onSurface: RuyiColors.textPrimary,
    outline: RuyiColors.borderHairline,
    error: RuyiColors.error,
  );

  return ThemeData.light(useMaterial3: true).copyWith(
    colorScheme: colorScheme,
    scaffoldBackgroundColor: RuyiColors.bgCanvas,
    dividerColor: RuyiColors.borderHairline,
    dividerTheme: const DividerThemeData(
      color: RuyiColors.borderHairline,
      thickness: 1,
      space: 1,
    ),
    cardColor: RuyiColors.bgCanvas,
    dialogTheme: const DialogThemeData(
      backgroundColor: RuyiColors.bgCanvas,
      surfaceTintColor: Colors.transparent,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: RuyiColors.bgCanvas,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: RuyiColors.borderHairline),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: RuyiColors.accent,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: RuyiColors.textPrimary,
        side: const BorderSide(color: RuyiColors.borderStrong),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: RuyiColors.textSecondary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: RuyiColors.bgCanvas,
      hintStyle: const TextStyle(color: RuyiColors.textMuted, fontSize: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: RuyiColors.borderStrong),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: RuyiColors.borderHairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: RuyiColors.accent, width: 1.5),
      ),
    ),
  );
}
