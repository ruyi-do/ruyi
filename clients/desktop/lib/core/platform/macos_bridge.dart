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

  static void setNotificationClickHandler(void Function(String sessionId)? handler) {
    if (handler == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'notificationClicked') {
        final args = call.arguments;
        if (args is Map) {
          final sid = '${args['sessionId'] ?? ''}'.trim();
          if (sid.isNotEmpty) {
            handler(sid);
          }
        }
      }
    });
  }

  static Future<void> postNotification({
    required String title,
    required String body,
    String? sessionId,
  }) async {
    try {
      await _channel.invokeMethod<bool>(
        'postNotification',
        <String, dynamic>{
          'title': title,
          'body': body,
          if (sessionId != null && sessionId.isNotEmpty) 'sessionId': sessionId,
        },
      );
    } on MissingPluginException {
      // Ignore in headless tests.
    } on FlutterError {
      // Ignore when ServicesBinding is not initialized in pure Dart unit tests.
    }
  }

  static Future<Map<String, String>> getAppVersion() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getAppVersion');
      if (raw == null) return const <String, String>{};
      return <String, String>{
        'version': '${raw['version'] ?? ''}',
        'build': '${raw['build'] ?? ''}',
        'bundlePath': '${raw['bundlePath'] ?? ''}',
      };
    } on MissingPluginException {
      return const <String, String>{};
    } on FlutterError {
      return const <String, String>{};
    }
  }

  static Future<bool> openUrl(String url) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'openUrl',
        <String, dynamic>{'url': url},
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on FlutterError {
      return false;
    }
  }

  /// Launches the macOS DMG updater helper and terminates the app when ready.
  /// Returns `'started'` on success, or a short error code string otherwise.
  static Future<String> installUpdate({
    required String dmgPath,
    required String targetAppPath,
  }) async {
    try {
      final res = await _channel.invokeMethod<String>(
        'installUpdate',
        <String, dynamic>{
          'dmgPath': dmgPath,
          'targetAppPath': targetAppPath,
        },
      );
      return res ?? 'failed';
    } on MissingPluginException {
      return 'unsupported';
    } on FlutterError {
      return 'unsupported';
    }
  }
}
