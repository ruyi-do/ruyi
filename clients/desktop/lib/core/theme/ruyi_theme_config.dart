import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:material_ui/material_ui.dart';

/// Contrast level for the desktop theme.
enum RuyiContrast {
  standard,
  high;

  static RuyiContrast fromName(String? raw) {
    return raw == 'high' ? RuyiContrast.high : RuyiContrast.standard;
  }
}

/// Curated accent preset with tuned light/dark shades.
@immutable
class RuyiAccentPreset {
  const RuyiAccentPreset({
    required this.id,
    required this.labelEn,
    required this.labelZh,
    required this.lightAccent,
    required this.lightAccentSoft,
    required this.darkAccent,
    required this.darkAccentSoft,
  });

  final String id;
  final String labelEn;
  final String labelZh;
  final Color lightAccent;
  final Color lightAccentSoft;
  final Color darkAccent;
  final Color darkAccentSoft;

  static const String defaultId = 'teal';

  static const List<RuyiAccentPreset> all = <RuyiAccentPreset>[
    RuyiAccentPreset(
      id: 'teal',
      labelEn: 'Teal',
      labelZh: '青黛',
      lightAccent: Color(0xFF2B5B60),
      lightAccentSoft: Color(0xFFE7F0F0),
      darkAccent: Color(0xFF4F9A9E),
      darkAccentSoft: Color(0xFF172A2D),
    ),
    RuyiAccentPreset(
      id: 'blue',
      labelEn: 'Blue',
      labelZh: '海蓝',
      lightAccent: Color(0xFF2563EB),
      lightAccentSoft: Color(0xFFEFF6FF),
      darkAccent: Color(0xFF60A5FA),
      darkAccentSoft: Color(0xFF17253B),
    ),
    RuyiAccentPreset(
      id: 'forest',
      labelEn: 'Forest',
      labelZh: '松绿',
      lightAccent: Color(0xFF1E6F4D),
      lightAccentSoft: Color(0xFFE6F4ED),
      darkAccent: Color(0xFF4ADE80),
      darkAccentSoft: Color(0xFF122C1F),
    ),
    RuyiAccentPreset(
      id: 'indigo',
      labelEn: 'Indigo',
      labelZh: '靛青',
      lightAccent: Color(0xFF4F46E5),
      lightAccentSoft: Color(0xFFEEF2FF),
      darkAccent: Color(0xFF818CF8),
      darkAccentSoft: Color(0xFF1E1F3A),
    ),
    RuyiAccentPreset(
      id: 'amber',
      labelEn: 'Amber',
      labelZh: '琥珀',
      lightAccent: Color(0xFFB45309),
      lightAccentSoft: Color(0xFFFFFBEB),
      darkAccent: Color(0xFFFBBF24),
      darkAccentSoft: Color(0xFF2B2110),
    ),
    RuyiAccentPreset(
      id: 'rose',
      labelEn: 'Rose',
      labelZh: '绯红',
      lightAccent: Color(0xFFBE123C),
      lightAccentSoft: Color(0xFFFFF1F2),
      darkAccent: Color(0xFFFB7185),
      darkAccentSoft: Color(0xFF31141B),
    ),
  ];

  static RuyiAccentPreset byId(String? id) {
    if (id == null) return all.first;
    for (final preset in all) {
      if (preset.id == id) return preset;
    }
    return all.first;
  }
}

/// Curated monospace code font options.
const List<String> kRuyiCodeFontPresets = <String>[
  'Menlo',
  'SF Mono',
  'JetBrains Mono',
  'Fira Code',
  'Cascadia Code',
];

/// Curated UI sans font options (`null` means system default).
const List<String> kRuyiUiFontPresets = <String>[
  'SF Pro Text',
  'PingFang SC',
  'Inter',
  'Helvetica Neue',
];

/// Portable appearance configuration inspired by Codex Desktop's Appearance tab.
@immutable
class RuyiThemeConfig extends Equatable {
  const RuyiThemeConfig({
    this.accentPresetId = RuyiAccentPreset.defaultId,
    this.customAccentHex,
    this.contrast = RuyiContrast.standard,
    this.reduceMotion = false,
    this.uiFontFamily,
    this.codeFontFamily = 'Menlo',
    this.codeFontSize = 12.0,
  });

  static const double minCodeFontSize = 10.5;
  static const double maxCodeFontSize = 16.0;

  final String accentPresetId;
  final String? customAccentHex;
  final RuyiContrast contrast;
  final bool reduceMotion;
  final String? uiFontFamily;
  final String codeFontFamily;
  final double codeFontSize;

  bool get highContrast => contrast == RuyiContrast.high;

  /// Parses `#RRGGBB` or `RRGGBB` safely. Returns `null` on invalid input.
  static Color? parseHexColor(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.trim().replaceFirst('#', '');
    if (cleaned.length != 6) return null;
    final value = int.tryParse(cleaned, radix: 16);
    if (value == null) return null;
    return Color(0xFF000000 | value);
  }

  /// Normalizes a color to uppercase `#RRGGBB`.
  static String formatHexColor(Color color) {
    final rgb = color.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  /// Derives a subtle soft surface tint from [accent] for the given [brightness].
  static Color deriveAccentSoft(Color accent, Brightness brightness, Color baseCanvas) {
    final factor = brightness == Brightness.dark ? 0.22 : 0.10;
    return Color.lerp(baseCanvas, accent, factor) ?? accent;
  }

  /// Resolves effective `(accent, accentSoft)` for [brightness] and [baseCanvas].
  (Color accent, Color accentSoft) resolveAccent(
    Brightness brightness, {
    required Color baseCanvas,
  }) {
    final custom = parseHexColor(customAccentHex);
    if (custom != null) {
      return (custom, deriveAccentSoft(custom, brightness, baseCanvas));
    }
    final preset = RuyiAccentPreset.byId(accentPresetId);
    if (brightness == Brightness.dark) {
      return (preset.darkAccent, preset.darkAccentSoft);
    }
    return (preset.lightAccent, preset.lightAccentSoft);
  }

  RuyiThemeConfig copyWith({
    String? accentPresetId,
    String? customAccentHex,
    bool clearCustomAccent = false,
    RuyiContrast? contrast,
    bool? reduceMotion,
    String? uiFontFamily,
    bool clearUiFont = false,
    String? codeFontFamily,
    double? codeFontSize,
  }) {
    return RuyiThemeConfig(
      accentPresetId: accentPresetId ?? this.accentPresetId,
      customAccentHex:
          clearCustomAccent ? null : (customAccentHex ?? this.customAccentHex),
      contrast: contrast ?? this.contrast,
      reduceMotion: reduceMotion ?? this.reduceMotion,
      uiFontFamily: clearUiFont ? null : (uiFontFamily ?? this.uiFontFamily),
      codeFontFamily: codeFontFamily ?? this.codeFontFamily,
      codeFontSize: codeFontSize == null
          ? this.codeFontSize
          : codeFontSize.clamp(minCodeFontSize, maxCodeFontSize),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'version': 1,
        'accentPresetId': accentPresetId,
        if (customAccentHex != null && customAccentHex!.trim().isNotEmpty)
          'customAccentHex': customAccentHex,
        'contrast': contrast.name,
        'reduceMotion': reduceMotion,
        if (uiFontFamily != null && uiFontFamily!.trim().isNotEmpty)
          'uiFontFamily': uiFontFamily,
        'codeFontFamily': codeFontFamily,
        'codeFontSize': codeFontSize,
      };

  static RuyiThemeConfig fromJson(Map<String, dynamic>? raw) {
    if (raw == null) return const RuyiThemeConfig();
    final presetRaw = (raw['accentPresetId'] as String?)?.trim();
    final validPreset = RuyiAccentPreset.all.any((p) => p.id == presetRaw)
        ? presetRaw!
        : RuyiAccentPreset.defaultId;
    final customParsed = parseHexColor(raw['customAccentHex'] as String?);
    final contrast = RuyiContrast.fromName(raw['contrast'] as String?);
    final reduceMotion = raw['reduceMotion'] == true;
    final uiFontRaw = (raw['uiFontFamily'] as String?)?.trim();
    final uiFont = (uiFontRaw != null && uiFontRaw.isNotEmpty) ? uiFontRaw : null;
    final codeFontRaw = (raw['codeFontFamily'] as String?)?.trim();
    final codeFont =
        (codeFontRaw != null && codeFontRaw.isNotEmpty) ? codeFontRaw : 'Menlo';
    final sizeRaw = raw['codeFontSize'];
    final codeFontSize = (sizeRaw is num && sizeRaw.isFinite)
        ? sizeRaw.toDouble().clamp(minCodeFontSize, maxCodeFontSize)
        : 12.0;

    return RuyiThemeConfig(
      accentPresetId: validPreset,
      customAccentHex: customParsed == null ? null : formatHexColor(customParsed),
      contrast: contrast,
      reduceMotion: reduceMotion,
      uiFontFamily: uiFont,
      codeFontFamily: codeFont,
      codeFontSize: codeFontSize,
    );
  }

  /// Serializes this configuration as pretty JSON for export/sharing.
  String toPrettyJson() => '${const JsonEncoder.withIndent('  ').convert(toJson())}\n';

  /// Parses an imported JSON payload. Throws [FormatException] on invalid JSON.
  static RuyiThemeConfig parseImportedJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Theme JSON must be an object.');
    }
    final map = Map<String, dynamic>.from(decoded);
    // Reject explicitly malformed custom hex values on import.
    if (map.containsKey('customAccentHex') &&
        map['customAccentHex'] != null &&
        parseHexColor(map['customAccentHex'] as String?) == null) {
      throw const FormatException('customAccentHex must be a #RRGGBB color.');
    }
    return fromJson(map);
  }

  @override
  List<Object?> get props => [
        accentPresetId,
        customAccentHex,
        contrast,
        reduceMotion,
        uiFontFamily,
        codeFontFamily,
        codeFontSize,
      ];
}
