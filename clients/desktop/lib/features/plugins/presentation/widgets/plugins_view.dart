import 'dart:async';

import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/paths/ruyi_paths.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../workbench/domain/entities/workbench_entities.dart';
import '../../../workbench/domain/repositories/workbench_repository.dart';
import '../../../workbench/presentation/widgets/timeline_pane.dart';
import '../../data/local_plugins_service.dart';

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
      } catch (_) {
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
          tr(context, en: 'MCP runtime reloaded', zh: '已重载 MCP 运行时'),
          kind: RuyiToastKind.success,
        );
      }
    } catch (e) {
      if (mounted) {
        RuyiToast.show(
          context,
          '${tr(context, en: 'Reload failed', zh: '重载失败')}: $e',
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
          '${tr(context, en: 'MCP reload failed', zh: 'MCP 重载失败')}: $e',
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
          ? tr(
              context,
              en: 'Connected · ${res['toolCount'] ?? tools.length} tools',
              zh: '连接成功 · ${res['toolCount'] ?? tools.length} 个工具',
            )
          : ((res['error'] as String?) ??
              tr(context, en: 'Connection failed', zh: '连接失败'));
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
        tr(context, en: 'Host API is not connected', zh: '宿主 API 未连接'),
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
      title: tr(context, en: 'Delete skill?', zh: '删除技能？'),
      message: tr(
        context,
        en: 'This removes ~/.ruyi/skills/${s.name}. Only user skills under ~/.ruyi can be deleted here.',
        zh: '将删除 ~/.ruyi/skills/${s.name}。此处仅允许删除 ~/.ruyi 下的用户技能。',
      ),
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
      title: tr(context, en: 'Delete MCP server?', zh: '删除 MCP 服务器？'),
      message: tr(
        context,
        en: 'Remove "${entry.name}" from ~/.ruyi/mcp.json? Running sessions will lose its tools after reload.',
        zh: '将从 ~/.ruyi/mcp.json 移除“${entry.name}”。重载后会话将不再可用其工具。',
      ),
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
        ? tr(context, en: 'Filter skills…', zh: '搜索 Skill…')
        : tr(context, en: 'Filter MCP servers…', zh: '搜索 MCP 服务…');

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
                                      tr(context, en: 'Back to workbench', zh: '返回工作台'),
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
                                          tooltip: tr(context, en: 'Clear search', zh: '清除搜索'),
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
                              ? tr(context, en: 'Reload MCP runtime', zh: '重载 MCP 运行时')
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
                      tr(
                        context,
                        en: 'Extensions: hook / skill runtime enabled; tool / agent are validation previews only. Subagents: agent manifests run through subagent.parallel; the built-in kernel subagent tool still uses its fixed template.',
                        zh: '扩展：hook / skill 运行时已启用，tool / agent 仅配置校验预览；子代理清单已接入 subagent.parallel 运行时；内核内置 subagent 工具仍使用固定模板',
                      ),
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
                          label: tr(context, en: 'All', zh: '全部'),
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
                        tr(
                          context,
                          en: 'Select a skill to inspect its instructions',
                          zh: '选择左侧技能以查看详情',
                        ),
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
                    tooltip: tr(context, en: 'Edit skill', zh: '编辑技能'),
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
                        tr(context, en: 'Path copied', zh: '已复制路径'),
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
                        (false, tr(context, en: 'Preview', zh: '预览')),
                        (true, tr(context, en: 'Source', zh: '源码')),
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
                    tr(
                      context,
                      en: 'MCP runtime is not attached. Changes are saved to ~/.ruyi/mcp.json and take effect after the host starts its MCP runtime.',
                      zh: 'MCP 运行时尚未挂载。配置已保存到 ~/.ruyi/mcp.json，宿主启动 MCP 运行时后生效。',
                    ),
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
                      'connected' => tr(
                          context,
                          en: 'connected · ${liveStatus?.toolCount ?? 0} tools',
                          zh: '已连接 · ${liveStatus?.toolCount ?? 0} 个工具',
                        ),
                      'connecting' => tr(context, en: 'connecting', zh: '连接中'),
                      'error' => tr(context, en: 'error', zh: '错误'),
                      'disabled' => tr(context, en: 'disabled', zh: '已停用'),
                      _ => tr(context, en: 'not attached', zh: '未挂载'),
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
                                tooltip: tr(
                                  context,
                                  en: 'Test connection',
                                  zh: '测试连接',
                                ),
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

class _EditSkillDialog extends StatefulWidget {
  const _EditSkillDialog({
    required this.initialDescription,
    required this.initialBody,
  });

  final String initialDescription;
  final String initialBody;

  @override
  State<_EditSkillDialog> createState() => _EditSkillDialogState();
}

class _EditSkillDialogState extends State<_EditSkillDialog> {
  late final TextEditingController _descCtrl =
      TextEditingController(text: widget.initialDescription);
  late final TextEditingController _bodyCtrl =
      TextEditingController(text: widget.initialBody);

  @override
  void dispose() {
    _descCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr(context, en: 'Edit skill', zh: '编辑技能')),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _descCtrl,
              decoration: InputDecoration(
                labelText: tr(context, en: 'Description', zh: '描述'),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _bodyCtrl,
              minLines: 6,
              maxLines: 12,
              style: context.monoStyle,
              decoration: InputDecoration(
                labelText: tr(
                  context,
                  en: 'Instructions (Markdown)',
                  zh: '指令（Markdown）',
                ),
                isDense: true,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            description: _descCtrl.text.trim(),
            body: _bodyCtrl.text,
          )),
          child: Text(context.l10n.save),
        ),
      ],
    );
  }
}

class _CreateSkillDialog extends StatefulWidget {
  const _CreateSkillDialog({required this.hasWorkspaceRoot});

  final bool hasWorkspaceRoot;

  @override
  State<_CreateSkillDialog> createState() => _CreateSkillDialogState();
}

class _CreateSkillDialogState extends State<_CreateSkillDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  late String _scope = widget.hasWorkspaceRoot ? 'workspace' : 'global';

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.newSkill),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: l10n.skillNameLabel,
                hintText: 'my-skill',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _descCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: l10n.skillDescLabel,
                isDense: true,
              ),
            ),
            const SizedBox(height: 14),
            _PillSegment<String>(
              value: _scope,
              options: [
                if (widget.hasWorkspaceRoot)
                  ('workspace', l10n.skillScopeWorkspace),
                ('global', l10n.skillScopeGlobal),
              ],
              onChanged: (v) => setState(() => _scope = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            if (_nameCtrl.text.trim().isEmpty) return;
            Navigator.of(context).pop((
              name: _nameCtrl.text,
              description: _descCtrl.text,
              scope: _scope,
            ));
          },
          child: Text(l10n.createAction),
        ),
      ],
    );
  }
}

class _McpEditorDialog extends StatefulWidget {
  const _McpEditorDialog({this.existing});

  final McpServerEntry? existing;

  @override
  State<_McpEditorDialog> createState() => _McpEditorDialogState();
}

class _McpEditorDialogState extends State<_McpEditorDialog> {
  late final TextEditingController _nameCtrl =
      TextEditingController(text: widget.existing?.name ?? '');
  late final TextEditingController _cmdCtrl =
      TextEditingController(text: widget.existing?.command ?? '');
  late final TextEditingController _argsCtrl =
      TextEditingController(text: widget.existing?.args.join(' ') ?? '');
  late final TextEditingController _urlCtrl =
      TextEditingController(text: widget.existing?.url ?? '');
  late String _transport = widget.existing?.transport ?? 'stdio';

  @override
  void dispose() {
    _nameCtrl.dispose();
    _cmdCtrl.dispose();
    _argsCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final existing = widget.existing;
    return AlertDialog(
      title: Text(existing == null ? l10n.addMcpServer : l10n.editAction),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              autofocus: existing == null,
              enabled: existing == null,
              decoration: InputDecoration(
                labelText: l10n.mcpNameLabel,
                hintText: 'filesystem',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            _PillSegment<String>(
              value: _transport,
              options: [
                ('stdio', l10n.mcpTransportStdio),
                ('http', l10n.mcpTransportHttp),
              ],
              onChanged: (v) => setState(() => _transport = v),
            ),
            const SizedBox(height: 12),
            if (_transport == 'http')
              TextField(
                controller: _urlCtrl,
                decoration: InputDecoration(
                  labelText: l10n.mcpUrlLabel,
                  hintText: 'http://127.0.0.1:3000/mcp',
                  isDense: true,
                ),
              )
            else ...[
              TextField(
                controller: _cmdCtrl,
                decoration: InputDecoration(
                  labelText: l10n.mcpCommandLabel,
                  hintText: 'npx',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _argsCtrl,
                decoration: InputDecoration(
                  labelText: l10n.mcpArgsLabel,
                  hintText: '-y @modelcontextprotocol/server-filesystem .',
                  isDense: true,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            if (_nameCtrl.text.trim().isEmpty) return;
            if (_transport == 'http' && _urlCtrl.text.trim().isEmpty) return;
            if (_transport != 'http' && _cmdCtrl.text.trim().isEmpty) return;
            Navigator.of(context).pop((
              name: _nameCtrl.text.trim(),
              transport: _transport,
              command: _cmdCtrl.text.trim(),
              argsText: _argsCtrl.text,
              url: _urlCtrl.text.trim(),
            ));
          },
          child: Text(l10n.saveAction),
        ),
      ],
    );
  }
}

class _SkillListRow extends StatefulWidget {
  const _SkillListRow({
    required this.skill,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final SkillEntry skill;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_SkillListRow> createState() => _SkillListRowState();
}

class _SkillListRowState extends State<_SkillListRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final s = widget.skill;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(RuyiRadius.md),
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(RuyiRadius.md),
            hoverColor: Colors.transparent,
            child: AnimatedContainer(
              duration: RuyiMotion.effective(context, RuyiMotion.instant),
              curve: RuyiMotion.curve,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              decoration: BoxDecoration(
                color: widget.selected
                    ? palette.bgSubtle
                    : (_hovered
                        ? palette.bgHover.withValues(alpha: 0.65)
                        : Colors.transparent),
                borderRadius: BorderRadius.circular(RuyiRadius.md),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (!widget.enabled)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: palette.textMuted.withValues(alpha: 0.6),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      Expanded(
                        child: Text(
                          s.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.bodySmall.copyWith(
                            
                            fontWeight: widget.selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: widget.enabled
                                ? (widget.selected
                                    ? palette.textPrimary
                                    : palette.textSecondary)
                                : palette.textMuted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        s.sourceLabel,
                        style: RuyiTextStyles.micro.copyWith(
                          color: palette.textMuted.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                  ),
                  if (s.description.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      s.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.caption.copyWith(
                        
                        height: 1.3,
                        color: palette.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SourceFilterChip extends StatelessWidget {
  const _SourceFilterChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(RuyiRadius.pill),
      child: AnimatedContainer(
        duration: RuyiMotion.effective(context, RuyiMotion.instant),
        curve: RuyiMotion.curve,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? palette.textPrimary : palette.bgSubtle,
          borderRadius: BorderRadius.circular(RuyiRadius.pill),
          border: Border.all(
            color: selected ? palette.textPrimary : palette.borderHairline,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: RuyiTextStyles.micro.copyWith(
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? palette.bgCanvas : palette.textSecondary,
              ),
            ),
            const SizedBox(width: 4),
            Text(
              '$count',
              style: RuyiTextStyles.micro.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
                color: selected
                    ? palette.bgCanvas.withValues(alpha: 0.78)
                    : palette.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PillSegment<T> extends StatelessWidget {
  const _PillSegment({
    required this.value,
    required this.options,
    required this.onChanged,
    this.compact = false,
  });

  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: palette.bgSubtle,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
      ),
      child: Row(
        children: [
          for (final opt in options)
            Expanded(
              child: InkWell(
                onTap: () => onChanged(opt.$1),
                borderRadius: BorderRadius.circular(RuyiRadius.sm),
                child: AnimatedContainer(
                  duration: RuyiMotion.effective(context, RuyiMotion.instant),
                  padding: EdgeInsets.symmetric(vertical: compact ? 4 : 4),
                  decoration: BoxDecoration(
                    color: value == opt.$1
                        ? palette.bgCanvas
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(RuyiRadius.sm),
                    border: value == opt.$1
                        ? Border.all(color: palette.borderHairline)
                        : null,
                    boxShadow:
                        value == opt.$1 ? context.tokens.elevationLow : null,
                  ),
                  child: Text(
                    opt.$2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: (compact ? RuyiTextStyles.micro : RuyiTextStyles.caption)
                        .copyWith(
                      fontWeight:
                          value == opt.$1 ? FontWeight.w600 : FontWeight.w500,
                      color: value == opt.$1
                          ? palette.textPrimary
                          : palette.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CompactIconBtn extends StatelessWidget {
  const _CompactIconBtn({
    required this.tooltip,
    required this.onPressed,
    required this.child,
  });

  final String tooltip;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(RuyiRadius.sm),
          hoverColor: palette.bgHover,
          child: SizedBox(
            width: 28,
            height: 28,
            child: Center(child: child),
          ),
        ),
      ),
    );
  }
}

class _PluginNavItem extends StatelessWidget {
  const _PluginNavItem({
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final List<List<dynamic>> icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: selected ? palette.bgSubtle : Colors.transparent,
      borderRadius: BorderRadius.circular(RuyiRadius.md),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        hoverColor: palette.bgHover.withValues(alpha: 0.65),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7.5),
          child: Row(
            children: [
              HugeIcon(
                icon: icon,
                size: 15.5,
                color: selected ? palette.textPrimary : palette.textSecondary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.bodySmall.copyWith(
                    
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? palette.textPrimary : palette.textSecondary,
                  ),
                ),
              ),
              Text(
                '$count',
                style: RuyiTextStyles.caption.copyWith(
                  
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: palette.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
