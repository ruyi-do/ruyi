import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../core/widgets/ruyi_dialog_controls.dart';

const List<String> kExtensionKinds = <String>['skill', 'hook', 'tool', 'agent'];

const List<String> kExtensionCapabilities = <String>[
  'fs.read',
  'fs.write',
  'shell.exec',
  'lsp.query',
  'mcp.call',
  'question.ask',
];

const List<String> kExtensionHookTools = <String>[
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

const List<String> kExtensionHookEvents = <String>[
  'preTool',
  'postTool',
  'userPromptSubmit',
  'stop',
  'preLLM',
  'postLLM',
];

bool _extensionHookEventUsesTools(String event) =>
    event == 'preTool' || event == 'postTool';

class ExtensionConfigEntry {
  const ExtensionConfigEntry({
    required this.id,
    required this.name,
    this.version = '0.1.0',
    this.description = '',
    required this.kind,
    this.capabilities = const <String>[],
    this.enabled = true,
    this.editable = true,
    this.maxSteps = 0,
    this.maxJobs = 0,
    this.maxFrameBytes = 0,
    this.event = '',
    this.tools = const <String>[],
    this.command = '',
    this.skillPath = '',
  });

  final String id;
  final String name;
  final String version;
  final String description;
  final String kind;
  final List<String> capabilities;
  final bool enabled;
  final bool editable;
  final int maxSteps;
  final int maxJobs;
  final int maxFrameBytes;
  final String event;
  final List<String> tools;
  final String command;
  final String skillPath;

  factory ExtensionConfigEntry.fromJson(Map<String, dynamic> json) {
    final limits = json['limits'];
    final limitMap = limits is Map
        ? limits.map((key, value) => MapEntry(key.toString(), value))
        : const <String, dynamic>{};
    int intValue(Object? value) => value is num ? value.toInt() : 0;
    String stringValue(Object? value) => value is String ? value : '';
    List<String> listValue(Object? value) => value is List
        ? value.map((entry) => entry.toString()).toList(growable: false)
        : const <String>[];

    return ExtensionConfigEntry(
      id: stringValue(json['id']),
      name: stringValue(json['name']),
      version: stringValue(json['version']).isEmpty
          ? '0.1.0'
          : stringValue(json['version']),
      description: stringValue(json['description']),
      kind: stringValue(json['kind']).isEmpty
          ? 'tool'
          : stringValue(json['kind']),
      capabilities: listValue(json['capabilities']),
      enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
      editable: json['editable'] is bool ? json['editable'] as bool : true,
      maxSteps: intValue(limitMap['maxSteps']),
      maxJobs: intValue(limitMap['maxJobs']),
      maxFrameBytes: intValue(limitMap['maxFrameBytes']),
      event: stringValue(json['event']),
      tools: listValue(json['tools']),
      command: stringValue(json['command']),
      skillPath: stringValue(json['skillPath']),
    );
  }

  Map<String, dynamic> toJson() {
    final limits = <String, dynamic>{
      if (maxSteps > 0) 'maxSteps': maxSteps,
      if (maxJobs > 0) 'maxJobs': maxJobs,
      if (maxFrameBytes > 0) 'maxFrameBytes': maxFrameBytes,
    };
    return <String, dynamic>{
      'id': id,
      'name': name,
      'version': version,
      if (description.isNotEmpty) 'description': description,
      'kind': kind,
      if (capabilities.isNotEmpty) 'capabilities': capabilities,
      'enabled': enabled,
      if (limits.isNotEmpty) 'limits': limits,
      if (kind == 'hook') 'event': event,
      if (kind == 'hook' && tools.isNotEmpty) 'tools': tools,
      if (kind == 'hook') 'command': command,
      if (kind == 'skill') 'skillPath': skillPath,
    };
  }

  ExtensionConfigEntry copyWith({
    String? id,
    String? name,
    String? version,
    String? description,
    String? kind,
    List<String>? capabilities,
    bool? enabled,
    bool? editable,
    int? maxSteps,
    int? maxJobs,
    int? maxFrameBytes,
    String? event,
    List<String>? tools,
    String? command,
    String? skillPath,
  }) {
    return ExtensionConfigEntry(
      id: id ?? this.id,
      name: name ?? this.name,
      version: version ?? this.version,
      description: description ?? this.description,
      kind: kind ?? this.kind,
      capabilities: capabilities ?? this.capabilities,
      enabled: enabled ?? this.enabled,
      editable: editable ?? this.editable,
      maxSteps: maxSteps ?? this.maxSteps,
      maxJobs: maxJobs ?? this.maxJobs,
      maxFrameBytes: maxFrameBytes ?? this.maxFrameBytes,
      event: event ?? this.event,
      tools: tools ?? this.tools,
      command: command ?? this.command,
      skillPath: skillPath ?? this.skillPath,
    );
  }
}

class SubagentManifestEntry {
  const SubagentManifestEntry({
    required this.id,
    required this.name,
    this.description = '',
    this.model = '',
    this.maxSteps = 0,
    this.readonly = false,
    this.systemPrompt = '',
    this.allowedTools = const <String>[],
  });

  final String id;
  final String name;
  final String description;
  final String model;
  final int maxSteps;
  final bool readonly;
  final String systemPrompt;
  final List<String> allowedTools;

  factory SubagentManifestEntry.fromJson(Map<String, dynamic> json) {
    String stringValue(Object? value) => value is String ? value : '';
    final rawTools = json['allowedTools'];
    return SubagentManifestEntry(
      id: stringValue(json['id']),
      name: stringValue(json['name']),
      description: stringValue(json['description']),
      model: stringValue(json['model']),
      maxSteps: json['maxSteps'] is num ? (json['maxSteps'] as num).toInt() : 0,
      readonly: json['readonly'] == true,
      systemPrompt: stringValue(json['systemPrompt']),
      allowedTools: rawTools is List
          ? rawTools.map((entry) => entry.toString()).toList(growable: false)
          : const <String>[],
    );
  }
}

class ExtensionsSettingsPane extends StatefulWidget {
  const ExtensionsSettingsPane({super.key, this.client});

  final RuyiApiClient? client;

  @override
  State<ExtensionsSettingsPane> createState() => _ExtensionsSettingsPaneState();
}

class _ExtensionsSettingsPaneState extends State<ExtensionsSettingsPane> {
  List<ExtensionConfigEntry> _extensions = const <ExtensionConfigEntry>[];
  List<SubagentManifestEntry> _subagents = const <SubagentManifestEntry>[];
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String? _subagentError;
  String _runtimeNotice = '';
  bool _runtimeEnabled = false;
  String _subagentRuntimeNotice = '';
  bool _subagentRuntimeEnabled = false;
  String _kindFilter = 'all';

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
        _extensions = const <ExtensionConfigEntry>[];
        _subagents = const <SubagentManifestEntry>[];
        _subagentError = null;
        _runtimeNotice = '';
        _runtimeEnabled = false;
        _subagentRuntimeNotice = '';
        _subagentRuntimeEnabled = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _subagentError = null;
    });
    try {
      final res = await client.requestJson('GET', '/extensions');
      final raw = res['extensions'];
      final entries = raw is List
          ? raw
                .whereType<Map>()
                .map(
                  (e) => ExtensionConfigEntry.fromJson(
                    e.map((k, v) => MapEntry(k.toString(), v)),
                  ),
                )
                .toList(growable: false)
          : const <ExtensionConfigEntry>[];
      var subagents = const <SubagentManifestEntry>[];
      var subagentRuntimeEnabled = false;
      var subagentRuntimeNotice = '';
      String? subagentError;
      try {
        final subRes = await client.requestJson('GET', '/subagents');
        final rawSubagents = subRes['subagents'];
        if (rawSubagents is List) {
          subagents = rawSubagents
              .whereType<Map>()
              .map(
                (e) => SubagentManifestEntry.fromJson(
                  e.map((k, v) => MapEntry(k.toString(), v)),
                ),
              )
              .where((entry) => entry.id.isNotEmpty)
              .toList(growable: false);
        }
        subagentRuntimeEnabled = subRes['runtimeEnabled'] == true;
        subagentRuntimeNotice = subRes['runtimeNotice'] is String
            ? subRes['runtimeNotice'] as String
            : '';
      } catch (e) {
        subagentError = e.toString();
      }
      if (!mounted) return;
      setState(() {
        _extensions = entries;
        _subagents = subagents;
        _subagentError = subagentError;
        _runtimeEnabled = res['runtimeEnabled'] == true;
        _runtimeNotice = res['runtimeNotice'] is String
            ? res['runtimeNotice'] as String
            : '';
        _subagentRuntimeEnabled = subagentRuntimeEnabled;
        _subagentRuntimeNotice = subagentRuntimeNotice;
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

  Future<void> _toggle(ExtensionConfigEntry entry, bool enabled) async {
    final client = _currentClient();
    if (client == null || _saving) return;
    setState(() => _saving = true);
    try {
      final res = await client.requestJson(
        'POST',
        '/extensions/${Uri.encodeComponent(entry.id)}/enabled',
        body: <String, dynamic>{'enabled': enabled},
      );
      final raw = res['extension'];
      final updated = raw is Map
          ? ExtensionConfigEntry.fromJson(
              raw.map((k, v) => MapEntry(k.toString(), v)),
            )
          : entry.copyWith(enabled: enabled);
      if (!mounted) return;
      setState(() {
        _extensions = [
          for (final current in _extensions)
            if (current.id == entry.id) updated else current,
        ];
      });
    } catch (e) {
      if (mounted) {
        RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  List<ExtensionConfigEntry> get _filteredExtensions {
    if (_kindFilter == 'all') return _extensions;
    return _extensions
        .where((entry) => entry.kind == _kindFilter)
        .toList(growable: false);
  }

  Future<void> _setAllEnabled(bool enabled) async {
    final client = _currentClient();
    if (client == null || _saving) return;
    final targets = _filteredExtensions
        .where((entry) => entry.editable && entry.enabled != enabled)
        .toList(growable: false);
    if (targets.isEmpty) return;
    setState(() => _saving = true);
    final updatedById = <String, ExtensionConfigEntry>{};
    String? firstError;
    for (final entry in targets) {
      try {
        final res = await client.requestJson(
          'POST',
          '/extensions/${Uri.encodeComponent(entry.id)}/enabled',
          body: <String, dynamic>{'enabled': enabled},
        );
        final raw = res['extension'];
        updatedById[entry.id] = raw is Map
            ? ExtensionConfigEntry.fromJson(
                raw.map((k, v) => MapEntry(k.toString(), v)),
              )
            : entry.copyWith(enabled: enabled);
      } catch (e) {
        firstError ??= e.toString();
      }
    }
    if (!mounted) return;
    setState(() {
      if (updatedById.isNotEmpty) {
        _extensions = [
          for (final current in _extensions)
            updatedById[current.id] ?? current,
        ];
      }
      _saving = false;
    });
    if (firstError != null) {
      RuyiToast.show(context, firstError, kind: RuyiToastKind.error);
    }
  }

  Future<void> _editExtension({ExtensionConfigEntry? existing}) async {
    final result = await showDialog<ExtensionConfigEntry>(
      context: context,
      builder: (_) => _ExtensionEditorDialog(existing: existing),
    );
    if (result == null || !mounted) return;
    final client = _currentClient();
    if (client == null || _saving) return;
    setState(() => _saving = true);
    try {
      final res = await client.requestJson(
        'PUT',
        '/extensions/${Uri.encodeComponent(result.id)}',
        body: result.toJson(),
      );
      final raw = res['extension'];
      final saved = raw is Map
          ? ExtensionConfigEntry.fromJson(
              raw.map((k, v) => MapEntry(k.toString(), v)),
            )
          : result;
      if (!mounted) return;
      final replaced = _extensions.any((item) => item.id == saved.id);
      setState(() {
        final next = List<ExtensionConfigEntry>.of(_extensions);
        if (replaced) {
          final index = next.indexWhere((item) => item.id == saved.id);
          next[index] = saved;
        } else {
          next.add(saved);
        }
        next.sort((a, b) => a.id.compareTo(b.id));
        _extensions = next;
      });
      RuyiToast.show(
        context,
        tr(context, en: 'Extension saved', zh: '扩展已保存'),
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

  Future<void> _deleteExtension(ExtensionConfigEntry entry) async {
    final ok = await showRuyiConfirmDialog(
      context,
      title: tr(context, en: 'Delete extension?', zh: '删除扩展？'),
      message: tr(
        context,
        en: 'This removes ~/.ruyi/extensions/${entry.id}.json immediately.',
        zh: '将立即移除 ~/.ruyi/extensions/${entry.id}.json。',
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
        '/extensions/${Uri.encodeComponent(entry.id)}',
      );
      if (!mounted) return;
      setState(() {
        _extensions = _extensions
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
                    en: 'Connect to the host to manage user extension manifests in ~/.ruyi/extensions.',
                    zh: '连接宿主后即可管理 ~/.ruyi/extensions 中的用户级扩展清单。',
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
                  tr(context, en: 'Could not load extensions', zh: '无法读取扩展清单'),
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
                  en: 'Manage user manifests for hooks, skills, tools and agents. Workspace .ruyi/extensions entries remain read-only here.',
                  zh: '管理用户级 hook、skill、tool 与 agent 清单；工作区 .ruyi/extensions 中的条目在此只读展示。',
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
              onPressed: _saving ? null : () => _editExtension(),
              icon: HugeIcon(
                icon: RuyiIcons.add,
                size: 15,
                color: Theme.of(context).colorScheme.onPrimary,
              ),
              label: Text(
                tr(context, en: 'Add extension', zh: '添加扩展'),
                style: RuyiTextStyles.label,
              ),
            ),
          ],
        ),
        if (_runtimeNotice.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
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
                  icon: _runtimeEnabled ? RuyiIcons.verified : RuyiIcons.info,
                  size: 15,
                  color: _runtimeEnabled ? palette.success : palette.textMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _runtimeNotice,
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _ExtensionFilterChip(
              key: const ValueKey('ext-kind-filter-all'),
              label: tr(context, en: 'All', zh: '全部'),
              selected: _kindFilter == 'all',
              onTap: () => setState(() => _kindFilter = 'all'),
            ),
            for (final kind in kExtensionKinds)
              _ExtensionFilterChip(
                key: ValueKey('ext-kind-filter-$kind'),
                label: '${kind}s',
                selected: _kindFilter == kind,
                onTap: () => setState(() => _kindFilter = kind),
              ),
            const SizedBox(width: 4),
            OutlinedButton(
              key: const ValueKey('ext-enable-all'),
              onPressed: _saving ||
                      _filteredExtensions.every(
                        (entry) => !entry.editable || entry.enabled,
                      )
                  ? null
                  : () => _setAllEnabled(true),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              child: Text(
                tr(context, en: 'Enable all', zh: '全部启用'),
                style: RuyiTextStyles.caption,
              ),
            ),
            OutlinedButton(
              key: const ValueKey('ext-disable-all'),
              onPressed: _saving ||
                      _filteredExtensions.every(
                        (entry) => !entry.editable || !entry.enabled,
                      )
                  ? null
                  : () => _setAllEnabled(false),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              child: Text(
                tr(context, en: 'Disable all', zh: '全部禁用'),
                style: RuyiTextStyles.caption,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_extensions.isEmpty)
          RuyiSettingsCard(
            palette: palette,
            children: [
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    HugeIcon(
                      icon: RuyiIcons.extension,
                      size: 24,
                      color: palette.textMuted,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      tr(context, en: 'No extension manifests', zh: '尚未配置扩展'),
                      style: RuyiTextStyles.body.copyWith(
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr(
                        context,
                        en: 'Hook and skill manifests take effect immediately after saving; tool and agent manifests are validated previews.',
                        zh: 'hook 与 skill 清单保存后立即生效；tool 与 agent 清单目前仅做校验预览。',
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
        else if (_filteredExtensions.isEmpty)
          RuyiSettingsCard(
            palette: palette,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  tr(
                    context,
                    en: 'No $_kindFilter extensions',
                    zh: '没有 $_kindFilter 类型的扩展',
                  ),
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ],
          )
        else
          RuyiSettingsCard(
            palette: palette,
            children: [
              for (final entry in _filteredExtensions)
                _ExtensionRow(
                  palette: palette,
                  entry: entry,
                  busy: _saving,
                  onEnabledChanged: (value) => _toggle(entry, value),
                  onEdit: () => _editExtension(existing: entry),
                  onDelete: () => _deleteExtension(entry),
                ),
            ],
          ),
        const SizedBox(height: 24),
        Text(
          tr(context, en: 'Subagent manifests', zh: '子代理清单'),
          style: RuyiTextStyles.body.copyWith(
            fontWeight: FontWeight.w600,
            color: palette.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          tr(
            context,
            en: 'Read-only list of ~/.ruyi/subagents and workspace .ruyi/subagents manifests resolved by subagent.parallel. The built-in kernel subagent tool uses a fixed template.',
            zh: '只读展示 ~/.ruyi/subagents 与工作区 .ruyi/subagents 中由 subagent.parallel 解析的清单；内核内置 subagent 工具仍使用固定模板。',
          ),
          style: RuyiTextStyles.caption.copyWith(color: palette.textSecondary),
        ),
        if (_subagentRuntimeNotice.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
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
                  icon: _subagentRuntimeEnabled
                      ? RuyiIcons.verified
                      : RuyiIcons.info,
                  size: 15,
                  color: _subagentRuntimeEnabled
                      ? palette.success
                      : palette.textMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _subagentRuntimeNotice,
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        if (_subagentError != null)
          RuyiSettingsCard(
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
                        en: 'Could not load subagent manifests',
                        zh: '无法读取子代理清单',
                      ),
                      style: RuyiTextStyles.body.copyWith(
                        fontWeight: FontWeight.w600,
                        color: palette.error,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _subagentError!,
                      style: RuyiTextStyles.caption.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          )
        else if (_subagents.isEmpty)
          RuyiSettingsCard(
            palette: palette,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  tr(
                    context,
                    en: 'No subagent manifests. Add JSON files under ~/.ruyi/subagents or <workspace>/.ruyi/subagents.',
                    zh: '尚未配置子代理清单；可在 ~/.ruyi/subagents 或 <workspace>/.ruyi/subagents 下添加 JSON 文件。',
                  ),
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ],
          )
        else
          RuyiSettingsCard(
            palette: palette,
            children: [
              for (final entry in _subagents)
                _SubagentRow(palette: palette, entry: entry),
            ],
          ),
      ],
    );
  }
}

class _ExtensionFilterChip extends StatelessWidget {
  const _ExtensionFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? palette.accent.withValues(alpha: 0.14)
            : palette.bgCanvas,
        borderRadius: BorderRadius.circular(RuyiRadius.sm),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(RuyiRadius.sm),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
              border: Border.all(
                color: selected
                    ? palette.accent.withValues(alpha: 0.55)
                    : palette.borderHairline,
              ),
            ),
            child: Text(
              label,
              style: RuyiTextStyles.caption.copyWith(
                color: selected ? palette.accent : palette.textSecondary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ExtensionRow extends StatelessWidget {
  const _ExtensionRow({
    required this.palette,
    required this.entry,
    required this.busy,
    required this.onEnabledChanged,
    required this.onEdit,
    required this.onDelete,
  });

  final RuyiPalette palette;
  final ExtensionConfigEntry entry;
  final bool busy;
  final ValueChanged<bool> onEnabledChanged;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final kindColor = switch (entry.kind) {
      'hook' => palette.warning,
      'skill' => palette.success,
      _ => palette.accent,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: kindColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
            ),
            child: HugeIcon(
              icon: switch (entry.kind) {
                'hook' => RuyiIcons.shell,
                'skill' => RuyiIcons.magic,
                'agent' => RuyiIcons.connected,
                _ => RuyiIcons.tool,
              },
              size: 16,
              color: kindColor,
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
                        entry.name.isEmpty ? entry.id : entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.body.copyWith(
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _ExtensionPill(
                      palette: palette,
                      label: entry.kind,
                      color: kindColor,
                    ),
                    if (!entry.enabled) ...[
                      const SizedBox(width: 4),
                      _ExtensionPill(
                        palette: palette,
                        label: tr(context, en: 'disabled', zh: '已停用'),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${entry.id} · v${entry.version}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textMuted,
                  ),
                ),
                if (entry.description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    entry.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
                if (entry.capabilities.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: [
                      for (final capability in entry.capabilities)
                        _ExtensionPill(palette: palette, label: capability),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 4),
          Switch(
            value: entry.enabled,
            onChanged: busy ? null : onEnabledChanged,
          ),
          IconButton(
            tooltip: tr(context, en: 'Edit extension', zh: '编辑扩展'),
            onPressed: busy ? null : onEdit,
            icon: HugeIcon(
              icon: RuyiIcons.edit,
              size: 15,
              color: palette.textSecondary,
            ),
          ),
          IconButton(
            tooltip: tr(context, en: 'Delete extension', zh: '删除扩展'),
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

class _ExtensionPill extends StatelessWidget {
  const _ExtensionPill({
    required this.palette,
    required this.label,
    this.color,
  });

  final RuyiPalette palette;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final foreground = color ?? palette.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color == null
            ? palette.bgSubtle
            : color!.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(RuyiRadius.sm),
        border: color == null
            ? Border.all(color: palette.borderHairline)
            : null,
      ),
      child: Text(
        label,
        style: RuyiTextStyles.caption.copyWith(color: foreground),
      ),
    );
  }
}

class _SubagentRow extends StatelessWidget {
  const _SubagentRow({required this.palette, required this.entry});

  final RuyiPalette palette;
  final SubagentManifestEntry entry;

  @override
  Widget build(BuildContext context) {
    final modeColor = entry.readonly ? palette.success : palette.warning;
    final toolsLabel = entry.allowedTools.isEmpty
        ? tr(context, en: 'Mode-default tools', zh: '按模式默认工具')
        : entry.allowedTools.join(', ');
    final modelLabel = entry.model.isEmpty
        ? tr(context, en: 'default model', zh: '默认模型')
        : entry.model;
    final stepsLabel = entry.maxSteps > 0
        ? tr(
            context,
            en: '≤ ${entry.maxSteps} steps',
            zh: '上限 ${entry.maxSteps} 步',
          )
        : tr(context, en: 'default step limit', zh: '默认步数上限');
    return Padding(
      key: ValueKey('subagent-manifest-${entry.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: modeColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
            ),
            child: HugeIcon(
              icon: RuyiIcons.connected,
              size: 16,
              color: modeColor,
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
                        entry.name.isEmpty ? entry.id : entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.body.copyWith(
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _ExtensionPill(
                      palette: palette,
                      label: entry.readonly
                          ? tr(context, en: 'read-only', zh: '只读')
                          : tr(context, en: 'read/write', zh: '可读写'),
                      color: modeColor,
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${entry.id} · $modelLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textMuted,
                  ),
                ),
                if (entry.description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    entry.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  children: [
                    _ExtensionPill(palette: palette, label: stepsLabel),
                    _ExtensionPill(palette: palette, label: toolsLabel),
                  ],
                ),
                if (entry.systemPrompt.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    entry.systemPrompt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ExtensionEditorDialog extends StatefulWidget {
  const _ExtensionEditorDialog({this.existing});

  final ExtensionConfigEntry? existing;

  @override
  State<_ExtensionEditorDialog> createState() => _ExtensionEditorDialogState();
}

class _ExtensionEditorDialogState extends State<_ExtensionEditorDialog> {
  late final TextEditingController _idCtrl = TextEditingController(
    text: widget.existing?.id ?? '',
  );
  late final TextEditingController _nameCtrl = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final TextEditingController _versionCtrl = TextEditingController(
    text: widget.existing?.version ?? '0.1.0',
  );
  late final TextEditingController _descriptionCtrl = TextEditingController(
    text: widget.existing?.description ?? '',
  );
  late final TextEditingController _skillPathCtrl = TextEditingController(
    text: widget.existing?.skillPath ?? '',
  );
  late final TextEditingController _commandCtrl = TextEditingController(
    text: widget.existing?.command ?? '',
  );
  late final TextEditingController _maxStepsCtrl = TextEditingController(
    text: (widget.existing?.maxSteps ?? 0) > 0
        ? '${widget.existing!.maxSteps}'
        : '',
  );
  late final TextEditingController _maxJobsCtrl = TextEditingController(
    text: (widget.existing?.maxJobs ?? 0) > 0
        ? '${widget.existing!.maxJobs}'
        : '',
  );
  late final TextEditingController _maxFrameBytesCtrl = TextEditingController(
    text: (widget.existing?.maxFrameBytes ?? 0) > 0
        ? '${widget.existing!.maxFrameBytes}'
        : '',
  );
  late String _kind = widget.existing?.kind ?? 'hook';
  late String _event = kExtensionHookEvents.contains(widget.existing?.event)
      ? widget.existing!.event
      : 'preTool';
  late bool _enabled = widget.existing?.enabled ?? true;
  late final Set<String> _tools = Set<String>.of(
    widget.existing?.tools ?? const <String>[],
  );
  late final Set<String> _capabilities = Set<String>.of(
    widget.existing?.capabilities ?? const <String>[],
  );
  String? _formError;

  @override
  void dispose() {
    _idCtrl.dispose();
    _nameCtrl.dispose();
    _versionCtrl.dispose();
    _descriptionCtrl.dispose();
    _skillPathCtrl.dispose();
    _commandCtrl.dispose();
    _maxStepsCtrl.dispose();
    _maxJobsCtrl.dispose();
    _maxFrameBytesCtrl.dispose();
    super.dispose();
  }

  int? _optionalInt(TextEditingController controller, String label) {
    final raw = controller.text.trim();
    if (raw.isEmpty) return 0;
    final value = int.tryParse(raw);
    if (value == null || value <= 0) {
      setState(() => _formError = '$label must be a positive integer');
      return null;
    }
    return value;
  }

  void _save() {
    final id = _idCtrl.text.trim();
    final name = _nameCtrl.text.trim();
    final version = _versionCtrl.text.trim();
    if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$').hasMatch(id)) {
      setState(() {
        _formError = tr(
          context,
          en: r'ID must match ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$',
          zh: r'ID 必须匹配 ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$',
        );
      });
      return;
    }
    if (name.isEmpty) {
      setState(() {
        _formError = tr(context, en: 'Name must not be empty', zh: '名称不能为空');
      });
      return;
    }
    if (_kind == 'hook' && _commandCtrl.text.trim().isEmpty) {
      setState(() {
        _formError = tr(
          context,
          en: 'Hook command must not be empty',
          zh: 'Hook 命令不能为空',
        );
      });
      return;
    }
    if (_kind == 'skill' && _skillPathCtrl.text.trim().isEmpty) {
      setState(() {
        _formError = tr(
          context,
          en: 'Skill path must not be empty',
          zh: 'Skill 路径不能为空',
        );
      });
      return;
    }
    final maxSteps = _optionalInt(_maxStepsCtrl, 'maxSteps');
    final maxJobs = _optionalInt(_maxJobsCtrl, 'maxJobs');
    final maxFrameBytes = _optionalInt(_maxFrameBytesCtrl, 'maxFrameBytes');
    if (maxSteps == null || maxJobs == null || maxFrameBytes == null) return;

    final includeCapabilities = _kind == 'tool' || _kind == 'agent';
    Navigator.of(context).pop(
      ExtensionConfigEntry(
        id: id,
        name: name,
        version: version.isEmpty ? '0.1.0' : version,
        description: _descriptionCtrl.text.trim(),
        kind: _kind,
        capabilities: includeCapabilities
            ? kExtensionCapabilities
                  .where(_capabilities.contains)
                  .toList(growable: false)
            : const <String>[],
        enabled: _enabled,
        maxSteps: maxSteps,
        maxJobs: maxJobs,
        maxFrameBytes: maxFrameBytes,
        event: _kind == 'hook' ? _event : '',
        tools: _kind == 'hook'
            ? (_extensionHookEventUsesTools(_event)
                  ? kExtensionHookTools
                        .where(_tools.contains)
                        .toList(growable: false)
                  : const <String>[])
            : const <String>[],
        command: _kind == 'hook' ? _commandCtrl.text.trim() : '',
        skillPath: _kind == 'skill' ? _skillPathCtrl.text.trim() : '',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final editing = widget.existing != null;
    final showCapabilities = _kind == 'tool' || _kind == 'agent';
    return AlertDialog(
      title: Text(
        editing
            ? tr(context, en: 'Edit extension', zh: '编辑扩展')
            : tr(context, en: 'Add extension', zh: '添加扩展'),
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _idCtrl,
                      enabled: !editing,
                      decoration: InputDecoration(
                        labelText: tr(context, en: 'ID', zh: 'ID'),
                        hintText: 'release-notes',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _versionCtrl,
                      decoration: InputDecoration(
                        labelText: tr(context, en: 'Version', zh: '版本'),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nameCtrl,
                decoration: InputDecoration(
                  labelText: tr(context, en: 'Name', zh: '名称'),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _kind,
                      decoration: InputDecoration(
                        labelText: tr(context, en: 'Kind', zh: '类型'),
                        isDense: true,
                      ),
                      items: [
                        for (final kind in kExtensionKinds)
                          DropdownMenuItem(value: kind, child: Text(kind)),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        setState(() {
                          _kind = value;
                          _formError = null;
                        });
                      },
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
                controller: _descriptionCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: tr(context, en: 'Description', zh: '描述'),
                  isDense: true,
                ),
              ),
              if (_kind == 'skill') ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _skillPathCtrl,
                  decoration: InputDecoration(
                    labelText: tr(
                      context,
                      en: 'Skill directory (relative to manifest)',
                      zh: 'Skill 目录（相对清单目录）',
                    ),
                    hintText: 'release-notes-skill',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  tr(
                    context,
                    en: 'The directory must stay inside ~/.ruyi/extensions and contain SKILL.md.',
                    zh: '目录必须位于 ~/.ruyi/extensions 内并包含 SKILL.md。',
                  ),
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ],
              if (_kind == 'hook') ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _event,
                  decoration: InputDecoration(
                    labelText: tr(context, en: 'Event', zh: '事件'),
                    isDense: true,
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'preTool',
                      child: Text(
                        tr(
                          context,
                          en: 'preTool · before tool',
                          zh: 'preTool · 调用前',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'postTool',
                      child: Text(
                        tr(
                          context,
                          en: 'postTool · after tool',
                          zh: 'postTool · 调用后',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'userPromptSubmit',
                      child: Text(
                        tr(
                          context,
                          en: 'userPromptSubmit · before prompt',
                          zh: 'userPromptSubmit · 提交提示词前',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'stop',
                      child: Text(
                        tr(
                          context,
                          en: 'stop · after turn',
                          zh: 'stop · 回合结束后',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'preLLM',
                      child: Text(
                        tr(
                          context,
                          en: 'preLLM · before model call',
                          zh: 'preLLM · 模型调用前',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'postLLM',
                      child: Text(
                        tr(
                          context,
                          en: 'postLLM · after model call',
                          zh: 'postLLM · 模型调用后',
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _event = value);
                  },
                ),
                if (_extensionHookEventUsesTools(_event)) ...[
                  const SizedBox(height: 10),
                  Text(
                    _tools.isEmpty
                        ? tr(
                            context,
                            en: 'Tools · all supported tools (none selected)',
                            zh: '工具 · 全部支持的工具（未选择）',
                          )
                        : tr(context, en: 'Tools', zh: '工具'),
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tool in kExtensionHookTools)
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
                  style: RuyiTextStyles.mono.copyWith(
                    color: palette.textPrimary,
                  ),
                  decoration: InputDecoration(
                    labelText: tr(context, en: 'Command', zh: '命令'),
                    alignLabelWithHint: true,
                  ),
                ),
              ],
              if (showCapabilities) ...[
                const SizedBox(height: 12),
                Text(
                  tr(context, en: 'Capabilities', zh: '能力'),
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final capability in kExtensionCapabilities)
                      FilterChip(
                        label: Text(capability),
                        selected: _capabilities.contains(capability),
                        visualDensity: VisualDensity.compact,
                        onSelected: (selected) {
                          setState(() {
                            if (selected) {
                              _capabilities.add(capability);
                            } else {
                              _capabilities.remove(capability);
                            }
                          });
                        },
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Text(
                tr(context, en: 'Limits (optional)', zh: '限制（可选）'),
                style: RuyiTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _maxStepsCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'maxSteps ≤ 64',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _maxJobsCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'maxJobs ≤ 4',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _maxFrameBytesCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'maxFrameBytes',
                        isDense: true,
                      ),
                    ),
                  ),
                ],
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
