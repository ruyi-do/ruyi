import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../network/ruyi_api_client.dart';

class DaemonEndpoint {
  const DaemonEndpoint({
    required this.baseUrl,
    this.token,
    required this.managed,
    this.hostBinary,
    this.kernelBinary,
  });

  final String baseUrl;
  final String? token;
  final bool managed;
  final String? hostBinary;
  final String? kernelBinary;
}

class ResolvedBinaries {
  const ResolvedBinaries({this.hostBinary, this.kernelBinary});

  final String? hostBinary;
  final String? kernelBinary;
}

/// Manages local ruyi-host + ruyi_kernel lifecycle or attaches to an existing host.
class HostDaemonManager {
  HostDaemonManager({this.onLog});

  final void Function(String line)? onLog;
  Process? _process;
  DaemonEndpoint? _endpoint;
  final List<String> _logs = <String>[];
  final StreamController<int> _exitController =
      StreamController<int>.broadcast();
  static const int _maxLogs = 250;

  DaemonEndpoint? get endpoint => _endpoint;
  int? get processId => _process?.pid;
  List<String> get logs => List<String>.unmodifiable(_logs);

  static final RegExp _tokenArgRe = RegExp(r'--token\s+[0-9a-fA-F]+');
  static final RegExp _bearerRe = RegExp(r'Bearer\s+[A-Za-z0-9._\-]+');
  static final RegExp _kvSecretRe = RegExp(
    r'(token|api[_-]?key|secret)\s*[=:]\s*\S+',
    caseSensitive: false,
  );

  static String redactLogLine(String line) {
    return line
        .replaceAll(_tokenArgRe, '--token ***')
        .replaceAll(_bearerRe, 'Bearer ***')
        .replaceAll(_kvSecretRe, '***');
  }

  /// Sanitized diagnostics snapshot safe to copy or share (never includes tokens).
  Map<String, Object?> getDiagnostics() {
    final ep = _endpoint;
    final tail = _logs.length > 50 ? _logs.sublist(_logs.length - 50) : _logs;
    return <String, Object?>{
      'generatedAt': DateTime.now().toIso8601String(),
      'connected': ep != null,
      'managed': ep?.managed ?? false,
      'baseUrl': ep?.baseUrl,
      'hostBinary': ep?.hostBinary,
      'kernelBinary': ep?.kernelBinary,
      'processRunning': _process != null,
      'logTail': tail.map(redactLogLine).toList(growable: false),
    };
  }

  /// Fires with the process exit code when a managed ruyi-host exits unexpectedly.
  Stream<int> get unexpectedExits => _exitController.stream;

  void _appendLog(String line) {
    _logs.add(line);
    if (_logs.length > _maxLogs) {
      _logs.removeRange(0, _logs.length - _maxLogs);
    }
    onLog?.call(line);
  }

  static String generateToken() {
    final rng = Random.secure();
    final bytes = List<int>.generate(24, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static bool _isExecutable(String candidate) {
    if (candidate.isEmpty) return false;
    final file = File(candidate);
    if (!file.existsSync()) return false;
    final mode = file.statSync().mode;
    return (mode & 0x49) != 0; // any execute bit
  }

  /// Resolves ruyi-host and ruyi_kernel from env vars, .app Resources, repo .probe-out, or PATH.
  static ResolvedBinaries resolveBinaries({
    Map<String, String>? env,
    String? executablePath,
    String? workingDirectory,
    String? workspaceRoot,
  }) {
    final environment = env ?? Platform.environment;
    final execDir = p.dirname(
      p.normalize(executablePath ?? Platform.resolvedExecutable),
    );
    final cwd = p.normalize(workingDirectory ?? Directory.current.path);

    String? findBin(String envKey, String name) {
      final explicit = environment[envKey]?.trim();
      if (explicit != null && _isExecutable(explicit)) return explicit;

      final candidates = <String>[
        // macOS .app bundle: Contents/MacOS/Ruyi -> Contents/Resources/bin/<name>
        p.normalize(p.join(execDir, '..', 'Resources', 'bin', name)),
        p.join(execDir, name),
      ];

      final starts = <String>[
        if (workspaceRoot != null &&
            workspaceRoot.isNotEmpty &&
            workspaceRoot != '/')
          p.normalize(workspaceRoot),
        cwd,
        execDir,
      ];

      // Walk up from workspaceRoot, cwd, and executable to locate repo .probe-out/
      // (macOS .app bundles under build/macos/Build/Products/... can be 10+ levels deep).
      for (final start in starts) {
        if (start.isEmpty || start == '/') continue;
        var dir = Directory(start).absolute;
        for (var i = 0; i < 32; i++) {
          candidates.add(p.join(dir.path, '.probe-out', name));
          candidates.add(p.join(dir.path, 'bin', name));
          final parent = dir.parent;
          if (parent.path == dir.path) break;
          dir = parent;
        }
      }

      for (final c in candidates) {
        if (_isExecutable(c)) return c;
      }

      final pathVar = environment['PATH'] ?? '';
      final searchDirs = <String>[
        for (final dir in pathVar.split(Platform.isWindows ? ';' : ':'))
          if (dir.isNotEmpty) dir,
        if (Platform.isMacOS) ...[
          '/opt/homebrew/bin',
          '/usr/local/bin',
          if ((environment['HOME'] ?? '').isNotEmpty)
            p.join(environment['HOME']!, '.local', 'bin'),
        ],
      ];
      for (final dir in searchDirs) {
        final c = p.join(dir, name);
        if (_isExecutable(c)) return c;
      }
      return null;
    }

    return ResolvedBinaries(
      hostBinary: findBin('RUYI_HOST_BIN', 'ruyi-host'),
      kernelBinary: findBin('RUYI_KERNEL_BIN', 'ruyi_kernel'),
    );
  }

  /// Connects to an externally running ruyi-host instance.
  Future<DaemonEndpoint> attachExternal({
    required String baseUrl,
    String? token,
  }) async {
    await stop();
    final normalized = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final client = RuyiApiClient(baseUrl: normalized, clientToken: token);
    try {
      await client.health();
    } finally {
      client.close();
    }
    final ep = DaemonEndpoint(
      baseUrl: normalized,
      token: token,
      managed: false,
    );
    _endpoint = ep;
    _appendLog('[desktop] attached to external host $normalized');
    return ep;
  }

  /// Spawns a local ruyi-host supervised via --watch-parent-stdin on an ephemeral loopback port.
  Future<DaemonEndpoint> startManaged({
    String? workspaceRoot,
    String? hostBinary,
    String? kernelBinary,
    String? dbPath,
    String? blobRoot,
    String? snapRoot,
    Map<String, String>? environment,
  }) async {
    await stop();
    final resolved = resolveBinaries(workspaceRoot: workspaceRoot);
    final hostBin = hostBinary ?? resolved.hostBinary;
    if (hostBin == null || !_isExecutable(hostBin)) {
      throw StateError(
        'ruyi-host binary not found. Build it with `cd host-go && CGO_ENABLED=0 go build -o ../.probe-out/ruyi-host ./cmd/ruyi-host` or attach to an external host.',
      );
    }
    final kernelBin = kernelBinary ?? resolved.kernelBinary;
    final token = generateToken();
    final args = <String>[
      '--host',
      '127.0.0.1',
      '--port',
      '0',
      '--token',
      token,
      '--watch-parent-stdin',
      if (dbPath != null && dbPath.isNotEmpty) ...['--db', dbPath],
      if (blobRoot != null && blobRoot.isNotEmpty) ...['--blobs', blobRoot],
      if (snapRoot != null && snapRoot.isNotEmpty) ...['--snapshots', snapRoot],
      if (workspaceRoot != null && workspaceRoot.isNotEmpty) ...[
        '--workspace',
        workspaceRoot,
      ],
      if (kernelBin != null && kernelBin.isNotEmpty) ...['--kernel', kernelBin],
    ];

    _appendLog(
      '[desktop] starting $hostBin ${args.where((a) => a != token).join(' ')}',
    );
    final proc = await Process.start(hostBin, args, environment: environment);
    _process = proc;

    final addrCompleter = Completer<String>();
    final listenPattern = RegExp(r'listening at (http://127\.0\.0\.1:\d+)');

    proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((
      line,
    ) {
      _appendLog('[host] $line');
      final m = listenPattern.firstMatch(line);
      if (m != null && !addrCompleter.isCompleted) {
        addrCompleter.complete(m.group(1)!);
      }
    });
    proc.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((
      line,
    ) {
      _appendLog('[host:err] $line');
    });
    unawaited(
      proc.exitCode.then((code) {
        _appendLog('[desktop] ruyi-host exited with code $code');
        if (!addrCompleter.isCompleted) {
          final tail = _logs.length > 3
              ? _logs.sublist(_logs.length - 3)
              : _logs;
          final detail = tail.isEmpty
              ? ''
              : '\n${tail.map(redactLogLine).join('\n')}';
          if (Platform.isMacOS && code == 137) {
            addrCompleter.completeError(
              StateError(
                'macOS terminated embedded ruyi-host (SIGKILL / code 137). '
                'Reinstall Ruyi.app from the official signed Release DMG and check the host log.$detail',
              ),
            );
          } else {
            addrCompleter.completeError(
              StateError('ruyi-host exited early (code $code).$detail'),
            );
          }
        }
        if (identical(_process, proc)) {
          _process = null;
          _endpoint = null;
          if (!_exitController.isClosed) {
            _exitController.add(code);
          }
        }
      }),
    );

    final String baseUrl;
    try {
      baseUrl = await addrCompleter.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () => throw TimeoutException(
          'Timed out waiting for ruyi-host listen banner',
        ),
      );
      final probe = RuyiApiClient(baseUrl: baseUrl, clientToken: token);
      try {
        await probe.health();
      } finally {
        probe.close();
      }
    } catch (_) {
      await stop();
      rethrow;
    }

    final ep = DaemonEndpoint(
      baseUrl: baseUrl,
      token: token,
      managed: true,
      hostBinary: hostBin,
      kernelBinary: kernelBin,
    );
    _endpoint = ep;
    return ep;
  }

  Future<void> stop() async {
    final proc = _process;
    _process = null;
    _endpoint = null;
    if (proc == null) return;

    try {
      await proc.stdin.close();
    } catch (_) {
      // Process may have already exited before shutdown.
    }
    proc.kill(ProcessSignal.sigterm);
    try {
      await proc.exitCode.timeout(const Duration(seconds: 3));
    } on TimeoutException {
      proc.kill(ProcessSignal.sigkill);
    }
  }
}
