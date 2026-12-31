import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

class MacosBridge {
  static const MethodChannel _channel = MethodChannel('run.oldbird.ruyi/native');
  static final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();
  static void Function(String sessionId)? _notificationHandler;
  static bool _handlerInstalled = false;

  /// Native events forwarded from macOS: `urlOpened`, `quickAction`, `globalHotkey`.
  static Stream<Map<String, dynamic>> get nativeEvents => _events.stream;

  static void _ensureHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      final raw = call.arguments;
      final args = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{};
      if (call.method == 'notificationClicked') {
        final sid = '${args['sessionId'] ?? ''}'.trim();
        if (sid.isNotEmpty) _notificationHandler?.call(sid);
        return null;
      }
      if (call.method == 'urlOpened' ||
          call.method == 'quickAction' ||
          call.method == 'globalHotkey' ||
          call.method == 'fileDropped') {
        _events.add(<String, dynamic>{'method': call.method, ...args});
      }
      return null;
    });
  }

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
    _notificationHandler = handler;
    _ensureHandler();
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

  /// Opens [path] in VS Code / Cursor when available, falling back to the
  /// default macOS editor via `open -t` (or Finder for directories).
  static Future<bool> openInEditor(
    String path, {
    int? line,
    String editor = 'auto',
  }) async {
    if (path.trim().isEmpty) return false;
    final candidates = switch (editor) {
      'vscode' || 'code' => const <String>['code'],
      'cursor' => const <String>['cursor'],
      _ => const <String>['code', 'cursor'],
    };
    for (final cli in candidates) {
      try {
        final args = line != null && line > 0 ? <String>['-g', '$path:$line'] : <String>[path];
        final res = await Process.run(cli, args);
        if (res.exitCode == 0) return true;
      } catch (_) {
        // Editor CLI not installed; try the next candidate.
      }
    }
    try {
      final args = line != null && line > 0 ? <String>['-t', path] : <String>[path];
      final res = await Process.run('open', args);
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openExternalUrl(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return false;
    try {
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (launched) return true;
    } catch (_) {
      // Fall through to native channel / open command.
    }
    try {
      final ok = await _channel.invokeMethod<bool>(
        'openUrl',
        <String, dynamic>{'url': url},
      );
      if (ok == true) return true;
    } on MissingPluginException {
      // Native channel unavailable (headless/tests).
    } on FlutterError {
      // Binding not initialized.
    } on PlatformException {
      // Method channel error; fall through.
    }
    try {
      final res = await Process.run('open', <String>[url]);
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  static Future<void> flashDock() async {
    try {
      await _channel.invokeMethod<bool>('flashDock');
    } on MissingPluginException {
      // Native channel unavailable (headless/tests).
    } on FlutterError {
      // Binding not initialized.
    } on PlatformException {
      // Method channel error; fall through.
    }
  }

  static Future<Map<String, String>> getSystemDiagnostics() async {
    String osVersion = '';
    try {
      final res = await Process.run('/usr/bin/sw_vers', const <String>['-productVersion']);
      osVersion = '${res.stdout ?? ''}'.trim();
    } catch (_) {
      // Non-macOS or unavailable sw_vers; fall back to Platform.operatingSystemVersion.
    }
    final app = await getAppVersion();
    return <String, String>{
      ...app,
      'osVersion': osVersion,
      'platform': Platform.operatingSystemVersion,
    };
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

  /// Reads an image (screenshot / copied image) from the system pasteboard.
  /// Returns null when the pasteboard holds no image.
  static Future<Map<String, String>?> readClipboardImage() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('readClipboardImage');
      if (raw == null) return null;
      return <String, String>{
        'mimeType': '${raw['mimeType'] ?? 'image/png'}',
        'dataBase64': '${raw['dataBase64'] ?? ''}',
        'name': '${raw['name'] ?? 'clipboard.png'}',
      };
    } on MissingPluginException {
      return null;
    } on FlutterError {
      return null;
    }
  }

  /// Reads a secret from macOS Keychain via the native channel.
  /// Returns null when unavailable (headless tests / non-macOS / missing item).
  static Future<String?> keychainGet({
    required String account,
    String service = 'run.oldbird.ruyi.auth',
  }) async {
    try {
      return await _channel.invokeMethod<String>(
        'keychainGet',
        <String, dynamic>{'service': service, 'account': account},
      );
    } on MissingPluginException {
      return null;
    } on FlutterError {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Stores a secret in macOS Keychain via the native channel.
  /// Returns false when unavailable (headless tests / non-macOS).
  static Future<bool> keychainSet({
    required String account,
    required String value,
    String service = 'run.oldbird.ruyi.auth',
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'keychainSet',
        <String, dynamic>{
          'service': service,
          'account': account,
          'value': value,
        },
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on FlutterError {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Deletes a secret from macOS Keychain via the native channel.
  static Future<bool> keychainDelete({
    required String account,
    String service = 'run.oldbird.ruyi.auth',
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'keychainDelete',
        <String, dynamic>{'service': service, 'account': account},
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on FlutterError {
      return false;
    } on PlatformException {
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
