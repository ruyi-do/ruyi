import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../core/widgets/ruyi_dialog_controls.dart';

const List<String> kHookToolNames = <String>[
  'write',
  'edit',
  'patch',
  'shell',
  'read',
  'list_dir',
  'glob',
  'grep',
  'skill',
];

const List<String> kHookEventNames = <String>[
  'preTool',
  'postTool',
  'userPromptSubmit',
  'stop',
  'preLLM',
  'postLLM',
];

bool hookEventUsesTools(String event) =>
    event == 'preTool' || event == 'postTool';

class HookConfigEntry {
  const HookConfigEntry({
    required this.event,
    this.tools = const <String>[],
    required this.command,
    this.priority = 0,
  });

  final String event;
  final List<String> tools;
  final String command;
  final int priority;

  factory HookConfigEntry.fromJson(Map<String, dynamic> json) {
    final rawTools = json['tools'];
    return HookConfigEntry(
      event: json['event'] is String ? json['event'] as String : 'preTool',
      tools: rawTools is List
          ? rawTools.map((e) => e.toString()).toList(growable: false)
          : const <String>[],
      command: json['command'] is String ? json['command'] as String : '',
      priority: json['priority'] is num ? (json['priority'] as num).toInt() : 0,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'event': event,
    if (tools.isNotEmpty) 'tools': tools,
    'command': command,
    'priority': priority,
  };

  HookConfigEntry copyWith({
    String? event,
    List<String>? tools,
    String? command,
    int? priority,
  }) {
    return HookConfigEntry(
      event: event ?? this.event,
      tools: tools ?? this.tools,
      command: command ?? this.command,
      priority: priority ?? this.priority,
    );
  }
}

class ExtensionHookEntry {
  const ExtensionHookEntry({
    required this.id,
    required this.name,
    required this.kind,
    required this.enabled,
    this.editable = true,
    this.event = '',
    this.tools = const <String>[],
    this.command = '',
  });

  final String id;
  final String name;
  final String kind;
  final bool enabled;
  final bool editable;
  final String event;
  final List<String> tools;
  final String command;

  factory ExtensionHookEntry.fromJson(Map<String, dynamic> json) {
    final rawTools = json['tools'];
    return ExtensionHookEntry(
      id: json['id'] is String ? json['id'] as String : '',
      name: json['name'] is String ? json['name'] as String : '',
      kind: json['kind'] is String ? json['kind'] as String : '',
      enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
      editable: json['editable'] is bool ? json['editable'] as bool : true,
      event: json['event'] is String ? json['event'] as String : '',
      tools: rawTools is List
          ? rawTools.map((e) => e.toString()).toList(growable: false)
          : const <String>[],
      command: json['command'] is String ? json['command'] as String : '',
    );
  }

  ExtensionHookEntry copyWith({bool? enabled}) {
    return ExtensionHookEntry(
      id: id,
      name: name,
      kind: kind,
      enabled: enabled ?? this.enabled,
      editable: editable,
      event: event,
      tools: tools,
      command: command,
    );
  }
}

class HookRuntimeCounters {
  const HookRuntimeCounters({
    this.total = 0,
    this.ok = 0,
    this.nonZero = 0,
    this.errors = 0,
    this.timeouts = 0,
    this.totalDurationMs = 0,
    this.lastDurationMs = 0,
    this.lastRunAtUnixMs = 0,
    this.lastExitCode = 0,
    this.lastError = '',
    this.lastFailedEvent = '',
    this.lastFailedAtUnixMs = 0,
  });

  final int total;
  final int ok;
  final int nonZero;
  final int errors;
  final int timeouts;
  final int totalDurationMs;
  final int lastDurationMs;
  final int lastRunAtUnixMs;
  final int lastExitCode;
  final String lastError;
  final String lastFailedEvent;
  final int lastFailedAtUnixMs;

  int get issues => nonZero + errors;

  factory HookRuntimeCounters.fromJson(Map<String, dynamic> json) {
    int intValue(Object? value) => value is num ? value.toInt() : 0;
    return HookRuntimeCounters(
      total: intValue(json['total']),
      ok: intValue(json['ok']),
      nonZero: intValue(json['nonZero']),
      errors: intValue(json['errors']),
      timeouts: intValue(json['timeouts']),
      totalDurationMs: intValue(json['totalDurationMs']),
      lastDurationMs: intValue(json['lastDurationMs']),
      lastRunAtUnixMs: intValue(json['lastRunAtUnixMs']),
      lastExitCode: intValue(json['lastExitCode']),
      lastError: '${json['lastError'] ?? ''}',
      lastFailedEvent: '${json['lastFailedEvent'] ?? ''}',
      lastFailedAtUnixMs: intValue(json['lastFailedAtUnixMs']),
    );
  }
}

class HookRuntimeSnapshot {
  const HookRuntimeSnapshot({
    required this.sinceUnixMs,
    required this.totals,
    this.byEvent = const <String, HookRuntimeCounters>{},
  });

  final int sinceUnixMs;
  final HookRuntimeCounters totals;
  final Map<String, HookRuntimeCounters> byEvent;

  factory HookRuntimeSnapshot.fromJson(Map<String, dynamic> json) {
    final rawByEvent = json['byEvent'];
    final byEvent = <String, HookRuntimeCounters>{};
    if (rawByEvent is Map) {
      for (final entry in rawByEvent.entries) {
        if (entry.value is Map) {
          byEvent[entry.key.toString()] = HookRuntimeCounters.fromJson(
            (entry.value as Map).map((k, v) => MapEntry(k.toString(), v)),
          );
        }
      }
    }
    return HookRuntimeSnapshot(
      sinceUnixMs: json['sinceUnixMs'] is num
          ? (json['sinceUnixMs'] as num).toInt()
          : 0,
      totals: HookRuntimeCounters.fromJson(json),
      byEvent: byEvent,
    );
  }
}

class HooksSettingsPane extends StatefulWidget {
  const HooksSettingsPane({
    super.key,
    this.client,
    this.onOpenExtensions,
  });

  final RuyiApiClient? client;
  final VoidCallback? onOpenExtensions;

  @override
  State<HooksSettingsPane> createState() => _HooksSettingsPaneState();
}

class _HooksSettingsPaneState extends State<HooksSettingsPane> {
  List<HookConfigEntry> _hooks = const <HookConfigEntry>[];
  List<ExtensionHookEntry> _extensionHooks = const <ExtensionHookEntry>[];
  HookRuntimeSnapshot? _runtime;
  bool _loading = true;
  bool _saving = false;
  String? _togglingExtensionId;
  String? _error;

  RuyiApiClient? _currentClient() {
    if (widget.client != null) return widget.client;
    if (!sl.isRegistered<RuyiApiClientManager>()) return null;
    return sl<RuyiApiClientManager>().current;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final client = _currentClient();
    if (client == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = null;
        _hooks = const <HookConfigEntry>[];
        _extensionHooks = const <ExtensionHookEntry>[];
        _runtime = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await client.requestJson('GET', '/hooks');
      final raw = res['hooks'];
      final entries = raw is List
          ? raw
                .whereType<Map<Object?, Object?>>()
                .map(
                  (e) => HookConfigEntry.fromJson(
                    e.map((k, v) => MapEntry(k.toString(), v)),
                  ),
                )
                .toList(growable: false)
          : const <HookConfigEntry>[];
      final rawRuntime = res['runtime'];
      final runtime = rawRuntime is Map
          ? HookRuntimeSnapshot.fromJson(
              rawRuntime.map((k, v) => MapEntry(k.toString(), v)),
            )
          : null;
      var extensionHooks = const <ExtensionHookEntry>[];
      try {
        final extRes = await client.requestJson('GET', '/extensions');
        final rawExt = extRes['extensions'];
        if (rawExt is List) {
          extensionHooks = rawExt
              .whereType<Map<Object?, Object?>>()
              .map(
                (e) => ExtensionHookEntry.fromJson(
                  e.map((k, v) => MapEntry(k.toString(), v)),
                ),
              )
              .where((e) => e.kind == 'hook' && e.id.isNotEmpty)
              .toList(growable: false);
        }
      } catch (_) {
        extensionHooks = const <ExtensionHookEntry>[];
      }
      if (!mounted) return;
      setState(() {
        _hooks = entries;
        _extensionHooks = extensionHooks;
        _runtime = runtime;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<bool> _save(List<HookConfigEntry> next) async {
    final client = _currentClient();
    if (client == null || _saving) return false;
    setState(() => _saving = true);
    try {
      await client.requestJson(
        'PUT',
        '/hooks',
        body: <String, dynamic>{
          'hooks': [for (final entry in next) entry.toJson()],
        },
      );
      if (!mounted) return false;
      setState(() => _hooks = next);
      RuyiToast.show(
        context,
        context.l10n.hooksHookSaved,
        kind: RuyiToastKind.success,
      );
      return true;
    } catch (e) {
      if (mounted) {
        RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
      }
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleExtensionHook(
    ExtensionHookEntry entry,
    bool enabled,
  ) async {
    final client = _currentClient();
    if (client == null || _togglingExtensionId != null) return;
    setState(() => _togglingExtensionId = entry.id);
    try {
      await client.requestJson(
        'POST',
        '/extensions/${Uri.encodeComponent(entry.id)}/enabled',
        body: <String, dynamic>{'enabled': enabled},
      );
      if (!mounted) return;
      setState(() {
        _extensionHooks = [
          for (final item in _extensionHooks)
            if (item.id == entry.id) item.copyWith(enabled: enabled) else item,
        ];
      });
      RuyiToast.show(
        context,
        context.l10n.hooksExtensionHookUpdated,
        kind: RuyiToastKind.success,
      );
    } catch (e) {
      if (mounted) {
        RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
      }
    } finally {
      if (mounted) setState(() => _togglingExtensionId = null);
    }
  }

  Future<void> _editHook({HookConfigEntry? existing, int? index}) async {
    final result = await showDialog<HookConfigEntry>(
      context: context,
      builder: (_) => _HookEditorDialog(existing: existing),
    );
    if (result == null || !mounted) return;
    final next = List<HookConfigEntry>.of(_hooks);
    if (index == null) {
      next.add(result);
    } else {
      next[index] = result;
    }
    await _save(next);
  }

  Future<void> _deleteHook(int index) async {
    final ok = await showRuyiConfirmDialog(
      context,
      title: context.l10n.hooksDeleteHook,
      message: context.l10n.hooksThisRemovesTheHookFrom,
      confirmLabel: context.l10n.deleteAction,
      danger: true,
    );
    if (!ok || !mounted) return;
    final next = List<HookConfigEntry>.of(_hooks)..removeAt(index);
    await _save(next);
  }

  Widget _buildRuntimeEmptyHint(
    BuildContext context,
    RuyiPalette palette,
  ) {
    final text = context.l10n.hooksRuntimeStatisticsWillAppearHere;
    return Tooltip(
      message: text,
      child: Container(
        key: const ValueKey('hook-runtime-empty-hint'),
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: palette.bgSubtle,
          borderRadius: BorderRadius.circular(RuyiRadius.md),
          border: Border.all(color: palette.borderHairline),
        ),
        child: Row(
          children: [
            HugeIcon(
              icon: RuyiIcons.info,
              size: 14,
              color: palette.textMuted,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: RuyiTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final client = _currentClient();
    if (client == null) {
      return RuyiSettingsCard(
        palette: palette,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.pluginsViewHostApiIsNotConnected,
                  style: RuyiTextStyles.body.copyWith(
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  context.l10n.hooksConnectToTheHostTo,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (_error != null) {
      return RuyiSettingsCard(
        palette: palette,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.hooksCouldNotLoadHooksJson,
                  style: RuyiTextStyles.body.copyWith(
                    fontWeight: FontWeight.w600,
                    color: palette.error,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _error!,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _load,
                  icon: HugeIcon(
                    icon: RuyiIcons.refresh,
                    size: 14,
                    color: palette.textPrimary,
                  ),
                  label: Text(
                    context.l10n.retry,
                    style: RuyiTextStyles.label,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }
    final runtimeTotal = _runtime?.totals.total ?? 0;
    final isEmpty =
        _hooks.isEmpty && _extensionHooks.isEmpty && runtimeTotal == 0;
    if (isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RuyiSettingsCard(
            key: const ValueKey('hooks_empty_state'),
            palette: palette,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
                child: Column(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: palette.accentSoft,
                        borderRadius: BorderRadius.circular(RuyiRadius.md),
                      ),
                      alignment: Alignment.center,
                      child: HugeIcon(
                        icon: RuyiIcons.shell,
                        size: 20,
                        color: palette.accent,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      context.l10n.hooksNoHooksConfigured,
                      textAlign: TextAlign.center,
                      style: RuyiTextStyles.bodySmall.copyWith(
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      context.l10n.hooksCreateAHookToIntercept,
                      textAlign: TextAlign.center,
                      style: RuyiTextStyles.caption.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        FilledButton(
                          key: const ValueKey('hooks_empty_new'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 28),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            backgroundColor: palette.accent,
                            foregroundColor: Theme.of(context).colorScheme.onPrimary,
                            textStyle: RuyiTextStyles.caption.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: RuyiRadius.radiusMd,
                            ),
                          ),
                          onPressed: _saving ? null : () => _editHook(),
                          child: Text(context.l10n.hooksNewHook),
                        ),
                        OutlinedButton(
                          key: const ValueKey('hooks_empty_browse_extensions'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 28),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            side: BorderSide(color: palette.borderHairline),
                            foregroundColor: palette.accent,
                            textStyle: RuyiTextStyles.caption.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: RuyiRadius.radiusMd,
                            ),
                          ),
                          onPressed: widget.onOpenExtensions,
                          child: Text(
                            context.l10n.hooksBrowseExtensions,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildRuntimeEmptyHint(context, palette),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                context.l10n.hooksShellCommandsRunBeforeOr,
                style: RuyiTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ),
            IconButton(
              tooltip: context.l10n.extReload,
              onPressed: _saving ? null : _load,
              icon: HugeIcon(
                icon: RuyiIcons.refresh,
                size: 16,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(width: 4),
            FilledButton.icon(
              onPressed: _saving ? null : () => _editHook(),
              icon: HugeIcon(
                icon: RuyiIcons.add,
                size: 15,
                color: Theme.of(context).colorScheme.onPrimary,
              ),
              label: Text(
                context.l10n.hooksNewHook,
                style: RuyiTextStyles.label,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (runtimeTotal > 0 && _runtime != null) ...[
          _HookRuntimeBanner(palette: palette, runtime: _runtime!),
          const SizedBox(height: 12),
        ] else ...[
          _buildRuntimeEmptyHint(context, palette),
          const SizedBox(height: 12),
        ],
        if (_hooks.isNotEmpty) ...[
          RuyiSettingsCard(
            palette: palette,
            children: [
              for (var i = 0; i < _hooks.length; i++)
                _HookRow(
                  palette: palette,
                  entry: _hooks[i],
                  busy: _saving,
                  onEdit: () => _editHook(existing: _hooks[i], index: i),
                  onDelete: () => _deleteHook(i),
                ),
            ],
          ),
        ],
        const SizedBox(height: 20),
        Text(
          context.l10n.hooksExtensionHooks,
          style: RuyiTextStyles.body.copyWith(
            fontWeight: FontWeight.w600,
            color: palette.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          context.l10n.hooksHookKindManifestsFromRuyi,
          style: RuyiTextStyles.caption.copyWith(color: palette.textSecondary),
        ),
        const SizedBox(height: 2),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('hooks_browse_extensions'),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 28),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: widget.onOpenExtensions,
            child: Text(
              context.l10n.hooksBrowseExtensions,
              style: RuyiTextStyles.caption.copyWith(
                color: palette.accent,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
        if (_extensionHooks.isNotEmpty) ...[
          const SizedBox(height: 6),
          RuyiSettingsCard(
            palette: palette,
            children: [
              for (final entry in _extensionHooks)
                _ExtensionHookRow(
                  palette: palette,
                  entry: entry,
                  busy: _togglingExtensionId != null,
                  onToggle: (value) => _toggleExtensionHook(entry, value),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _HookRuntimeBanner extends StatelessWidget {
  const _HookRuntimeBanner({required this.palette, required this.runtime});

  final RuyiPalette palette;
  final HookRuntimeSnapshot runtime;

  @override
  Widget build(BuildContext context) {
    final totals = runtime.totals;
    final hasIssues = totals.issues > 0;
    final summary = totals.total == 0
        ? context.l10n.hooksRuntimeStatisticsWillAppearHere
        : context.l10n.hooksRunsOkNonZeroErrors((totals.total).toString(), (totals.ok).toString(), (totals.nonZero).toString(), (totals.errors).toString());
    final events = runtime.byEvent.entries
        .where((entry) => entry.value.total > 0)
        .toList(growable: false)
      ..sort((a, b) => a.key.compareTo(b.key));
    return Container(
      key: const ValueKey('hook-runtime-summary'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: palette.bgSubtle,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        border: Border.all(color: palette.borderHairline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HugeIcon(
            icon: hasIssues ? RuyiIcons.info : RuyiIcons.verified,
            size: 15,
            color: totals.errors > 0
                ? palette.error
                : hasIssues
                    ? palette.warning
                    : palette.textMuted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.hooksRuntimeStatistics,
                  style: RuyiTextStyles.caption.copyWith(
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  summary,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
                if (events.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: [
                      for (final entry in events)
                        _RuntimeEventPill(
                          palette: palette,
                          event: entry.key,
                          counters: entry.value,
                        ),
                    ],
                  ),
                ],
                if (totals.lastError.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    context.l10n.hooksLastFailure(
                      totals.lastFailedEvent.isEmpty ? 'Hook' : totals.lastFailedEvent,
                      totals.lastError,
                    ),
                    key: const ValueKey('hook-runtime-last-error'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.caption.copyWith(
                      color: totals.errors > 0 ? palette.error : palette.warning,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  context.l10n.hooksInMemoryCountersSinceHost,
                  style: RuyiTextStyles.micro.copyWith(
                    color: palette.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RuntimeEventPill extends StatelessWidget {
  const _RuntimeEventPill({
    required this.palette,
    required this.event,
    required this.counters,
  });

  final RuyiPalette palette;
  final String event;
  final HookRuntimeCounters counters;

  @override
  Widget build(BuildContext context) {
    final issues = counters.issues;
    final color = counters.errors > 0
        ? palette.error
        : issues > 0
            ? palette.warning
            : palette.textSecondary;
    final label = issues == 0
        ? '$event ×${counters.total}'
        : context.l10n.hooksIssues((event).toString(), (counters.total).toString(), (issues).toString());
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(RuyiRadius.sm),
      ),
      child: Text(
        label,
        style: RuyiTextStyles.micro.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _HookRow extends StatelessWidget {
  const _HookRow({
    required this.palette,
    required this.entry,
    required this.busy,
    required this.onEdit,
    required this.onDelete,
  });

  final RuyiPalette palette;
  final HookConfigEntry entry;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final badgeColor = switch (entry.event) {
      'preTool' => palette.warning,
      'postTool' => palette.success,
      'userPromptSubmit' => palette.blue,
      _ => palette.textSecondary,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
            ),
            child: Text(
              entry.event,
              style: RuyiTextStyles.caption.copyWith(
                color: badgeColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    _MetaPill(palette: palette, label: 'P${entry.priority}'),
                    if (hookEventUsesTools(entry.event))
                      if (entry.tools.isEmpty)
                        _MetaPill(
                          palette: palette,
                          label: context.l10n.hooksAllTools,
                        )
                      else
                        for (final tool in entry.tools)
                          _MetaPill(palette: palette, label: tool),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  entry.command,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.mono.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: context.l10n.hooksEditHook,
            onPressed: busy ? null : onEdit,
            icon: HugeIcon(
              icon: RuyiIcons.edit,
              size: 15,
              color: palette.textSecondary,
            ),
          ),
          IconButton(
            tooltip: context.l10n.hooksDeleteHook2,
            onPressed: busy ? null : onDelete,
            icon: HugeIcon(
              icon: RuyiIcons.delete,
              size: 15,
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ExtensionHookRow extends StatelessWidget {
  const _ExtensionHookRow({
    required this.palette,
    required this.entry,
    required this.busy,
    required this.onToggle,
  });

  final RuyiPalette palette;
  final ExtensionHookEntry entry;
  final bool busy;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final badgeColor = switch (entry.event) {
      'preTool' => palette.warning,
      'postTool' => palette.success,
      'userPromptSubmit' => palette.blue,
      _ => palette.textSecondary,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
            ),
            child: Text(
              entry.event.isEmpty ? 'Hook' : entry.event,
              style: RuyiTextStyles.caption.copyWith(
                color: badgeColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        entry.name.isEmpty ? entry.id : entry.name,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.body.copyWith(
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    if (!entry.editable) ...[
                      const SizedBox(width: 6),
                      _MetaPill(
                        palette: palette,
                        label: context.l10n.hooksReadOnly,
                      ),
                    ],
                    const SizedBox(width: 4),
                    Switch(
                      key: ValueKey('ext-hook-switch-${entry.id}'),
                      value: entry.enabled,
                      onChanged: (!entry.editable || busy)
                          ? null
                          : (value) => onToggle(value),
                    ),
                  ],
                ),
                Text(
                  '${entry.id} · ${entry.enabled ? context.l10n.hooksEnabled : context.l10n.hooksDisabled}',
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
                if (hookEventUsesTools(entry.event)) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (entry.tools.isEmpty)
                        _MetaPill(
                          palette: palette,
                          label: context.l10n.hooksAllTools,
                        )
                      else
                        for (final tool in entry.tools)
                          _MetaPill(palette: palette, label: tool),
                    ],
                  ),
                ],
                const SizedBox(height: 6),
                Text(
                  entry.command,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.mono.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.palette, required this.label});

  final RuyiPalette palette;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: palette.bgSubtle,
        borderRadius: BorderRadius.circular(RuyiRadius.sm),
        border: Border.all(color: palette.borderHairline),
      ),
      child: Text(
        label,
        style: RuyiTextStyles.caption.copyWith(color: palette.textSecondary),
      ),
    );
  }
}

class _HookEditorDialog extends StatefulWidget {
  const _HookEditorDialog({this.existing});

  final HookConfigEntry? existing;

  @override
  State<_HookEditorDialog> createState() => _HookEditorDialogState();
}

class _HookEditorDialogState extends State<_HookEditorDialog> {
  late String _event = kHookEventNames.contains(widget.existing?.event)
      ? widget.existing!.event
      : 'preTool';
  late final Set<String> _tools = Set<String>.of(
    widget.existing?.tools ?? const [],
  );
  late final TextEditingController _priorityCtrl = TextEditingController(
    text: '${widget.existing?.priority ?? 0}',
  );
  late final TextEditingController _commandCtrl = TextEditingController(
    text: widget.existing?.command ?? '',
  );
  String? _commandError;

  @override
  void dispose() {
    _priorityCtrl.dispose();
    _commandCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AlertDialog(
      title: Text(
        widget.existing == null
            ? context.l10n.hooksNewHook
            : context.l10n.hooksEditHook,
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _event,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: context.l10n.extEvent,
                        isDense: true,
                      ),
                      items: [
                        DropdownMenuItem(
                          value: 'preTool',
                          child: Text(
                            context.l10n.extPretoolBeforeTool,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'postTool',
                          child: Text(
                            context.l10n.extPosttoolAfterTool,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'userPromptSubmit',
                          child: Text(
                            context.l10n.extUserpromptsubmitBeforePrompt,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'stop',
                          child: Text(
                            context.l10n.extStopAfterTurn,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'preLLM',
                          child: Text(
                            context.l10n.extPrellmBeforeModelCall,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'postLLM',
                          child: Text(
                            context.l10n.extPostllmAfterModelCall,
                          ),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _event = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 120,
                    child: TextField(
                      controller: _priorityCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        signed: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'-?\d*')),
                      ],
                      decoration: InputDecoration(
                        labelText: context.l10n.hooksPriority,
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              if (hookEventUsesTools(_event)) ...[
                const SizedBox(height: 12),
                Text(
                  _tools.isEmpty
                      ? context.l10n.hooksToolsAllToolsNoneSelected
                      : context.l10n.metricTools,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tool in kHookToolNames)
                      FilterChip(
                        label: Text(tool),
                        selected: _tools.contains(tool),
                        visualDensity: VisualDensity.compact,
                        onSelected: (selected) {
                          setState(() {
                            if (selected) {
                              _tools.add(tool);
                            } else {
                              _tools.remove(tool);
                            }
                          });
                        },
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _commandCtrl,
                minLines: 3,
                maxLines: 6,
                style: RuyiTextStyles.mono.copyWith(color: palette.textPrimary),
                decoration: InputDecoration(
                  labelText: context.l10n.extCommand,
                  hintText: 'gofmt -l . 2>/dev/null || true',
                  errorText: _commandError,
                  alignLabelWithHint: true,
                ),
                onChanged: (_) {
                  if (_commandError != null) {
                    setState(() => _commandError = null);
                  }
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            final command = _commandCtrl.text.trim();
            if (command.isEmpty) {
              setState(() {
                _commandError = context.l10n.hooksCommandMustNotBeEmpty;
              });
              return;
            }
            final priority = int.tryParse(_priorityCtrl.text.trim()) ?? 0;
            Navigator.of(context).pop(
              HookConfigEntry(
                event: _event,
                tools: hookEventUsesTools(_event)
                    ? kHookToolNames
                          .where(_tools.contains)
                          .toList(growable: false)
                    : const <String>[],
                command: command,
                priority: priority,
              ),
            );
          },
          child: Text(context.l10n.saveAction),
        ),
      ],
    );
  }
}
