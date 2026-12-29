import 'dart:ui' show Brightness;

import 'package:flutter/painting.dart';

import '../theme/ruyi_theme.dart';

/// Theme-aware ANSI SGR escape-code parser for job/PTY terminal output.
///
/// Supports 16-color, 256-color (`38;5;n` / `48;5;n`) and truecolor
/// (`38;2;r;g;b` / `48;2;r;g;b`) foreground/background sequences, bold, faint,
/// italic, underline and reverse video. Non-SGR CSI cursor/control sequences
/// and OSC strings are stripped without dropping surrounding printable text.
class AnsiParser {
  AnsiParser._();

  // OSC strings, CSI sequences (including C1 CSI), and 2-char ESC sequences.
  static final RegExp _ansiSequenceRe = RegExp(
    r'(?:\x1B\][^\x07\x1B]*(?:\x07|\x1B\\))|(?:(?:\x1B\[|\x9B)[0-?]*[ -/]*[@-~])|(?:\x1B[ -/]*[@-~])',
  );

  static const Map<int, Color> _fgColorsLight = <int, Color>{
    30: Color(0xFF1F2937),
    31: Color(0xFFDC2626),
    32: Color(0xFF15803D),
    33: Color(0xFFA16207),
    34: Color(0xFF1D4ED8),
    35: Color(0xFF7E22CE),
    36: Color(0xFF0E7490),
    // ANSI white on a light background must be dark enough to read.
    37: Color(0xFF4B5563),
    90: Color(0xFF4B5563),
    91: Color(0xFFB91C1C),
    92: Color(0xFF166534),
    93: Color(0xFF854D0E),
    94: Color(0xFF2563EB),
    95: Color(0xFF7E22CE),
    96: Color(0xFF0E7490),
    97: Color(0xFF374151),
  };

  static const Map<int, Color> _fgColorsDark = <int, Color>{
    30: Color(0xFF9CA3AF),
    31: Color(0xFFF87171),
    32: Color(0xFF4ADE80),
    33: Color(0xFFFBBF24),
    34: Color(0xFF60A5FA),
    35: Color(0xFFC084FC),
    36: Color(0xFF22D3EE),
    37: Color(0xFFE5E7EB),
    90: Color(0xFF9CA3AF),
    91: Color(0xFFFCA5A5),
    92: Color(0xFF86EFAC),
    93: Color(0xFFFCD34D),
    94: Color(0xFF93C5FD),
    95: Color(0xFFD8B4FE),
    96: Color(0xFF67E8F9),
    97: Color(0xFFFFFFFF),
  };

  static const List<int> _baseCodes = <int>[
    30, 31, 32, 33, 34, 35, 36, 37,
    90, 91, 92, 93, 94, 95, 96, 97,
  ];

  /// Converts SGR sequences into [TextSpan]s.
  ///
  /// Background brightness resolution priority: [darkBackground] > [palette] >
  /// [brightness] > inferred from `baseStyle.color` (light text implies a dark
  /// terminal background). Unspecified foreground (`39` / reset) always
  /// inherits `baseStyle.color`.
  static TextSpan toTextSpan(
    String input, {
    required TextStyle baseStyle,
    Brightness? brightness,
    RuyiPalette? palette,
    bool? darkBackground,
  }) {
    if (!input.contains('\x1B') && !input.contains('\x9B')) {
      return TextSpan(text: input, style: baseStyle);
    }
    final isDark = darkBackground ??
        (palette != null
            ? palette.bgCanvas.computeLuminance() < 0.3
            : (brightness != null
                ? brightness == Brightness.dark
                : (baseStyle.color != null
                    ? baseStyle.color!.computeLuminance() > 0.5
                    : true)));
    final defaultBg = palette?.bgCanvas ??
        (isDark ? const Color(0xFF111316) : const Color(0xFFFCFCFD));
    final defaultFg = baseStyle.color ??
        (isDark ? const Color(0xFFF3F4F6) : const Color(0xFF111827));

    final matches = _ansiSequenceRe.allMatches(input).toList(growable: false);
    if (matches.isEmpty) {
      return TextSpan(text: input, style: baseStyle);
    }

    final children = <TextSpan>[];
    var cursor = 0;
    var state = const _AnsiState();

    void emitSegment(String raw) {
      if (raw.isEmpty) return;
      var fg = state.fg;
      var bg = state.bg;
      if (state.inverse) {
        fg = bg ?? defaultBg;
        bg = state.fg ?? defaultFg;
      }
      // SGR 37 maps to a muted/dark tone on light backgrounds; ensure 256/truecolor
      // foregrounds also remain readable against their effective background.
      if (fg != null && state.fgExplicitExtended) {
        fg = _ensureContrast(fg, bg ?? defaultBg, isDark: isDark);
      }
      children.add(TextSpan(
        text: raw,
        style: baseStyle.copyWith(
          color: state.faint && fg != null
              ? fg.withValues(alpha: 0.78)
              : (fg ?? baseStyle.color),
          backgroundColor: bg,
          fontWeight: state.bold
              ? FontWeight.w700
              : (state.faint ? FontWeight.w400 : baseStyle.fontWeight),
          fontStyle: state.italic ? FontStyle.italic : baseStyle.fontStyle,
          decoration: _decoration(state.underline, baseStyle.decoration),
        ),
      ));
    }

    for (final m in matches) {
      final token = m.group(0)!;
      if (m.start > cursor) {
        emitSegment(input.substring(cursor, m.start));
      }
      // SGR sequences are CSI ... m; strip every other CSI/OSC escape.
      final isSgr = token.startsWith('\x1B[') &&
          token.endsWith('m') &&
          token.length >= 3;
      if (isSgr) {
        final rawParams = token.substring(2, token.length - 1);
        state = state.apply(rawParams, isDark: isDark);
      }
      cursor = m.end;
    }
    if (cursor < input.length) {
      emitSegment(input.substring(cursor));
    }

    if (children.isEmpty) {
      return TextSpan(text: '', style: baseStyle);
    }
    if (children.length == 1) {
      return children.first;
    }
    return TextSpan(style: baseStyle, children: children);
  }

  static TextDecoration? _decoration(bool underline, TextDecoration? base) {
    if (underline) return TextDecoration.underline;
    if (base == null) return null;
    return base == TextDecoration.none ? TextDecoration.none : base;
  }

  static double _contrastRatio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final lighter = la > lb ? la : lb;
    final darker = la > lb ? lb : la;
    return (lighter + 0.05) / (darker + 0.05);
  }

  static Color _ensureContrast(Color color, Color bg, {required bool isDark}) {
    if (_contrastRatio(color, bg) >= 3.0) return color;
    var hsl = HSLColor.fromColor(color);
    for (var i = 0; i < 10; i++) {
      final nextL = isDark
          ? (hsl.lightness + 0.08).clamp(0.0, 1.0)
          : (hsl.lightness - 0.08).clamp(0.0, 1.0);
      hsl = hsl.withLightness(nextL);
      final candidate = hsl.toColor();
      if (_contrastRatio(candidate, bg) >= 3.5) return candidate;
      if ((isDark && hsl.lightness >= 0.98) || (!isDark && hsl.lightness <= 0.02)) {
        break;
      }
    }
    return hsl.toColor();
  }
}

class _AnsiState {
  const _AnsiState({
    this.fg,
    this.bg,
    this.bold = false,
    this.faint = false,
    this.italic = false,
    this.underline = false,
    this.inverse = false,
    this.fgExplicitExtended = false,
  });

  final Color? fg;
  final Color? bg;
  final bool bold;
  final bool faint;
  final bool italic;
  final bool underline;
  final bool inverse;
  final bool fgExplicitExtended;

  _AnsiState copyWith({
    Color? fg,
    bool clearFg = false,
    Color? bg,
    bool clearBg = false,
    bool? bold,
    bool? faint,
    bool? italic,
    bool? underline,
    bool? inverse,
    bool? fgExplicitExtended,
  }) {
    return _AnsiState(
      fg: clearFg ? null : (fg ?? this.fg),
      bg: clearBg ? null : (bg ?? this.bg),
      bold: bold ?? this.bold,
      faint: faint ?? this.faint,
      italic: italic ?? this.italic,
      underline: underline ?? this.underline,
      inverse: inverse ?? this.inverse,
      fgExplicitExtended: fgExplicitExtended ?? this.fgExplicitExtended,
    );
  }

  _AnsiState apply(String rawParams, {required bool isDark}) {
    if (rawParams.isEmpty) return const _AnsiState();
    final parts = rawParams.split(';');
    var s = this;
    const base = AnsiParser._baseCodes;

    for (var i = 0; i < parts.length; i++) {
      final code = int.tryParse(parts[i]) ?? 0;
      if (code == 0) {
        s = const _AnsiState();
      } else if (code == 1) {
        s = s.copyWith(bold: true, faint: false);
      } else if (code == 2) {
        s = s.copyWith(faint: true, bold: false);
      } else if (code == 3) {
        s = s.copyWith(italic: true);
      } else if (code == 4 || code == 21) {
        s = s.copyWith(underline: true);
      } else if (code == 7) {
        s = s.copyWith(inverse: true);
      } else if (code == 22) {
        s = s.copyWith(bold: false, faint: false);
      } else if (code == 23) {
        s = s.copyWith(italic: false);
      } else if (code == 24) {
        s = s.copyWith(underline: false);
      } else if (code == 27) {
        s = s.copyWith(inverse: false);
      } else if (code == 39) {
        s = s.copyWith(clearFg: true, fgExplicitExtended: false);
      } else if (code == 49) {
        s = s.copyWith(clearBg: true);
      } else if (code >= 30 && code <= 37) {
        final key = base[code - 30];
        s = s.copyWith(
          fg: (isDark ? AnsiParser._fgColorsDark : AnsiParser._fgColorsLight)[key],
          fgExplicitExtended: false,
        );
      } else if (code >= 40 && code <= 47) {
        final fgKey = base[code - 40];
        // Background colors are slightly muted so text on top stays readable.
        s = s.copyWith(
          bg: (isDark ? AnsiParser._fgColorsDark : AnsiParser._fgColorsLight)[fgKey],
        );
      } else if (code >= 90 && code <= 97) {
        s = s.copyWith(
          fg: (isDark ? AnsiParser._fgColorsDark : AnsiParser._fgColorsLight)[code]!,
          fgExplicitExtended: false,
        );
      } else if (code >= 100 && code <= 107) {
        final fgKey = base[code - 100 + 8];
        s = s.copyWith(
          bg: (isDark ? AnsiParser._fgColorsDark : AnsiParser._fgColorsLight)[fgKey],
        );
      } else if (code == 38 || code == 48) {
        final isFg = code == 38;
        if (i + 2 < parts.length && parts[i + 1] == '5') {
          final idx = int.tryParse(parts[i + 2]) ?? 0;
          final c = _xterm256(idx, isDark: isDark, isBg: !isFg);
          s = isFg
              ? s.copyWith(fg: c, fgExplicitExtended: true)
              : s.copyWith(bg: c);
          i += 2;
        } else if (i + 4 < parts.length && parts[i + 1] == '2') {
          final r = (int.tryParse(parts[i + 2]) ?? 0).clamp(0, 255);
          final g = (int.tryParse(parts[i + 3]) ?? 0).clamp(0, 255);
          final b = (int.tryParse(parts[i + 4]) ?? 0).clamp(0, 255);
          final c = Color.fromARGB(255, r, g, b);
          s = isFg
              ? s.copyWith(fg: c, fgExplicitExtended: true)
              : s.copyWith(bg: c);
          i += 4;
        }
      }
    }
    return s;
  }

  static Color _xterm256(int index, {required bool isDark, required bool isBg}) {
    if (index < 0) index = 0;
    if (index > 255) index = 255;
    if (index < 16) {
      final ansiCode = index < 8 ? 30 + index : 90 + (index - 8);
      final table = isDark ? AnsiParser._fgColorsDark : AnsiParser._fgColorsLight;
      return table[ansiCode]!;
    }
    if (index < 232) {
      const levels = <int>[0, 95, 135, 175, 215, 255];
      final n = index - 16;
      final r = levels[(n ~/ 36) % 6];
      final g = levels[(n ~/ 6) % 6];
      final b = levels[n % 6];
      return Color.fromARGB(255, r, g, b);
    }
    final gray = 8 + (index - 232) * 10;
    return Color.fromARGB(255, gray, gray, gray);
  }
}
