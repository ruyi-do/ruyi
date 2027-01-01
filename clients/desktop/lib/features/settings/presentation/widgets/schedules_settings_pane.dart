import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../core/widgets/ruyi_dialog_controls.dart';

class ScheduleConfigEntry {
  const ScheduleConfigEntry({
    this.id = '',
    this.name = '',
    required this.prompt,
    this.workspaceRoot = '',
    required this.cron,
    this.timezone = '',
    this.enabled = true,
    this.createdAt = 0,
    this.lastRunAt,
    this.lastError = '',
    this.nextRunAt,
  });

  final String id;
  final String name;
  final String prompt;
  final String workspaceRoot;
  final String cron;
  final String timezone;
  final bool enabled;
  final int createdAt;
  final int? lastRunAt;
  final String lastError;
  final int? nextRunAt;

  factory ScheduleConfigEntry.fromJson(Map<String, dynamic> json) {
    String stringValue(Object? value) => value is String ? value : '';
    int? nullableInt(Object? value) => value is num ? value.toInt() : null;
    return ScheduleConfigEntry(
      id: stringValue(json['id']),
      name: stringValue(json['name']),
      prompt: stringValue(json['prompt']),
      workspaceRoot: stringValue(json['workspaceRoot']),
      cron: stringValue(json['cron']),
      timezone: stringValue(json['timezone']),
      enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
      createdAt: nullableInt(json['createdAt']) ?? 0,
      lastRunAt: nullableInt(json['lastRunAt']),
      lastError: stringValue(json['lastError']),
      nextRunAt: nullableInt(json['nextRunAt']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    if (id.isNotEmpty) 'id': id,
    'name': name,
    'prompt': prompt,
    'workspaceRoot': workspaceRoot,
    'cron': cron,
    'timezone': timezone,
    'enabled': enabled,
    if (createdAt > 0) 'createdAt': createdAt,
    'lastRunAt': lastRunAt,
    if (lastError.isNotEmpty) 'lastError': lastError,
    'nextRunAt': nextRunAt,
  };

  Map<String, dynamic> toRequestJson() => <String, dynamic>{
    'name': name,
    'prompt': prompt,
    'workspaceRoot': workspaceRoot,
    'cron': cron,
    'timezone': timezone,
    'enabled': enabled,
  };

  ScheduleConfigEntry copyWith({
    String? id,
    String? name,
    String? prompt,
    String? workspaceRoot,
    String? cron,
    String? timezone,
    bool? enabled,
    int? createdAt,
    int? lastRunAt,
    String? lastError,
    int? nextRunAt,
  }) {
    return ScheduleConfigEntry(
      id: id ?? this.id,
      name: name ?? this.name,
      prompt: prompt ?? this.prompt,
      workspaceRoot: workspaceRoot ?? this.workspaceRoot,
      cron: cron ?? this.cron,
      timezone: timezone ?? this.timezone,
      enabled: enabled ?? this.enabled,
      createdAt: createdAt ?? this.createdAt,
      lastRunAt: lastRunAt ?? this.lastRunAt,
      lastError: lastError ?? this.lastError,
      nextRunAt: nextRunAt ?? this.nextRunAt,
    );
  }
}

class SchedulesSettingsPane extends StatefulWidget {
  const SchedulesSettingsPane({
    super.key,
    this.client,
    this.defaultWorkspaceRoot = '',
  });

  final RuyiApiClient? client;
  final String defaultWorkspaceRoot;

  @override
  State<SchedulesSettingsPane> createState() => _SchedulesSettingsPaneState();
}

class _SchedulesSettingsPaneState extends State<SchedulesSettingsPane> {
  List<ScheduleConfigEntry> _schedules = const <ScheduleConfigEntry>[];
  bool _loading = true;
  bool _saving = false;
  String? _error;
  final Set<String> _running = <String>{};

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
        _schedules = const <ScheduleConfigEntry>[];
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await client.requestJson('GET', '/schedules');
      final raw = res['schedules'];
      final entries = raw is List
          ? raw
                .whereType<Map>()
                .map(
                  (e) => ScheduleConfigEntry.fromJson(
                    e.map((k, v) => MapEntry(k.toString(), v)),
                  ),
                )
                .toList(growable: false)
          : const <ScheduleConfigEntry>[];
      if (!mounted) return;
      setState(() {
        _schedules = entries;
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

  void _replaceEntry(ScheduleConfigEntry updated) {
    final exists = _schedules.any((item) => item.id == updated.id);
    setState(() {
      final next = List<ScheduleConfigEntry>.of(_schedules);
      if (exists) {
        final index = next.indexWhere((item) => item.id == updated.id);
        next[index] = updated;
      } else {
        next.add(updated);
      }
      _schedules = next;
    });
  }

  Future<void> _editSchedule({ScheduleConfigEntry? existing}) async {
    final result = await showDialog<ScheduleConfigEntry>(
      context: context,
      builder: (_) => _ScheduleEditorDialog(
        existing: existing,
        defaultWorkspaceRoot: widget.defaultWorkspaceRoot,
      ),
    );
    if (result == null || !mounted) return;
    final client = _currentClient();
    if (client == null || _saving) return;
    setState(() => _saving = true);
    try {
      final res = existing == null
          ? await client.requestJson(
              'POST',
              '/schedules',
              body: result.toRequestJson(),
            )
          : await client.requestJson(
              'PUT',
              '/schedules/${Uri.encodeComponent(existing.id)}',
              body: result.toRequestJson(),
            );
      final saved = ScheduleConfigEntry.fromJson(res);
      if (!mounted) return;
      _replaceEntry(saved);
      RuyiToast.show(
        context,
        tr(context, en: 'Schedule saved', zh: '定时任务已保存'),
        kind: RuyiToastKind.success,
      );
    } catch (e) {
      if (mounted) {
        RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggle(ScheduleConfigEntry entry, bool enabled) async {
    final client = _currentClient();
    if (client == null || _saving) return;
    setState(() => _saving = true);
    try {
      final res = await client.requestJson(
        'PATCH',
        '/schedules/${Uri.encodeComponent(entry.id)}',
        body: <String, dynamic>{'enabled': enabled},
      );
      if (!mounted) return;
      _replaceEntry(ScheduleConfigEntry.fromJson(res));
    } catch (e) {
      if (mounted) {
        RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _runNow(ScheduleConfigEntry entry) async {
    final client = _currentClient();
    if (client == null || _running.contains(entry.id)) return;
    setState(() => _running.add(entry.id));
    try {
      final res = await client.requestJson(
        'POST',
        '/schedules/${Uri.encodeComponent(entry.id)}/run-now',
      );
      final raw = res['schedule'];
      if (raw is Map && mounted) {
        _replaceEntry(
          ScheduleConfigEntry.fromJson(
            raw.map((key, value) => MapEntry(key.toString(), value)),
          ),
        );
      }
      if (!mounted) return;
      final sessionId = res['sessionId'] is String
          ? res['sessionId'] as String
          : '';
      RuyiToast.show(
        context,
        sessionId.isEmpty
            ? tr(context, en: 'Schedule started', zh: '定时任务已触发')
            : tr(
                context,
                en: 'Started session $sessionId',
                zh: '已创建会话 $sessionId',
              ),
        kind: RuyiToastKind.success,
      );
    } catch (e) {
      if (mounted) {
        await _load();
        if (mounted) {
          RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
        }
      }
    } finally {
      if (mounted) setState(() => _running.remove(entry.id));
    }
  }

  Future<void> _deleteSchedule(ScheduleConfigEntry entry) async {
    final ok = await showRuyiConfirmDialog(
      context,
      title: tr(context, en: 'Delete schedule?', zh: '删除定时任务？'),
      message: tr(
        context,
        en: 'This removes the schedule immediately. Sessions it created are kept.',
        zh: '将立即删除该定时任务，已创建的会话不会被删除。',
      ),
      confirmLabel: context.l10n.deleteAction,
      danger: true,
    );
    if (!ok || !mounted) return;
    final client = _currentClient();
    if (client == null || _saving) return;
    setState(() => _saving = true);
    try {
      await client.requestJson(
        'DELETE',
        '/schedules/${Uri.encodeComponent(entry.id)}',
      );
      if (!mounted) return;
      setState(() {
        _schedules = _schedules
            .where((item) => item.id != entry.id)
            .toList(growable: false);
      });
    } catch (e) {
      if (mounted) {
        RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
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
                  tr(
                    context,
                    en: 'Host API is not connected',
                    zh: '宿主 API 未连接',
                  ),
                  style: RuyiTextStyles.body.copyWith(
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  tr(
                    context,
                    en: 'Connect to the host to manage scheduled tasks stored in ~/.ruyi/schedules.json.',
                    zh: '连接宿主后即可管理 ~/.ruyi/schedules.json 中的定时任务。',
                  ),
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
                  tr(context, en: 'Could not load schedules', zh: '无法读取定时任务'),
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
                    tr(context, en: 'Retry', zh: '重试'),
                    style: RuyiTextStyles.label,
                  ),
                ),
              ],
            ),
          ),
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
                tr(
                  context,
                  en: 'Cron schedules create a new session and enqueue the prompt while ruyi-host is running.',
                  zh: '定时任务在 ruyi-host 运行期间按 cron 创建新会话并投递提示词。',
                ),
                style: RuyiTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ),
            IconButton(
              tooltip: tr(context, en: 'Reload', zh: '刷新'),
              onPressed: _saving ? null : _load,
              icon: HugeIcon(
                icon: RuyiIcons.refresh,
                size: 16,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(width: 4),
            FilledButton.icon(
              onPressed: _saving ? null : () => _editSchedule(),
              icon: HugeIcon(
                icon: RuyiIcons.add,
                size: 15,
                color: Theme.of(context).colorScheme.onPrimary,
              ),
              label: Text(
                tr(context, en: 'Add schedule', zh: '添加定时任务'),
                style: RuyiTextStyles.label,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_schedules.isEmpty)
          RuyiSettingsCard(
            palette: palette,
            children: [
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    HugeIcon(
                      icon: RuyiIcons.timer,
                      size: 24,
                      color: palette.textMuted,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      tr(context, en: 'No scheduled tasks', zh: '尚未配置定时任务'),
                      style: RuyiTextStyles.body.copyWith(
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr(
                        context,
                        en: 'Add a cron schedule to start recurring work automatically.',
                        zh: '添加 cron 计划，让重复工作在指定时间自动开始。',
                      ),
                      textAlign: TextAlign.center,
                      style: RuyiTextStyles.caption.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          )
        else
          RuyiSettingsCard(
            palette: palette,
            children: [
              for (final entry in _schedules)
                _ScheduleRow(
                  palette: palette,
                  entry: entry,
                  busy: _saving,
                  running: _running.contains(entry.id),
                  onEnabledChanged: (value) => _toggle(entry, value),
                  onRunNow: () => _runNow(entry),
                  onEdit: () => _editSchedule(existing: entry),
                  onDelete: () => _deleteSchedule(entry),
                ),
            ],
          ),
      ],
    );
  }
}

String _formatTimestamp(int? millis) {
  if (millis == null || millis <= 0) return '';
  final local = DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

class _ScheduleRow extends StatelessWidget {
  const _ScheduleRow({
    required this.palette,
    required this.entry,
    required this.busy,
    required this.running,
    required this.onEnabledChanged,
    required this.onRunNow,
    required this.onEdit,
    required this.onDelete,
  });

  final RuyiPalette palette;
  final ScheduleConfigEntry entry;
  final bool busy;
  final bool running;
  final ValueChanged<bool> onEnabledChanged;
  final VoidCallback onRunNow;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final title = entry.name.trim().isEmpty
        ? tr(context, en: 'Untitled schedule', zh: '未命名任务')
        : entry.name.trim();
    final next = _formatTimestamp(entry.nextRunAt);
    final last = _formatTimestamp(entry.lastRunAt);
    final workspace = entry.workspaceRoot.trim().isEmpty
        ? tr(context, en: 'Default workspace', zh: '默认工作区')
        : entry.workspaceRoot.trim();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: (entry.enabled ? palette.accent : palette.textMuted)
                  .withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
            ),
            child: HugeIcon(
              icon: RuyiIcons.timer,
              size: 16,
              color: entry.enabled ? palette.accent : palette.textMuted,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.body.copyWith(
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: palette.bgSubtle,
                        borderRadius: BorderRadius.circular(RuyiRadius.sm),
                        border: Border.all(color: palette.borderHairline),
                      ),
                      child: Text(
                        entry.cron,
                        style: RuyiTextStyles.mono.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  workspace,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textMuted,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  entry.prompt,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 10,
                  runSpacing: 3,
                  children: [
                    if (entry.enabled && next.isNotEmpty)
                      Text(
                        tr(context, en: 'Next $next', zh: '下次 $next'),
                        style: RuyiTextStyles.caption.copyWith(
                          color: palette.textSecondary,
                        ),
                      )
                    else if (!entry.enabled)
                      Text(
                        tr(context, en: 'Paused', zh: '已暂停'),
                        style: RuyiTextStyles.caption.copyWith(
                          color: palette.textMuted,
                        ),
                      ),
                    if (last.isNotEmpty)
                      Text(
                        tr(context, en: 'Last $last', zh: '上次 $last'),
                        style: RuyiTextStyles.caption.copyWith(
                          color: palette.textMuted,
                        ),
                      ),
                    if (entry.timezone.trim().isNotEmpty)
                      Text(
                        tr(
                          context,
                          en: 'Zone ${entry.timezone.trim()}',
                          zh: '时区 ${entry.timezone.trim()}',
                        ),
                        style: RuyiTextStyles.caption.copyWith(
                          color: palette.textMuted,
                          fontFamily: RuyiTextStyles.monoFamily,
                          fontFamilyFallback: RuyiTextStyles.monoFallback,
                        ),
                      ),
                  ],
                ),
                if (entry.lastError.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    entry.lastError,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: tr(context, en: 'Run now', zh: '立即运行'),
            onPressed: busy || running ? null : onRunNow,
            icon: running
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 1.7),
                  )
                : HugeIcon(
                    icon: RuyiIcons.play,
                    size: 15,
                    color: palette.textSecondary,
                  ),
          ),
          Switch(
            value: entry.enabled,
            onChanged: busy ? null : onEnabledChanged,
          ),
          IconButton(
            tooltip: tr(context, en: 'Edit schedule', zh: '编辑定时任务'),
            onPressed: busy ? null : onEdit,
            icon: HugeIcon(
              icon: RuyiIcons.edit,
              size: 15,
              color: palette.textSecondary,
            ),
          ),
          IconButton(
            tooltip: tr(context, en: 'Delete schedule', zh: '删除定时任务'),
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

class _ScheduleEditorDialog extends StatefulWidget {
  const _ScheduleEditorDialog({
    this.existing,
    required this.defaultWorkspaceRoot,
  });

  final ScheduleConfigEntry? existing;
  final String defaultWorkspaceRoot;

  @override
  State<_ScheduleEditorDialog> createState() => _ScheduleEditorDialogState();
}

class _ScheduleEditorDialogState extends State<_ScheduleEditorDialog> {
  late final TextEditingController _nameCtrl = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final TextEditingController _cronCtrl = TextEditingController(
    text: widget.existing?.cron ?? '0 9 * * 1-5',
  );
  late final TextEditingController _timezoneCtrl = TextEditingController(
    text: widget.existing?.timezone ?? '',
  );
  late final TextEditingController _workspaceCtrl = TextEditingController(
    text: widget.existing?.workspaceRoot ?? '',
  );
  late final TextEditingController _promptCtrl = TextEditingController(
    text: widget.existing?.prompt ?? '',
  );
  late bool _enabled = widget.existing?.enabled ?? true;
  String? _formError;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _cronCtrl.dispose();
    _timezoneCtrl.dispose();
    _workspaceCtrl.dispose();
    _promptCtrl.dispose();
    super.dispose();
  }

  void _save() {
    final cron = _cronCtrl.text.trim();
    final timezone = _timezoneCtrl.text.trim();
    final prompt = _promptCtrl.text.trim();
    final workspace = _workspaceCtrl.text.trim();
    if (cron.isEmpty) {
      setState(() {
        _formError = tr(context, en: 'Cron must not be empty', zh: 'Cron 不能为空');
      });
      return;
    }
    if (prompt.isEmpty) {
      setState(() {
        _formError = tr(context, en: 'Prompt must not be empty', zh: '提示词不能为空');
      });
      return;
    }
    if (workspace.isNotEmpty && !workspace.startsWith('/')) {
      setState(() {
        _formError = tr(
          context,
          en: 'Workspace root must be an absolute path',
          zh: '工作区根目录必须是绝对路径',
        );
      });
      return;
    }
    Navigator.of(context).pop(
      ScheduleConfigEntry(
        id: widget.existing?.id ?? '',
        name: _nameCtrl.text.trim(),
        prompt: prompt,
        workspaceRoot: workspace,
        cron: cron,
        timezone: timezone,
        enabled: _enabled,
        createdAt: widget.existing?.createdAt ?? 0,
        lastRunAt: widget.existing?.lastRunAt,
        lastError: widget.existing?.lastError ?? '',
        nextRunAt: widget.existing?.nextRunAt,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final editing = widget.existing != null;
    return AlertDialog(
      title: Text(
        editing
            ? tr(context, en: 'Edit schedule', zh: '编辑定时任务')
            : tr(context, en: 'Add schedule', zh: '添加定时任务'),
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameCtrl,
                decoration: InputDecoration(
                  labelText: tr(context, en: 'Name (optional)', zh: '名称（可选）'),
                  hintText: tr(
                    context,
                    en: 'Weekday standup summary',
                    zh: '每日站会摘要',
                  ),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _cronCtrl,
                      style: RuyiTextStyles.mono.copyWith(
                        color: palette.textPrimary,
                      ),
                      decoration: InputDecoration(
                        labelText: tr(
                          context,
                          en: 'Cron (minute hour day month weekday)',
                          zh: 'Cron（分 时 日 月 周）',
                        ),
                        hintText: '0 9 * * 1-5',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tr(context, en: 'Enabled', zh: '启用'),
                        style: RuyiTextStyles.label.copyWith(
                          color: palette.textPrimary,
                        ),
                      ),
                      Switch(
                        value: _enabled,
                        onChanged: (value) => setState(() => _enabled = value),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _timezoneCtrl,
                style: RuyiTextStyles.mono.copyWith(
                  color: palette.textPrimary,
                ),
                decoration: InputDecoration(
                  labelText: tr(
                    context,
                    en: 'Timezone (optional IANA name)',
                    zh: '时区（可选 IANA 名称）',
                  ),
                  hintText: 'Asia/Shanghai',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                tr(
                  context,
                  en: 'Cron is evaluated in this timezone. Leave empty to use the host local timezone.',
                  zh: 'Cron 按该时区计算；留空表示使用宿主本地时区。',
                ),
                style: RuyiTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _workspaceCtrl,
                decoration: InputDecoration(
                  labelText: tr(
                    context,
                    en: 'Workspace root (optional absolute path)',
                    zh: '工作区根目录（可选绝对路径）',
                  ),
                  hintText: widget.defaultWorkspaceRoot.isEmpty
                      ? '/Users/me/project'
                      : widget.defaultWorkspaceRoot,
                  isDense: true,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                tr(
                  context,
                  en: 'Leave empty to use the host default workspace.',
                  zh: '留空表示使用宿主默认工作区。',
                ),
                style: RuyiTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _promptCtrl,
                minLines: 5,
                maxLines: 10,
                decoration: InputDecoration(
                  labelText: tr(context, en: 'Prompt', zh: '提示词'),
                  alignLabelWithHint: true,
                ),
              ),
              if (_formError != null) ...[
                const SizedBox(height: 10),
                Text(
                  _formError!,
                  style: RuyiTextStyles.caption.copyWith(color: palette.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(onPressed: _save, child: Text(context.l10n.saveAction)),
      ],
    );
  }
}
