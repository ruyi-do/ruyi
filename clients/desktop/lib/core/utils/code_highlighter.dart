import 'dart:collection';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/painting.dart';

import '../theme/ruyi_theme.dart';

final RegExp _codeTokenRe = RegExp(
  r'(//[^\n]*|#[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|'
  r"'(?:\\.|[^'\\])*'"
  r'|\b(?:func|fn|def|class|struct|enum|interface|type|package|import|export|from|return|if|else|for|while|switch|case|break|continue|const|var|let|final|async|await|try|catch|throw|new|true|false|null|nil|none|pub|mut|impl)\b|\b\d+(?:\.\d+)?\b)',
);

typedef _HighlightCacheKey = (String, Color, Color, Color, Color);

const int _highlightCacheCapacity = 256;
final LinkedHashMap<_HighlightCacheKey, List<TextSpan>> _highlightCache =
    LinkedHashMap<_HighlightCacheKey, List<TextSpan>>();

bool _startsWithAsciiDigit(String token) {
  if (token.isEmpty) return false;
  final codeUnit = token.codeUnitAt(0);
  return codeUnit >= 0x30 && codeUnit <= 0x39;
}

@visibleForTesting
void clearHighlightCodeCache() => _highlightCache.clear();

@visibleForTesting
int get highlightCodeCacheLength => _highlightCache.length;

/// Lightweight regex-based token colouring shared by timeline code blocks,
/// diff rows and the file preview dialog.
TextSpan highlightCode(
  String code, {
  required RuyiPalette palette,
  required TextStyle baseStyle,
}) {
  if (code.length > 24000) {
    return TextSpan(text: code, style: baseStyle);
  }
  final key = (
    code,
    palette.textMuted,
    palette.diffAddedText,
    palette.warning,
    palette.blue,
  );
  final cached = _highlightCache.remove(key);
  if (cached != null) {
    _highlightCache[key] = cached;
    return TextSpan(style: baseStyle, children: cached);
  }
  final spans = <TextSpan>[];
  var cursor = 0;
  for (final m in _codeTokenRe.allMatches(code)) {
    if (m.start > cursor) {
      spans.add(TextSpan(text: code.substring(cursor, m.start)));
    }
    final tok = m.group(0)!;
    Color? color;
    FontWeight? weight;
    if (tok.startsWith('//') || tok.startsWith('#') || tok.startsWith('/*')) {
      color = palette.textMuted;
    } else if (tok.startsWith('"') || tok.startsWith("'")) {
      color = palette.diffAddedText;
    } else if (_startsWithAsciiDigit(tok)) {
      color = palette.warning;
    } else {
      color = palette.blue;
      weight = FontWeight.w500;
    }
    spans.add(TextSpan(
      text: tok,
      style: TextStyle(color: color, fontWeight: weight),
    ));
    cursor = m.end;
  }
  if (cursor < code.length) {
    spans.add(TextSpan(text: code.substring(cursor)));
  }
  final unmodifiable = List<TextSpan>.unmodifiable(spans);
  if (_highlightCache.length >= _highlightCacheCapacity) {
    _highlightCache.remove(_highlightCache.keys.first);
  }
  _highlightCache[key] = unmodifiable;
  return TextSpan(style: baseStyle, children: unmodifiable);
}
