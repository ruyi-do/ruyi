import 'package:flutter/painting.dart';

import '../theme/ruyi_theme.dart';

final RegExp _codeTokenRe = RegExp(
  r'(//[^\n]*|#[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|'
  r"'(?:\\.|[^'\\])*'"
  r'|\b(?:func|fn|def|class|struct|enum|interface|type|package|import|export|from|return|if|else|for|while|switch|case|break|continue|const|var|let|final|async|await|try|catch|throw|new|true|false|null|nil|none|pub|mut|impl)\b|\b\d+(?:\.\d+)?\b)',
);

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
    } else if (RegExp(r'^\d').hasMatch(tok)) {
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
  return TextSpan(style: baseStyle, children: spans);
}