import 'package:flutter/painting.dart';

/// Minimal ANSI SGR escape-code parser for job/PTY terminal output.
class AnsiParser {
  AnsiParser._();

  static final RegExp _sgrRe = RegExp(r'\x1B\[([0-9;]*)m');
  static final RegExp _otherOscCsiRe =
      RegExp(r'\x1B\][^\x07\x1B]*(?:\x07|\x1B\\)|\x1B\[[0-9;?]*[ -/]*[@-~]');

  static const Map<int, Color> _fgColors = <int, Color>{
    30: Color(0xFF4B5563),
    31: Color(0xFFDC2626),
    32: Color(0xFF16A34A),
    33: Color(0xFFD97706),
    34: Color(0xFF2563EB),
    35: Color(0xFF9333EA),
    36: Color(0xFF0891B2),
    37: Color(0xFFE5E7EB),
    90: Color(0xFF6B7280),
    91: Color(0xFFEF4444),
    92: Color(0xFF22C55E),
    93: Color(0xFFF59E0B),
    94: Color(0xFF3B82F6),
    95: Color(0xFFA855F7),
    96: Color(0xFF06B6D4),
    97: Color(0xFFFFFFFF),
  };

  /// Strips non-SGR escape codes and converts SGR color/bold codes into [TextSpan]s.
  static TextSpan toTextSpan(String input, {required TextStyle baseStyle}) {
    final cleaned = input.replaceAllMapped(_otherOscCsiRe, (m) {
      final token = m.group(0) ?? '';
      return token.endsWith('m') && token.startsWith('\x1B[') ? token : '';
    });
    if (!cleaned.contains('\x1B[')) {
      return TextSpan(text: cleaned, style: baseStyle);
    }

    final children = <TextSpan>[];
    var cursor = 0;
    Color? currentColor;
    var bold = false;

    for (final m in _sgrRe.allMatches(cleaned)) {
      if (m.start > cursor) {
        children.add(TextSpan(
          text: cleaned.substring(cursor, m.start),
          style: baseStyle.copyWith(
            color: currentColor ?? baseStyle.color,
            fontWeight: bold ? FontWeight.w700 : baseStyle.fontWeight,
          ),
        ));
      }
      final params = m.group(1) ?? '';
      if (params.isEmpty || params == '0') {
        currentColor = null;
        bold = false;
      } else {
        for (final part in params.split(';')) {
          final code = int.tryParse(part) ?? 0;
          if (code == 0) {
            currentColor = null;
            bold = false;
          } else if (code == 1) {
            bold = true;
          } else if (code == 22) {
            bold = false;
          } else if (code == 39) {
            currentColor = null;
          } else if (_fgColors.containsKey(code)) {
            currentColor = _fgColors[code];
          }
        }
      }
      cursor = m.end;
    }
    if (cursor < cleaned.length) {
      children.add(TextSpan(
        text: cleaned.substring(cursor),
        style: baseStyle.copyWith(
          color: currentColor ?? baseStyle.color,
          fontWeight: bold ? FontWeight.w700 : baseStyle.fontWeight,
        ),
      ));
    }
    return TextSpan(style: baseStyle, children: children);
  }
}
