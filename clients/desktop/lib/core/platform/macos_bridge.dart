import 'package:flutter/services.dart';

class MacosBridge {
  static const MethodChannel _channel = MethodChannel('do.ruyi.desktop/native');

  static Future<String?> pickDirectory({String? initialPath}) async {
    try {
      return await _channel.invokeMethod<String>(
        'pickDirectory',
        <String, dynamic>{'initialPath': ?initialPath},
      );
    } on MissingPluginException {
      return null;
    }
  }

  static Future<bool> revealInFinder(String path) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'revealInFinder',
        <String, dynamic>{'path': path},
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> setDockBadge(int count) async {
    try {
      await _channel.invokeMethod<bool>(
        'setDockBadge',
        <String, dynamic>{'label': count > 0 ? '$count' : ''},
      );
    } on MissingPluginException {
      // Ignore in headless tests.
    }
  }

  static Future<void> postNotification({
    required String title,
    required String body,
  }) async {
    try {
      await _channel.invokeMethod<bool>(
        'postNotification',
        <String, dynamic>{'title': title, 'body': body},
      );
    } on MissingPluginException {
      // Ignore in headless tests.
    }
  }
}
