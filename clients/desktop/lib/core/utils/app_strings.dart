/// Format token counts compactly (e.g. `1.2k`, `3.4M`).
String compactTokens(num n) {
  final v = n.toDouble();
  if (v.abs() >= 1000000) return '${(v / 1000000).toStringAsFixed(1)}M';
  if (v.abs() >= 1000) return '${(v / 1000).toStringAsFixed(1)}k';
  return n.round().toString();
}
