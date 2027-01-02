import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/error_mapper.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../core/widgets/ruyi_dialog_controls.dart';


part 'extensions_settings_models.dart';
part 'extensions_settings_rows.dart';
part 'extensions_settings_dialogs.dart';
part 'subagent_editor_dialog.dart';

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
  int _subagentRefreshSeq = 0;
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
                .whereType<Map<Object?, Object?>>()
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
              .whereType<Map<Object?, Object?>>()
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
          for (final current in _extensions) updatedById[current.id] ?? current,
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
        context.l10n.extExtensionSaved,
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
      title: context.l10n.extDeleteExtension,
      message: context.l10n.extThisRemovesRuyiExtensionsJson(
        (entry.id).toString(),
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

  Future<void> _editSubagent({SubagentManifestEntry? existing}) async {
    final client = _currentClient();
    if (client == null || _saving) return;
    final result = await showDialog<SubagentManifestEntry>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SubagentEditorDialog(existing: existing, client: client),
    );
    if (result == null || !mounted) return;
    setState(() {
      _saving = true;
      final next = List<SubagentManifestEntry>.of(_subagents);
      final index = next.indexWhere((item) => item.id == result.id);
      if (index >= 0) {
        next[index] = result;
      } else {
        next.add(result);
      }
      next.sort((a, b) => a.id.compareTo(b.id));
      _subagents = next;
    });
    try {
      await _refreshSubagents();
      if (!mounted) return;
      RuyiToast.show(
        context,
        context.l10n.subagentSaved,
        kind: RuyiToastKind.success,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteSubagent(SubagentManifestEntry entry) async {
    if (!entry.editable) return;
    final ok = await showRuyiConfirmDialog(
      context,
      title: context.l10n.subagentDeleteTitle,
      message: context.l10n.subagentDeleteConfirm(
        (entry.name.isEmpty ? entry.id : entry.name).toString(),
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
        '/subagents/${Uri.encodeComponent(entry.id)}',
      );
      if (!mounted) return;
      setState(() {
        _subagents = _subagents
            .where((item) => item.id != entry.id)
            .toList(growable: false);
      });
      await _refreshSubagents(removedId: entry.id);
      if (!mounted) return;
      RuyiToast.show(
        context,
        context.l10n.subagentDeleted,
        kind: RuyiToastKind.success,
      );
    } catch (e) {
      if (mounted) {
        RuyiToast.show(
          context,
          _subagentErrorMessage(e),
          kind: RuyiToastKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _refreshSubagents({String? removedId}) async {
    final client = _currentClient();
    if (client == null) return;
    final seq = ++_subagentRefreshSeq;
    try {
      final subRes = await client.requestJson('GET', '/subagents');
      if (!mounted || seq != _subagentRefreshSeq) return;
      final rawSubagents = subRes['subagents'];
      if (rawSubagents is! List) return;
      final subagents = rawSubagents
          .whereType<Map<Object?, Object?>>()
          .map(
            (e) => SubagentManifestEntry.fromJson(
              e.map((k, v) => MapEntry(k.toString(), v)),
            ),
          )
          .where((entry) => entry.id.isNotEmpty)
          .toList(growable: false);
      setState(() {
        _subagents = subagents;
        _subagentError = null;
        _subagentRuntimeEnabled = subRes['runtimeEnabled'] == true;
        _subagentRuntimeNotice = subRes['runtimeNotice'] is String
            ? subRes['runtimeNotice'] as String
            : '';
      });
    } catch (_) {
      if (!mounted || removedId == null) return;
      setState(() {
        _subagents = _subagents
            .where((item) => item.id != removedId)
            .toList(growable: false);
      });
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
                  context.l10n.pluginsViewHostApiIsNotConnected,
                  style: RuyiTextStyles.body.copyWith(
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  context.l10n.extConnectToTheHostTo,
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
                  context.l10n.extCouldNotLoadExtensions,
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
                  label: Text(context.l10n.retry, style: RuyiTextStyles.label),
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
                context.l10n.extManageUserManifestsForHooks,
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
              onPressed: _saving ? null : () => _editExtension(),
              icon: HugeIcon(
                icon: RuyiIcons.add,
                size: 15,
                color: Theme.of(context).colorScheme.onPrimary,
              ),
              label: Text(
                context.l10n.extAddExtension,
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
              label: context.l10n.pluginsViewAll,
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
              onPressed:
                  _saving ||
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
                context.l10n.extEnableAll,
                style: RuyiTextStyles.caption,
              ),
            ),
            OutlinedButton(
              key: const ValueKey('ext-disable-all'),
              onPressed:
                  _saving ||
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
                context.l10n.extDisableAll,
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
                      context.l10n.extNoExtensionManifests,
                      style: RuyiTextStyles.body.copyWith(
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      context.l10n.extHookAndSkillManifestsTake,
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
                  context.l10n.extNoExtensions((_kindFilter).toString()),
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
        Row(
          children: [
            Expanded(
              child: Text(
                context.l10n.extSubagentManifests,
                style: RuyiTextStyles.body.copyWith(
                  fontWeight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
              ),
            ),
            FilledButton.icon(
              key: const ValueKey('subagent-create-button'),
              onPressed: _saving ? null : () => _editSubagent(),
              icon: HugeIcon(
                icon: RuyiIcons.add,
                size: 15,
                color: Theme.of(context).colorScheme.onPrimary,
              ),
              label: Text(
                context.l10n.subagentCreateTitle,
                style: RuyiTextStyles.label,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          context.l10n.subagentManageHint,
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
                      context.l10n.extCouldNotLoadSubagentManifests,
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
                  context.l10n.extNoSubagentManifestsAddJson,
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
                _SubagentRow(
                  palette: palette,
                  entry: entry,
                  busy: _saving,
                  onEdit: () => _editSubagent(existing: entry),
                  onDelete: () => _deleteSubagent(entry),
                ),
            ],
          ),
      ],
    );
  }
}

