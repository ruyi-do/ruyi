import 'dart:collection';

import 'package:flutter/foundation.dart';

enum AppLogLevel { debug, info, warn, error }

class AppLogEntry {
  const AppLogEntry({
    required this.timestamp,
    required this.level,
    required this.scope,
    required this.message,
    this.error,
    this.stackTrace,
  });

  final DateTime timestamp;
  final AppLogLevel level;
  final String scope;
  final String message;
  final Object? error;
  final StackTrace? stackTrace;

  String format() {
    final ts = timestamp.toIso8601String();
    final lvl = level.name.toUpperCase();
    final suffix = error == null ? '' : ' | $error';
    return '$ts [$lvl][$scope] $message$suffix';
  }
}

/// Lightweight, zero-dependency logger with a bounded in-memory ring buffer.
/// Console output runs only in debug builds; recent entries remain available
/// for diagnostics export in all build modes.
abstract final class AppLogger {
  static const int maxEntries = 500;
  static final Queue<AppLogEntry> _entries = Queue<AppLogEntry>();

  static List<AppLogEntry> recent() => List<AppLogEntry>.unmodifiable(_entries);

  static String dump() => _entries.map((e) => e.format()).join('\n');

  static void clear() => _entries.clear();

  static void debug(
    String scope,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) =>
      _log(AppLogLevel.debug, scope, message, error: error, stackTrace: stackTrace);

  static void info(
    String scope,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) =>
      _log(AppLogLevel.info, scope, message, error: error, stackTrace: stackTrace);

  static void warn(
    String scope,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) =>
      _log(AppLogLevel.warn, scope, message, error: error, stackTrace: stackTrace);

  static void error(
    String scope,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) =>
      _log(AppLogLevel.error, scope, message, error: error, stackTrace: stackTrace);

  static void _log(
    AppLogLevel level,
    String scope,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    final entry = AppLogEntry(
      timestamp: DateTime.now(),
      level: level,
      scope: scope,
      message: message,
      error: error,
      stackTrace: stackTrace,
    );
    _entries.addLast(entry);
    while (_entries.length > maxEntries) {
      _entries.removeFirst();
    }
    if (kDebugMode) {
      debugPrint(entry.format());
      if (stackTrace != null) {
        debugPrint('$stackTrace');
      }
    }
  }
}
