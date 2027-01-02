part of 'settings_dialog.dart';

class _DataDiagnosticsCard extends StatefulWidget {
  const _DataDiagnosticsCard({required this.palette, this.client});

  final RuyiPalette palette;
  final RuyiApiClient? client;

  @override
  State<_DataDiagnosticsCard> createState() => _DataDiagnosticsCardState();
}

class _DataDiagnosticsCardState extends State<_DataDiagnosticsCard> {
  bool _busy = false;
  String? _status;
  bool _statusOk = true;
  String? _summary;
  String? _providerSummary;

  Future<void> _refreshStatus() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final injected = widget.client;
      if (injected == null && !sl.isRegistered<RuyiApiClientManager>()) {
        setState(() {
          _busy = false;
          _status = context.l10n.settingsdlgHostIsNotConfigured;
          _statusOk = false;
        });
        return;
      }
      final client = injected ?? sl<RuyiApiClientManager>().requireClient();
      final health = await client.health();
      Map<String, dynamic> blobs = const {};
      Map<String, dynamic> summary = const {};
      try {
        blobs = await client.requestJson('GET', '/blobs');
      } catch (e, st) {
        AppLogger.warn(
          'settings.health',
          '/blobs unavailable',
          error: e,
          stackTrace: st,
        );
      }
      try {
        summary = await client.requestJson('GET', '/sessions/summary');
      } catch (e, st) {
        AppLogger.warn(
          'settings.health',
          '/sessions/summary unavailable',
          error: e,
          stackTrace: st,
        );
      }
      Map<String, dynamic>? providerHealth;
      try {
        providerHealth = await client.providersHealth();
      } catch (e, st) {
        AppLogger.warn(
          'settings.health',
          '/providers/health unavailable',
          error: e,
          stackTrace: st,
        );
      }
      if (!mounted) return;
      final blobList = blobs['blobs'];
      final summaries = summary['summaries'];
      final sessionsCount = summaries is List ? summaries.length : 0;
      final blobCount = blobList is List ? blobList.length : 0;
      final kernelOk = health['kernelAvailable'] == true;
      final capsRaw = health['capabilities'];
      final capParts = <String>[];
      if (capsRaw is Map) {
        bool capOn(String key) {
          final entry = capsRaw[key];
          return entry is Map && entry['available'] == true;
        }

        capParts.addAll([
          '${capsRaw['platform'] ?? '?'}',
          'sandbox ${capOn('sandbox') ? 'on' : 'off'}',
          'pty ${capOn('pty') ? 'on' : 'off'}',
          'browser ${capOn('browser') ? 'on' : 'off'}',
          'computer-use ${capOn('computerUse') ? 'on' : 'off'}',
        ]);
      }
      final capSuffix = capParts.isEmpty ? '' : ' · ${capParts.join(' · ')}';
      final providerSummary = providerHealth == null
          ? null
          : _formatProviderHealthSummary(context, providerHealth);
      setState(() {
        _busy = false;
        _statusOk = true;
        _summary = context.l10n.settingsHealthSummary(
          '${health['version'] ?? '?'}',
          kernelOk
              ? context.l10n.settingsKernelOk
              : context.l10n.settingsKernelMissing,
          '$sessionsCount',
          '$blobCount',
          capSuffix,
        );
        _providerSummary = providerSummary;
        _status = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusOk = false;
        _status = e.toString();
      });
    }
  }

  Future<void> _gcBlobs() async {
    if (_busy || !sl.isRegistered<RuyiApiClientManager>()) return;
    final ok = await showRuyiConfirmDialog(
      context,
      title: context.l10n.clearUnusedBlobs,
      message: context.l10n.settingsdlgUnusedCacheFilesUnderRuyi,
      confirmLabel: context.l10n.clearUnusedBlobs,
      danger: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final res = await sl<RuyiApiClientManager>().requireClient().requestJson(
        'POST',
        '/blobs/gc',
        body: <String, dynamic>{'dryRun': false},
      );
      if (!mounted) return;
      final deleted = res['deleted'];
      final count = deleted is List ? deleted.length : 0;
      setState(() {
        _busy = false;
        _statusOk = true;
        _status = context.l10n.settingsdlgDeletedUnusedCacheFiles(
          (count).toString(),
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusOk = false;
        _status = e.toString();
      });
    }
  }

  Future<void> _copyDiagnostics() async {
    final version = await MacosBridge.getAppVersion();
    String healthLine = '';
    if (sl.isRegistered<RuyiApiClientManager>()) {
      try {
        final health = await sl<RuyiApiClientManager>()
            .requireClient()
            .health();
        healthLine = 'health=$health';
      } catch (e) {
        healthLine = 'healthError=$e';
      }
    }
    final text = <String>[
      'Ruyi desktop diagnostics',
      'version=${version['version'] ?? '?'} (${version['build'] ?? '?'})',
      'settings=${SettingsLocalDataSourceDiagnostics.path}',
      healthLine,
      if (_providerSummary != null) 'providers=$_providerSummary',
      if (_summary != null) 'summary=$_summary',
    ].join('\n');
    final sections = <String>[text];
    if (sl.isRegistered<HostDaemonManager>()) {
      final daemonDiag = sl<HostDaemonManager>().getDiagnostics();
      final tail = daemonDiag['logTail'];
      if (tail is List && tail.isNotEmpty) {
        final hostLines = tail
            .map(
              (e) => AppLogger.redactSecrets(
                HostDaemonManager.redactLogLine('$e'),
              ),
            )
            .join('\n');
        sections.add('--- ruyi-host log tail ---\n$hostLines');
      }
    }
    final appLogs = AppLogger.dump(maxLines: 80);
    if (appLogs.isNotEmpty) {
      sections.add('--- desktop app logs (last 80) ---\n$appLogs');
    }
    final payload = AppLogger.redactSecrets(sections.join('\n\n'));
    await Clipboard.setData(ClipboardData(text: payload));
    if (!mounted) return;
    RuyiToast.show(
      context,
      context.l10n.settingsdlgDiagnosticsCopiedNoSecretsIncluded,
      kind: RuyiToastKind.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final l10n = context.l10n;
    return _SettingsCard(
      palette: palette,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.dataManagement,
                style: RuyiTextStyles.body.copyWith(
                  fontWeight: FontWeight.w500,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _summary ?? '~/.ruyi',
                style: RuyiTextStyles.caption.copyWith(
                  color: palette.textMuted,
                ),
              ),
              if (_providerSummary != null) ...[
                const SizedBox(height: 4),
                Text(
                  _providerSummary!,
                  key: const ValueKey('provider-health-summary'),
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textMuted,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton(
                    onPressed: _busy ? null : _refreshStatus,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                    ),
                    child: Text(
                      context.l10n.settingsdlgRunHealthCheck,
                      style: RuyiTextStyles.label,
                    ),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : _gcBlobs,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                    ),
                    child: Text(
                      l10n.clearUnusedBlobs,
                      style: RuyiTextStyles.label,
                    ),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : _copyDiagnostics,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                    ),
                    child: Text(
                      context.l10n.settingsdlgCopyDiagnostics,
                      style: RuyiTextStyles.label,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_status != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Text(
              _status!,
              style: RuyiTextStyles.caption.copyWith(
                color: _statusOk ? palette.success : palette.error,
              ),
            ),
          ),
      ],
    );
  }
}

class SettingsLocalDataSourceDiagnostics {
  static String get path => trPathDefault();
  static String trPathDefault() {
    final home = Platform.environment['HOME'] ?? '';
    final ruyiHome = Platform.environment['RUYI_HOME'];
    return (ruyiHome != null && ruyiHome.trim().isNotEmpty)
        ? '$ruyiHome/desktop_settings.json'
        : '$home/.ruyi/desktop_settings.json';
  }
}

String _formatProviderHealthSummary(
  BuildContext context,
  Map<String, dynamic> raw,
) {
  final routing = raw['routing'];
  final healthRaw = raw['health'];
  final entries = healthRaw is List
      ? healthRaw.whereType<Map<Object?, Object?>>().toList(growable: false)
      : const <Map<Object?, Object?>>[];
  final routingParts = <String>[];
  if (routing is Map) {
    final retries = routing['maxRetries'] ?? 0;
    final threshold = routing['circuitThreshold'] ?? 0;
    final cooldown = routing['circuitCooldownSec'] ?? 0;
    final fallbacks = routing['fallbacks'];
    routingParts.add('retries $retries');
    routingParts.add('circuit $threshold/${cooldown}s');
    if (fallbacks is Map && fallbacks.isNotEmpty) {
      routingParts.add('fallbacks ${fallbacks.length}');
    }
  }
  final degraded = entries
      .where((e) => '${e['state'] ?? ''}' != 'closed')
      .toList();
  final detail = <String>[];
  final shown = degraded.isNotEmpty ? degraded : entries;
  for (final entry in shown.take(3)) {
    final ref = '${entry['modelRef'] ?? '?'}';
    final state = '${entry['state'] ?? '?'}';
    final failures = entry['totalFailures'] ?? 0;
    final successes = entry['totalSuccesses'] ?? 0;
    final code = '${entry['lastErrorCode'] ?? ''}'.trim();
    detail.add(
      '$ref $state ($failures failed / $successes ok${code.isEmpty ? '' : ', $code'})',
    );
  }
  if (shown.length > 3) detail.add('+${shown.length - 3} more');
  final healthPart = entries.isEmpty
      ? context.l10n.settingsdlgNoFailuresRecorded
      : degraded.isEmpty
      ? context.l10n.settingsdlgAllTrackedHealthy((entries.length).toString())
      : context.l10n.settingsdlgDegraded(
          (degraded.length).toString(),
          (entries.length).toString(),
        );
  final labels = <String>[
    context.l10n.settingsdlgProviders,
    healthPart,
    if (detail.isNotEmpty) detail.join('; '),
    if (routingParts.isNotEmpty) routingParts.join(' · '),
  ];
  return labels.join(' · ');
}
