import 'dart:async';

import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/paths/ruyi_paths.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../workbench/domain/entities/workbench_entities.dart';
import '../../../workbench/domain/repositories/workbench_repository.dart';
import '../../../workbench/presentation/widgets/timeline_pane.dart';
import '../../data/local_plugins_service.dart';

part 'plugins_view_dialogs.dart';
part 'plugins_view_widgets.dart';

enum _PluginsSection {
  skills,
  mcp,
}

class PluginsView extends StatefulWidget {
  const PluginsView({
    super.key,
    required this.workspaceRoot,
    this.service = const LocalPluginsService(),
    this.onClose,
  });

  final String workspaceRoot;
  final LocalPluginsService service;
  final VoidCallback? onClose;

  @override
  State<PluginsView> createState() => _PluginsViewState();
}

class _PluginsViewState extends State<PluginsView> {
  final TextEditingController _searchCtrl = TextEditingController();
  _PluginsSection _active = _PluginsSection.skills;
  String _query = '';
  String _sourceFilter = 'all';
  bool _showRawSource = false;
  bool _loading = true;
  List<SkillEntry> _skills = const <SkillEntry>[];
  List<McpServerEntry> _servers = const <McpServerEntry>[];
  bool _mcpRuntimeAttached = false;
  Map<String, McpServerStatusEntity> _mcpStatusByName = const {};
  SkillEntry? _selectedSkill;
  final Map<String, ({bool ok, String message})> _testResults =
      <String, ({bool ok, String message})>{};
  final Set<String> _testing = <String>{};
  bool _reloadingMcp = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void didUpdateWidget(covariant PluginsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspaceRoot != widget.workspaceRoot) {
      _reload();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final (skills, servers) = await (
      widget.service.loadSkills(workspaceRoot: widget.workspaceRoot),
      widget.service.loadMcpServers(),
    ).wait;
    if (!mounted) return;
    var runtimeAttached = false;
    final statusMap = <String, McpServerStatusEntity>{};
    if (sl.isRegistered<WorkbenchRepository>()) {
      try {
        final live = await sl<WorkbenchRepository>().listMcpServers();
        runtimeAttached = live.runtimeAttached;
        for (final st in live.servers) {
          statusMap[st.name] = st;
        }
      } catch (e, st) {
        AppLogger.warn('plugins.listMcpServers', 'ignored error', error: e, stackTrace: st);
        // Offline or older host: keep local config view with honest unattached badge.
      }
    }
    if (!mounted) return;
    setState(() {
      _skills = skills;
      _servers = servers;
      _mcpRuntimeAttached = runtimeAttached;
      _mcpStatusByName = statusMap;
      if (_sourceFilter != 'all' &&
          !skills.any((s) => s.sourceLabel == _sourceFilter)) {
        _sourceFilter = 'all';
      }
      SkillEntry? match;
      if (_selectedSkill != null) {
        for (final s in skills) {
          if (s.skillFilePath == _selectedSkill!.skillFilePath) {
            match = s;
            break;
          }
        }
      }
      _selectedSkill = match ?? (skills.isNotEmpty ? skills.first : null);
      _loading = false;
    });
  }

  bool get _apiAvailable {
    if (!sl.isRegistered<RuyiApiClientManager>()) return false;
    try {
      sl<RuyiApiClientManager>().requireClient();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _reloadMcpRuntime() async {
    if (_reloadingMcp) return;
    setState(() => _reloadingMcp = true);
    try {
      if (_apiAvailable) {
        await sl<RuyiApiClientManager>().requireClient().requestJson(
              'POST',
              '/mcp/reload',
              timeout: const Duration(seconds: 15),
            );
      }
      await _reload();
      if (mounted) {
        RuyiToast.show(
          context,
          context.l10n.pluginsViewMcpRuntimeReloaded,
          kind: RuyiToastKind.success,
        );
      }
    } catch (e) {
      if (mounted) {
        RuyiToast.show(
          context,
          '${context.l10n.pluginsViewReloadFailed}: $e',
          kind: RuyiToastKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => _reloadingMcp = false);
    }
  }

  Future<void> _syncRuntimeAfterConfigChange() async {
    try {
      if (_apiAvailable) {
        await sl<RuyiApiClientManager>().requireClient().requestJson(
              'POST',
              '/mcp/reload',
              timeout: const Duration(seconds: 15),
            );
      }
    } catch (e) {
      if (mounted) {
        RuyiToast.show(
          context,
          '${context.l10n.pluginsViewMcpReloadFailed}: $e',
          kind: RuyiToastKind.error,
        );
      }
    }
    await _reload();
  }

  Future<void> _testMcpServer(String name) async {
    if (_testing.contains(name) || !_apiAvailable) return;
    setState(() {
      _testing.add(name);
      _testResults.remove(name);
    });
    try {
      final res = await sl<RuyiApiClientManager>().requireClient().requestJson(
            'POST',
            '/mcp/servers/${Uri.encodeComponent(name)}/test',
            timeout: const Duration(seconds: 15),
          );
      if (!mounted) return;
      final ok = res['ok'] == true;
      final tools = res['tools'] is List
          ? (res['tools'] as List).map((e) => e.toString()).toList()
          : const <String>[];
      final message = ok
          ? context.l10n.pluginsViewConnectedTools('${res['toolCount'] ?? tools.length}')
          : ((res['error'] as String?) ??
              context.l10n.pluginsViewConnectionFailed);
      setState(() {
        _testing.remove(name);
        _testResults[name] = (ok: ok, message: message);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing.remove(name);
        _testResults[name] = (ok: false, message: e.toString());
      });
    }
  }

  bool _skillEnabled(SkillEntry s) {
    final raw = s.content;
    final m = RegExp(
      r'^\s*disabled:\s*(true|yes|1)\s*$',
      caseSensitive: false,
      multiLine: true,
    ).firstMatch(raw);
    if (m != null) return false;
    final e = RegExp(
      r'^\s*enabled:\s*(false|no|0)\s*$',
      caseSensitive: false,
      multiLine: true,
    ).firstMatch(raw);
    return e == null;
  }

  Future<void> _toggleSkill(SkillEntry s, bool enabled) async {
    if (!_apiAvailable) {
      RuyiToast.show(
        context,
        context.l10n.pluginsViewHostApiIsNotConnected,
        kind: RuyiToastKind.error,
      );
      return;
    }
    try {
      await sl<RuyiApiClientManager>().requireClient().requestJson(
            'POST',
            '/skills/enabled',
            body: <String, dynamic>{'path': s.skillFilePath, 'enabled': enabled},
          );
      await _reload();
    } catch (e) {
      if (mounted) {
        RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
      }
    }
  }

  Future<void> _editSkill(SkillEntry s) async {
    final result = await showDialog<({String description, String body})>(
      context: context,
      builder: (_) => _EditSkillDialog(
        initialDescription: s.description,
        initialBody: _skillBody(s.content),
      ),
    );
    if (result != null && mounted) {
      try {
        if (!_apiAvailable) throw StateError('Host API is not connected');
        await sl<RuyiApiClientManager>().requireClient().requestJson(
              'PUT',
              '/skills/${Uri.encodeComponent(s.name)}',
              body: <String, dynamic>{
                'description': result.description,
                'body': result.body,
                'enabled': _skillEnabled(s),
                'path': s.skillFilePath,
                if (widget.workspaceRoot.isNotEmpty) 'root': widget.workspaceRoot,
              },
            );
        await _reload();
      } catch (e) {
        if (mounted) {
          RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
        }
      }
    }
  }

  Future<void> _deleteSkill(SkillEntry s) async {
    final ok = await showRuyiConfirmDialog(
      context,
      title: context.l10n.pluginsViewDeleteSkill,
      message: context.l10n.pluginsViewThisRemovesRuyiSkillsOnly((s.name).toString()),
      confirmLabel: context.l10n.deleteAction,
      danger: true,
    );
    if (!ok || !mounted) return;
    try {
      if (!_apiAvailable) throw StateError('Host API is not connected');
      final query = Uri(queryParameters: {'path': s.skillFilePath}).query;
      await sl<RuyiApiClientManager>().requireClient().requestJson(
            'DELETE',
            '/skills/${Uri.encodeComponent(s.name)}?$query',
          );
      await _reload();
    } catch (e) {
      if (mounted) {
        RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
      }
    }
  }

  static String _skillBody(String raw) {
    final norm = raw.replaceAll('\r\n', '\n');
    if (!norm.startsWith('---\n')) return norm.trim();
    final idx = norm.indexOf('\n---', 4);
    if (idx < 0) return norm.trim();
    return norm.substring(idx + 4).trim();
  }

  Future<void> _openCreateSkill() async {
    final result = await showDialog<({String name, String description, String scope})>(
      context: context,
      builder: (_) => _CreateSkillDialog(
        hasWorkspaceRoot: widget.workspaceRoot.isNotEmpty,
      ),
    );
    if (result != null) {
      final isWorkspace =
          result.scope == 'workspace' && widget.workspaceRoot.isNotEmpty;
      final targetRoot = isWorkspace
          ? RuyiPaths.workspaceSkillsDir(widget.workspaceRoot)
          : RuyiPaths.globalSkillsDir();
      final skill = await widget.service.createSkill(
        name: result.name,
        description: result.description,
        targetRootDir: targetRoot,
        sourceLabel: isWorkspace ? 'workspace' : '~/.ruyi',
      );
      await _reload();
      if (mounted) {
        setState(() => _selectedSkill = skill);
      }
    }
  }

  Future<void> _openMcpEditor({McpServerEntry? existing}) async {
    final result = await showDialog<
        ({
          String name,
          String transport,
          String command,
          String argsText,
          String url,
        })>(
      context: context,
      builder: (_) => _McpEditorDialog(existing: existing),
    );
    if (result != null) {
      final parsedArgs = result.argsText
          .trim()
          .split(RegExp(r'\s+'))
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
      final nextEntry = McpServerEntry(
        name: result.name,
        transport: result.transport,
        command: result.transport == 'http' ? '' : result.command,
        args: result.transport == 'http' ? const <String>[] : parsedArgs,
        url: result.transport == 'http' ? result.url : '',
        enabled: existing?.enabled ?? true,
      );
      final nextList = <McpServerEntry>[
        for (final s in _servers)
          if (s.name != nextEntry.name) s,
        nextEntry,
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      await widget.service.saveMcpServers(nextList);
      await _syncRuntimeAfterConfigChange();
    }
  }

  Future<void> _toggleMcp(McpServerEntry entry, bool enabled) async {
    final nextList = <McpServerEntry>[
      for (final s in _servers)
        if (s.name == entry.name)
          McpServerEntry(
            name: s.name,
            transport: s.transport,
            command: s.command,
            args: s.args,
            url: s.url,
            enabled: enabled,
          )
        else
          s,
    ];
    setState(() => _servers = nextList);
    await widget.service.saveMcpServers(nextList);
    await _syncRuntimeAfterConfigChange();
  }

  Future<void> _deleteMcp(McpServerEntry entry) async {
    final ok = await showRuyiConfirmDialog(
      context,
      title: context.l10n.pluginsViewDeleteMcpServer,
      message: context.l10n.pluginsViewRemoveFromRuyiMcpJson((entry.name).toString()),
      confirmLabel: context.l10n.deleteAction,
      danger: true,
    );
    if (!ok || !mounted) return;
    final nextList = _servers.where((s) => s.name != entry.name).toList();
    setState(() => _servers = nextList);
    await widget.service.saveMcpServers(nextList);
    await _syncRuntimeAfterConfigChange();
  }

  Future<void> _copyText(String text, String message) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    RuyiToast.show(context, message, kind: RuyiToastKind.success);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final q = _query.trim().toLowerCase();

    final sourceCounts = <String, int>{};
    for (final s in _skills) {
      sourceCounts[s.sourceLabel] = (sourceCounts[s.sourceLabel] ?? 0) + 1;
    }
    final orderedSources = sourceCounts.keys.toList()..sort();

    final filteredSkills = _skills.where((s) {
      if (_sourceFilter != 'all' && s.sourceLabel != _sourceFilter) return false;
      if (q.isEmpty) return true;
      return s.name.toLowerCase().contains(q) ||
          s.description.toLowerCase().contains(q) ||
          s.sourceLabel.toLowerCase().contains(q);
    }).toList(growable: false);

    final filteredServers = q.isEmpty
        ? _servers
        : _servers
            .where(
              (s) =>
                  s.name.toLowerCase().contains(q) ||
                  s.displayTarget.toLowerCase().contains(q),
            )
            .toList(growable: false);

    SkillEntry? activeSkill = _selectedSkill;
    if (activeSkill != null &&
        !filteredSkills.any((s) => s.skillFilePath == activeSkill!.skillFilePath)) {
      activeSkill = filteredSkills.isNotEmpty ? filteredSkills.first : null;
    } else if (activeSkill == null && filteredSkills.isNotEmpty) {
      activeSkill = filteredSkills.first;
    }

    final searchHint = _active == _PluginsSection.skills
        ? context.l10n.pluginsViewFilterSkills
        : context.l10n.pluginsViewFilterMcpServers;

    return ColoredBox(
      color: palette.bgSidebar,
      child: Row(
        children: [
          // Left navigation matching SessionsSidebar width & calm surface.
          SizedBox(
            width: 240,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.onClose != null)
                        Material(
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(RuyiRadius.md),
                          child: InkWell(
                            onTap: widget.onClose,
                            borderRadius: BorderRadius.circular(RuyiRadius.md),
                            hoverColor: palette.bgHover,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                              child: Row(
                                children: [
                                  HugeIcon(
                                    icon: RuyiIcons.arrowLeft,
                                    size: 15.5,
                                    color: palette.textSecondary,
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      context.l10n.pluginsViewBackToWorkbench,
                                      overflow: TextOverflow.ellipsis,
                                      maxLines: 1,
                                      style: RuyiTextStyles.bodySmall.copyWith(
                                        fontWeight: FontWeight.w500,
                                        color: palette.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                        child: Text(
                          l10n.pluginsTitle,
                          style: RuyiTextStyles.micro.copyWith(
                            
                            letterSpacing: 0.4,
                            fontWeight: FontWeight.w600,
                            color: palette.textMuted,
                          ),
                        ),
                      ),
                      _PluginNavItem(
                        icon: RuyiIcons.magic,
                        label: l10n.skillsTab,
                        count: _skills.length,
                        selected: _active == _PluginsSection.skills,
                        onTap: () => setState(() {
                          _active = _PluginsSection.skills;
                        }),
                      ),
                      const SizedBox(height: 2),
                      _PluginNavItem(
                        icon: RuyiIcons.plugin,
                        label: l10n.mcpTab,
                        count: _servers.length,
                        selected: _active == _PluginsSection.mcp,
                        onTap: () => setState(() {
                          _active = _PluginsSection.mcp;
                        }),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
              ],
            ),
          ),
          // Right floating rounded card matching WorkbenchPage.
          Expanded(
            child: Container(
              margin: const EdgeInsets.fromLTRB(0, 0, 8, 8),
              decoration: BoxDecoration(
                color: palette.bgCanvas,
                borderRadius: BorderRadius.circular(RuyiRadius.xl),
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(RuyiRadius.xl),
                border: Border.all(color: palette.borderHairline),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Row(
                      children: [
                        Text(
                          _active == _PluginsSection.skills
                              ? l10n.skillsTab
                              : l10n.mcpTab,
                          style: RuyiTextStyles.section.copyWith(
                            
                            fontWeight: FontWeight.w600,
                            color: palette.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: palette.bgSubtle,
                            borderRadius: BorderRadius.circular(RuyiRadius.pill),
                          ),
                          child: Text(
                            _active == _PluginsSection.skills
                                ? '${filteredSkills.length}'
                                : '${filteredServers.length}',
                            style: RuyiTextStyles.caption.copyWith(
                              
                              fontWeight: FontWeight.w500,
                              fontFeatures: const [FontFeature.tabularFigures()],
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                        const Spacer(),
                        Flexible(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 260),
                            child: SizedBox(
                              height: 30,
                              child: TextField(
                                controller: _searchCtrl,
                                onChanged: (v) => setState(() => _query = v),
                                style: RuyiTextStyles.label.copyWith(
                                  
                                  color: palette.textPrimary,
                                ),
                                decoration: InputDecoration(
                                  hintText: searchHint,
                                  isDense: true,
                                  prefixIcon: Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: HugeIcon(
                                      icon: RuyiIcons.search,
                                      size: 14,
                                      color: palette.textMuted,
                                    ),
                                  ),
                                  prefixIconConstraints: const BoxConstraints(
                                    minWidth: 28,
                                    minHeight: 28,
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 6,
                                  ),
                                  suffixIcon: _query.isNotEmpty
                                      ? IconButton(
                                          tooltip: context.l10n.pluginsViewClearSearch,
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(
                                            minWidth: 24,
                                            minHeight: 24,
                                          ),
                                          icon: HugeIcon(
                                            icon: RuyiIcons.close,
                                            size: 13,
                                            color: palette.textMuted,
                                          ),
                                          onPressed: () {
                                            _searchCtrl.clear();
                                            setState(() => _query = '');
                                          },
                                        )
                                      : null,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _CompactIconBtn(
                          tooltip: _active == _PluginsSection.mcp
                              ? context.l10n.pluginsViewReloadMcpRuntime
                              : l10n.refreshAction,
                          onPressed: (_active == _PluginsSection.mcp && _apiAvailable)
                              ? _reloadMcpRuntime
                              : _reload,
                          child: _reloadingMcp
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 1.7),
                                )
                              : HugeIcon(
                                  icon: RuyiIcons.refresh,
                                  size: 15.5,
                                  color: palette.textSecondary,
                                ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 30),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(RuyiRadius.md),
                            ),
                            textStyle: RuyiTextStyles.sectionHeader.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          onPressed: _active == _PluginsSection.skills
                              ? _openCreateSkill
                              : () => _openMcpEditor(),
                          icon: HugeIcon(
                            icon: RuyiIcons.add,
                            size: 14,
                            color: Theme.of(context).colorScheme.onPrimary,
                          ),
                          label: Text(
                            _active == _PluginsSection.skills
                                ? l10n.newSkill
                                : l10n.addMcpServer,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(
                    height: 1,
                    color: palette.borderHairline.withValues(alpha: 0.7),
                  ),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    color: palette.bgSubtle,
                    child: Text(
                      context.l10n.pluginsViewExtensionsHookSkillRuntimeEnabled,
                      style: RuyiTextStyles.label.copyWith(
                        
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                  Expanded(
                    child: _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _active == _PluginsSection.skills
                            ? _buildSkillsBody(
                                palette,
                                l10n,
                                filteredSkills,
                                activeSkill,
                                orderedSources,
                                sourceCounts,
                              )
                            : _buildMcpBody(palette, l10n, filteredServers),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSkillsBody(
    RuyiPalette palette,
    AppLocalizations l10n,
    List<SkillEntry> skills,
    SkillEntry? activeSkill,
    List<String> orderedSources,
    Map<String, int> sourceCounts,
  ) {
    return Row(
      children: [
        // Left master list pane.
        SizedBox(
          width: 316,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (orderedSources.length > 1)
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _SourceFilterChip(
                          label: context.l10n.pluginsViewAll,
                          count: _skills.length,
                          selected: _sourceFilter == 'all',
                          onTap: () => setState(() => _sourceFilter = 'all'),
                        ),
                        for (final src in orderedSources) ...[
                          const SizedBox(width: 6),
                          _SourceFilterChip(
                            label: src,
                            count: sourceCounts[src] ?? 0,
                            selected: _sourceFilter == src,
                            onTap: () => setState(() => _sourceFilter = src),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: skills.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            l10n.noSkillsFound,
                            textAlign: TextAlign.center,
                            style: RuyiTextStyles.bodySmall.copyWith(
                              
                              color: palette.textMuted,
                            ),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(8, 6, 8, 12),
                        itemCount: skills.length,
                        itemBuilder: (_, idx) {
                          final s = skills[idx];
                          final selected =
                              activeSkill?.skillFilePath == s.skillFilePath;
                          final enabled = _skillEnabled(s);
                          return _SkillListRow(
                            skill: s,
                            selected: selected,
                            enabled: enabled,
                            onTap: () => setState(() => _selectedSkill = s),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
        VerticalDivider(
          width: 1,
          color: palette.borderHairline.withValues(alpha: 0.7),
        ),
        // Right detail pane.
        Expanded(
          child: activeSkill == null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      HugeIcon(
                        icon: RuyiIcons.magic,
                        size: 28,
                        color: palette.textMuted.withValues(alpha: 0.6),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        context.l10n.pluginsViewSelectASkillToInspect,
                        style: RuyiTextStyles.bodySmall.copyWith(
                          
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                )
              : _buildSkillDetail(palette, l10n, activeSkill),
        ),
      ],
    );
  }

  Widget _buildSkillDetail(
    RuyiPalette palette,
    AppLocalizations l10n,
    SkillEntry skill,
  ) {
    final enabled = _skillEnabled(skill);
    final body = _skillBody(skill.content);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 16, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            skill.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RuyiTextStyles.section.copyWith(
                              
                              fontWeight: FontWeight.w600,
                              color: enabled
                                  ? palette.textPrimary
                                  : palette.textMuted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: palette.bgSubtle,
                            borderRadius: BorderRadius.circular(RuyiRadius.sm),
                          ),
                          child: Text(
                            skill.sourceLabel,
                            style: RuyiTextStyles.micro.copyWith(
                              
                              fontWeight: FontWeight.w500,
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Transform.scale(
                    scale: 0.78,
                    child: Switch(
                      value: enabled,
                      onChanged: (v) => _toggleSkill(skill, v),
                    ),
                  ),
                  _CompactIconBtn(
                    tooltip: context.l10n.pluginsViewEditSkill,
                    onPressed: () => _editSkill(skill),
                    child: HugeIcon(
                      icon: RuyiIcons.edit,
                      size: 15,
                      color: palette.textSecondary,
                    ),
                  ),
                  if (skill.sourceLabel == '~/.ruyi')
                    _CompactIconBtn(
                      tooltip: context.l10n.deleteAction,
                      onPressed: () => _deleteSkill(skill),
                      child: HugeIcon(
                        icon: RuyiIcons.delete,
                        size: 15,
                        color: palette.error.withValues(alpha: 0.85),
                      ),
                    ),
                  _CompactIconBtn(
                    tooltip: l10n.revealInFinder,
                    onPressed: () =>
                        MacosBridge.revealInFinder(skill.directoryPath),
                    child: HugeIcon(
                      icon: RuyiIcons.folderOpen,
                      size: 15,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => _copyText(
                        skill.skillFilePath,
                        context.l10n.pluginsViewPathCopied,
                      ),
                      borderRadius: BorderRadius.circular(RuyiRadius.xs),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 1),
                        child: Text(
                          skill.skillFilePath,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.caption.copyWith(
                            
                            fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                            color: palette.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 116,
                    child: _PillSegment<bool>(
                      value: _showRawSource,
                      compact: true,
                      options: [
                        (false, context.l10n.pluginsViewPreview),
                        (true, context.l10n.pluginsViewSource),
                      ],
                      onChanged: (v) => setState(() => _showRawSource = v),
                    ),
                  ),
                ],
              ),
              if (skill.description.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: palette.bgSubtle.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(RuyiRadius.md),
                  ),
                  child: Text(
                    skill.description,
                    style: RuyiTextStyles.bodySmall.copyWith(
                      
                      height: 1.5,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Divider(
          height: 1,
          color: palette.borderHairline.withValues(alpha: 0.7),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
            child: _showRawSource
                ? Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: palette.bgCode,
                      borderRadius: BorderRadius.circular(RuyiRadius.md),
                      border: Border.all(
                        color: palette.borderHairline.withValues(alpha: 0.8),
                      ),
                    ),
                    child: SelectableText(
                      skill.content,
                      style: RuyiTextStyles.mono.copyWith(
                        
                        height: 1.55,
                        fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                        color: palette.textPrimary,
                      ),
                    ),
                  )
                : FormattedMarkdownBody(
                    body: body.isNotEmpty ? body : skill.content,
                    parseFences: true,
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildMcpBody(
    RuyiPalette palette,
    AppLocalizations l10n,
    List<McpServerEntry> servers,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_mcpRuntimeAttached)
          Container(
            margin: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: palette.warningBg,
              borderRadius: BorderRadius.circular(RuyiRadius.md),
              border: Border.all(
                color: palette.warningBorder.withValues(alpha: 0.6),
              ),
            ),
            child: Row(
              children: [
                HugeIcon(
                  icon: RuyiIcons.info,
                  size: 15,
                  color: palette.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.l10n.pluginsViewMcpRuntimeIsNotAttached,
                    style: RuyiTextStyles.label.copyWith( color: palette.textPrimary),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: servers.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      HugeIcon(
                        icon: RuyiIcons.plugin,
                        size: 30,
                        color: palette.textMuted.withValues(alpha: 0.65),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        l10n.noMcpServersConfigured,
                        style: RuyiTextStyles.body.copyWith(
                          
                          color: palette.textMuted,
                        ),
                      ),
                      const SizedBox(height: 14),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 32),
                          side: BorderSide(color: palette.borderHairline),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(RuyiRadius.md),
                          ),
                        ),
                        onPressed: () => _openMcpEditor(),
                        icon: HugeIcon(
                          icon: RuyiIcons.add,
                          size: 14,
                          color: palette.textPrimary,
                        ),
                        label: Text(
                          l10n.addMcpServer,
                          style: RuyiTextStyles.label.copyWith(
                            
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(20),
                  itemCount: servers.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final s = servers[idx];
                    final liveStatus = _mcpStatusByName[s.name];
                    final status = !s.enabled
                        ? 'disabled'
                        : (liveStatus?.status ?? 'configured_unattached');
                    final badgeLabel = switch (status) {
                      'connected' => context.l10n.pluginsViewConnectedTools((liveStatus?.toolCount ?? 0).toString()),
                      'connecting' => context.l10n.pluginsViewConnecting,
                      'error' => context.l10n.pluginsViewError,
                      'disabled' => context.l10n.pluginsViewDisabled,
                      _ => context.l10n.pluginsViewNotAttached,
                    };
                    final badgeColor = switch (status) {
                      'connected' => palette.success,
                      'connecting' => palette.blue,
                      'error' => palette.error,
                      'disabled' => palette.textMuted,
                      _ => palette.warning,
                    };
                    final testResult = _testResults[s.name];
                    final isTesting = _testing.contains(s.name);
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 780),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: palette.bgSubtle.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(RuyiRadius.md),
                            border: Border.all(
                              color: palette.borderHairline.withValues(alpha: 0.8),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            s.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: RuyiTextStyles.body.copyWith(
                                              
                                              fontWeight: FontWeight.w600,
                                              color: s.enabled
                                                  ? palette.textPrimary
                                                  : palette.textMuted,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: palette.bgCanvas,
                                            borderRadius:
                                                BorderRadius.circular(RuyiRadius.xs),
                                            border: Border.all(
                                              color: palette.borderHairline,
                                            ),
                                          ),
                                          child: Text(
                                            s.transport,
                                            style: RuyiTextStyles.micro.copyWith(
                                              fontFamily: RuyiTextStyles.monoFamily,
                                              fontFamilyFallback: RuyiTextStyles.monoFallback,
                                              color: palette.textMuted,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: badgeColor.withValues(alpha: 0.12),
                                            borderRadius:
                                                BorderRadius.circular(RuyiRadius.xs),
                                            border: Border.all(
                                              color: badgeColor.withValues(alpha: 0.25),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Container(
                                                width: 5,
                                                height: 5,
                                                decoration: BoxDecoration(
                                                  color: badgeColor,
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                badgeLabel,
                                                style: RuyiTextStyles.micro.copyWith(
                                                  fontWeight: FontWeight.w500,
                                                  color: badgeColor,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      s.displayTarget,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: RuyiTextStyles.caption.copyWith(
                                        
                                        fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                                        color: palette.textSecondary,
                                      ),
                                    ),
                                    if ((liveStatus?.error ?? '').isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          liveStatus!.error,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: RuyiTextStyles.caption.copyWith(
                                            
                                            color: palette.error,
                                          ),
                                        ),
                                      ),
                                    if (testResult != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Row(
                                          children: [
                                            HugeIcon(
                                              icon: testResult.ok
                                                  ? RuyiIcons.statusSuccess
                                                  : RuyiIcons.error,
                                              size: 12.5,
                                              color: testResult.ok
                                                  ? palette.success
                                                  : palette.error,
                                            ),
                                            const SizedBox(width: 4),
                                            Expanded(
                                              child: Text(
                                                testResult.message,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: RuyiTextStyles.caption.copyWith(
                                                  
                                                  color: testResult.ok
                                                      ? palette.success
                                                      : palette.error,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              _CompactIconBtn(
                                tooltip: context.l10n.testConnection,
                                onPressed:
                                    isTesting ? null : () => _testMcpServer(s.name),
                                child: isTesting
                                    ? const SizedBox(
                                        width: 13,
                                        height: 13,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 1.6,
                                        ),
                                      )
                                    : HugeIcon(
                                        icon: RuyiIcons.connected,
                                        size: 15,
                                        color: palette.textSecondary,
                                      ),
                              ),
                              Transform.scale(
                                scale: 0.78,
                                child: Switch(
                                  value: s.enabled,
                                  onChanged: (v) => _toggleMcp(s, v),
                                ),
                              ),
                              _CompactIconBtn(
                                tooltip: l10n.editAction,
                                onPressed: () => _openMcpEditor(existing: s),
                                child: HugeIcon(
                                  icon: RuyiIcons.edit,
                                  size: 15,
                                  color: palette.textSecondary,
                                ),
                              ),
                              _CompactIconBtn(
                                tooltip: l10n.deleteAction,
                                onPressed: () => _deleteMcp(s),
                                child: HugeIcon(
                                  icon: RuyiIcons.delete,
                                  size: 15,
                                  color: palette.error.withValues(alpha: 0.8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        Divider(
          height: 1,
          color: palette.borderHairline.withValues(alpha: 0.7),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.mcpConfigHint,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.caption.copyWith(
                    
                    fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                    color: palette.textMuted,
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => MacosBridge.revealInFinder(
                  LocalPluginsService.mcpConfigPath,
                ),
                child: Text(
                  l10n.revealInFinder,
                  style: RuyiTextStyles.caption,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

