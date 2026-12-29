import 'package:flutter/widgets.dart';

/// Locale-aware inline string helper so feature code can add bilingual strings
/// without racing on shared ARB files. Prefer existing AppLocalizations keys
/// where one already exists.
String tr(BuildContext context, {required String en, required String zh}) {
  final code = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
  return code.toLowerCase().startsWith('zh') ? zh : en;
}

String compactTokens(num n) {
  final v = n.toDouble();
  if (v.abs() >= 1000000) return '${(v / 1000000).toStringAsFixed(1)}M';
  if (v.abs() >= 1000) return '${(v / 1000).toStringAsFixed(1)}k';
  return n.round().toString();
}
