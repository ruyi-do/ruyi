import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class MacosBridge {
  static const MethodChannel _channel = MethodChannel('run.oldbird.ruyi/native');

  static Future<String?> pickDirectory({String? initialPath}) async {
    try {
      return await _channel.invokeMethod<String>(
        'pickDirectory',
        <String, dynamic>{'initialPath': ?initialPath},
      );
    } on MissingPluginException {
      return null;
    } on FlutterError {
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
    } on FlutterError {
      return false;
    }
  }

  static Future<String?> saveFile({String? suggestedName}) async {
    try {
      return await _channel.invokeMethod<String>(
        'saveFile',
        <String, dynamic>{'suggestedName': ?suggestedName},
      );
    } on MissingPluginException {
      return null;
    } on FlutterError {
      return null;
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
    } on FlutterError {
      // Ignore when ServicesBinding is not initialized in pure Dart unit tests.
    }
  }

  static Future<void> setAppearance(String mode) async {
    try {
      await _channel.invokeMethod<bool>(
        'setAppearance',
        <String, dynamic>{'mode': mode},
      );
    } on MissingPluginException {
      // Ignore in headless tests.
    } on FlutterError {
      // Ignore when ServicesBinding is not initialized.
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
    } on FlutterError {
      // Ignore when ServicesBinding is not initialized in pure Dart unit tests.
    }
  }
}
