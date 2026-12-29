import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../core/paths/ruyi_paths.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../workbench/domain/entities/workbench_entities.dart';
import '../../../workbench/domain/repositories/workbench_repository.dart';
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
    final results = await Future.wait<Object>([
      widget.service.loadSkills(workspaceRoot: widget.workspaceRoot),
      widget.service.loadMcpServers(),
    ]);
    if (!mounted) return;
    final skills = results[0] as List<SkillEntry>;
    final servers = results[1] as List<McpServerEntry>;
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
      if (_selectedSkill != null) {
        SkillEntry? match;
        for (final s in skills) {
          if (s.skillFilePath == _selectedSkill!.skillFilePath) {
            match = s;
            break;
          }
        }
        _selectedSkill = match;
      }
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
          ? tr(context,
              en: 'Connected · ${res['toolCount'] ?? tools.length} tools',
              zh: '连接成功 · ${res['toolCount'] ?? tools.length} 个工具')
          : ((res['error'] as String?) ?? tr(context, en: 'Connection failed', zh: '连接失败'));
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
    final m = RegExp(r'^\s*disabled:\s*(true|yes|1)\s*$', caseSensitive: false, multiLine: true)
        .firstMatch(raw);
    if (m != null) return false;
    final e = RegExp(r'^\s*enabled:\s*(false|no|0)\s*$', caseSensitive: false, multiLine: true)
        .firstMatch(raw);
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
    final descCtrl = TextEditingController(text: s.description);
    final bodyCtrl = TextEditingController(text: _skillBody(s.content));
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(context, en: 'Edit skill', zh: '编辑技能')),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: descCtrl,
                decoration: InputDecoration(
                  labelText: tr(context, en: 'Description', zh: '描述'),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: bodyCtrl,
                minLines: 6,
                maxLines: 12,
                style: const TextStyle(fontFamily: 'Menlo', fontSize: 12),
                decoration: InputDecoration(
                  labelText: tr(context, en: 'Instructions (Markdown)', zh: '指令（Markdown）'),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(context.l10n.save),
          ),
        ],
      ),
    );
    if (saved == true && mounted) {
      try {
        if (!_apiAvailable) throw StateError('Host API is not connected');
        await sl<RuyiApiClientManager>().requireClient().requestJson(
              'PUT',
              '/skills/${Uri.encodeComponent(s.name)}',
              body: <String, dynamic>{
                'description': descCtrl.text.trim(),
                'body': bodyCtrl.text,
                'enabled': _skillEnabled(s),
                'path': s.skillFilePath,
                if (widget.workspaceRoot.isNotEmpty) 'root': widget.workspaceRoot,
              },
            );
        await _reload();
      } catch (e) {
        if (mounted) RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
      }
    }
    descCtrl.dispose();
    bodyCtrl.dispose();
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
      if (mounted) RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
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
    final l10n = context.l10n;
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    var scope = widget.workspaceRoot.isNotEmpty ? 'workspace' : 'global';

    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(l10n.newSkill),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: l10n.skillNameLabel,
                    hintText: 'my-skill',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: l10n.skillDescLabel,
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 14),
                SegmentedButton<String>(
                  segments: [
                    if (widget.workspaceRoot.isNotEmpty)
                      ButtonSegment(
                        value: 'workspace',
                        label: Text(l10n.skillScopeWorkspace),
                      ),
                    ButtonSegment(
                      value: 'global',
                      label: Text(l10n.skillScopeGlobal),
                    ),
                  ],
                  selected: <String>{scope},
                  onSelectionChanged: (sel) {
                    if (sel.isNotEmpty) {
                      setDialogState(() => scope = sel.first);
                    }
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty) return;
                Navigator.of(ctx).pop(true);
              },
              child: Text(l10n.createAction),
            ),
          ],
        ),
      ),
    );
    if (created == true) {
      final isWorkspace = scope == 'workspace' && widget.workspaceRoot.isNotEmpty;
      final targetRoot = isWorkspace
          ? RuyiPaths.workspaceSkillsDir(widget.workspaceRoot)
          : RuyiPaths.globalSkillsDir();
      final skill = await widget.service.createSkill(
        name: nameCtrl.text,
        description: descCtrl.text,
        targetRootDir: targetRoot,
        sourceLabel: isWorkspace ? 'workspace' : '~/.ruyi',
      );
      await _reload();
      if (mounted) {
        setState(() => _selectedSkill = skill);
      }
    }
    nameCtrl.dispose();
    descCtrl.dispose();
  }

  Future<void> _openMcpEditor({McpServerEntry? existing}) async {
    final l10n = context.l10n;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final cmdCtrl = TextEditingController(text: existing?.command ?? '');
    final argsCtrl = TextEditingController(text: existing?.args.join(' ') ?? '');
    final urlCtrl = TextEditingController(text: existing?.url ?? '');
    var transport = existing?.transport ?? 'stdio';

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? l10n.addMcpServer : l10n.editAction),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: existing == null,
                  enabled: existing == null,
                  decoration: InputDecoration(
                    labelText: l10n.mcpNameLabel,
                    hintText: 'filesystem',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(
                      value: 'stdio',
                      label: Text(l10n.mcpTransportStdio),
                    ),
                    ButtonSegment(
                      value: 'http',
                      label: Text(l10n.mcpTransportHttp),
                    ),
                  ],
                  selected: <String>{transport},
                  onSelectionChanged: (sel) {
                    if (sel.isNotEmpty) {
                      setDialogState(() => transport = sel.first);
                    }
                  },
                ),
                const SizedBox(height: 12),
                if (transport == 'http')
                  TextField(
                    controller: urlCtrl,
                    decoration: InputDecoration(
                      labelText: l10n.mcpUrlLabel,
                      hintText: 'http://127.0.0.1:3000/mcp',
                      isDense: true,
                    ),
                  )
                else ...[
                  TextField(
                    controller: cmdCtrl,
                    decoration: InputDecoration(
                      labelText: l10n.mcpCommandLabel,
                      hintText: 'npx',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: argsCtrl,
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
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty) return;
                if (transport == 'http' && urlCtrl.text.trim().isEmpty) return;
                if (transport != 'http' && cmdCtrl.text.trim().isEmpty) return;
                Navigator.of(ctx).pop(true);
              },
              child: Text(l10n.saveAction),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      final parsedArgs = argsCtrl.text
          .trim()
          .split(RegExp(r'\s+'))
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
      final nextEntry = McpServerEntry(
        name: nameCtrl.text.trim(),
        transport: transport,
        command: transport == 'http' ? '' : cmdCtrl.text.trim(),
        args: transport == 'http' ? const <String>[] : parsedArgs,
        url: transport == 'http' ? urlCtrl.text.trim() : '',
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
    nameCtrl.dispose();
    cmdCtrl.dispose();
    argsCtrl.dispose();
    urlCtrl.dispose();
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
    if (!ok) return;
    final nextList = _servers.where((s) => s.name != entry.name).toList();
    setState(() => _servers = nextList);
    await widget.service.saveMcpServers(nextList);
    await _syncRuntimeAfterConfigChange();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final q = _query.trim().toLowerCase();

    final filteredSkills = q.isEmpty
        ? _skills
        : _skills
            .where(
              (s) =>
                  s.name.toLowerCase().contains(q) ||
                  s.description.toLowerCase().contains(q) ||
                  s.sourceLabel.toLowerCase().contains(q),
            )
            .toList(growable: false);

    final filteredServers = q.isEmpty
        ? _servers
        : _servers
            .where(
              (s) =>
                  s.name.toLowerCase().contains(q) ||
                  s.displayTarget.toLowerCase().contains(q),
            )
            .toList(growable: false);

    return ColoredBox(
      color: palette.bgCanvas,
      child: Row(
        children: [
          // Left navigation sidebar matching SessionsSidebar width & surface.
          Container(
            width: 240,
            decoration: BoxDecoration(
              color: palette.bgSidebar,
              border: Border(right: BorderSide(color: palette.borderHairline)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 14, 16, 10),
                  child: Row(
                    children: [
                      if (widget.onClose != null) ...[
                        IconButton(
                          tooltip: tr(context, en: 'Back to workbench', zh: '返回工作台'),
                          icon: const Icon(Icons.arrow_back, size: 16),
                          visualDensity: VisualDensity.compact,
                          onPressed: widget.onClose,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        l10n.pluginsTitle,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Column(
                    children: [
                      _PluginNavItem(
                        icon: Icons.auto_fix_high_outlined,
                        label: l10n.skillsTab,
                        count: _skills.length,
                        selected: _active == _PluginsSection.skills,
                        onTap: () => setState(() {
                          _active = _PluginsSection.skills;
                        }),
                      ),
                      const SizedBox(height: 2),
                      _PluginNavItem(
                        icon: Icons.hub_outlined,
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
                Divider(height: 1, color: palette.borderHairline),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                  child: Tooltip(
                    message: l10n.revealInFinder,
                    child: InkWell(
                      onTap: () => MacosBridge.revealInFinder(
                        LocalPluginsService.mcpConfigPath,
                      ),
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 5,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.folder_open_outlined,
                              size: 14,
                              color: palette.textMuted,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '~/.ruyi/mcp.json',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'Menlo',
                                  color: palette.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Right full-height content pane.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 14, 20, 14),
                  child: Row(
                    children: [
                      Text(
                        _active == _PluginsSection.skills
                            ? l10n.skillsTab
                            : l10n.mcpTab,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 340),
                            child: SizedBox(
                              height: 32,
                              child: TextField(
                                controller: _searchCtrl,
                                onChanged: (v) => setState(() => _query = v),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: palette.textPrimary,
                                ),
                                decoration: InputDecoration(
                                  hintText: l10n.searchPluginsHint,
                                  isDense: true,
                                  prefixIcon: const Icon(Icons.search, size: 15),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 7,
                                  ),
                                  suffixIcon: _query.isNotEmpty
                                      ? IconButton(
                                          padding: EdgeInsets.zero,
                                          icon: const Icon(Icons.close, size: 13),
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
                      ),
                      const SizedBox(width: 12),
                      IconButton(
                        tooltip: _active == _PluginsSection.mcp
                            ? tr(context, en: 'Reload MCP runtime', zh: '重载 MCP 运行时')
                            : l10n.refreshAction,
                        onPressed: (_active == _PluginsSection.mcp && _apiAvailable)
                            ? _reloadMcpRuntime
                            : _reload,
                        icon: SizedBox(
                          width: 18,
                          height: 18,
                          child: Center(
                            child: _reloadingMcp
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(strokeWidth: 1.7),
                                  )
                                : Icon(
                                    Icons.refresh,
                                    size: 18,
                                    color: palette.textSecondary,
                                  ),
                          ),
                        ),
                        visualDensity: VisualDensity.compact,
                        splashRadius: 16,
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: _active == _PluginsSection.skills
                            ? _openCreateSkill
                            : () => _openMcpEditor(),
                        icon: const Icon(Icons.add, size: 15),
                        label: Text(
                          _active == _PluginsSection.skills
                              ? l10n.newSkill
                              : l10n.addMcpServer,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: palette.borderHairline),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _active == _PluginsSection.skills
                          ? _buildSkillsBody(palette, l10n, filteredSkills)
                          : _buildMcpBody(palette, l10n, filteredServers),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSkillsBody(
    RuyiPalette palette,
    dynamic l10n,
    List<SkillEntry> skills,
  ) {
    if (skills.isEmpty) {
      return Center(
        child: Text(
          l10n.noSkillsFound as String,
          style: TextStyle(fontSize: 13, color: palette.textMuted),
        ),
      );
    }
    return Row(
      children: [
        Expanded(
          flex: 2,
          child: ListView.separated(
            padding: const EdgeInsets.all(20),
            itemCount: skills.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, idx) {
              final s = skills[idx];
              final selected =
                  _selectedSkill?.skillFilePath == s.skillFilePath;
              return Material(
                color: selected ? palette.bgSubtle : palette.bgCanvas,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  onTap: () => setState(() => _selectedSkill = s),
                  borderRadius: BorderRadius.circular(10),
                  hoverColor: palette.bgHover,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: selected
                            ? palette.borderStrong
                            : palette.borderHairline,
                      ),
                    ),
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
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: palette.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: palette.bgSidebar,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: palette.borderHairline),
                              ),
                              child: Text(
                                s.sourceLabel,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontFamily: 'Menlo',
                                  color: palette.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (s.description.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            s.description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        VerticalDivider(width: 1, color: palette.borderHairline),
        Expanded(
          flex: 3,
          child: _selectedSkill == null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.auto_fix_high_outlined,
                        size: 32,
                        color: palette.textMuted.withValues(alpha: 0.7),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        tr(
                          context,
                          en: 'Select a skill to inspect its instructions',
                          zh: '选择左侧技能以查看详情',
                        ),
                        style: TextStyle(
                          fontSize: 13,
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 16, 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _selectedSkill!.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                    color: palette.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _selectedSkill!.skillFilePath,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontFamily: 'Menlo',
                                    color: palette.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Switch(
                            value: _skillEnabled(_selectedSkill!),
                            onChanged: (v) => _toggleSkill(_selectedSkill!, v),
                          ),
                          IconButton(
                            tooltip: tr(context, en: 'Edit skill', zh: '编辑技能'),
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            onPressed: () => _editSkill(_selectedSkill!),
                          ),
                          if (_selectedSkill!.sourceLabel == '~/.ruyi')
                            IconButton(
                              tooltip: context.l10n.deleteAction,
                              icon: const Icon(Icons.delete_outline, size: 16),
                              onPressed: () => _deleteSkill(_selectedSkill!),
                            ),
                          OutlinedButton.icon(
                            onPressed: () => MacosBridge.revealInFinder(
                              _selectedSkill!.directoryPath,
                            ),
                            icon: const Icon(Icons.folder_open_outlined, size: 14),
                            label: Text(
                              l10n.revealInFinder as String,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: palette.borderHairline),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(20),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: palette.bgCode,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: palette.borderHairline),
                          ),
                          child: SelectableText(
                            _selectedSkill!.content,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.55,
                              fontFamily: 'Menlo',
                              color: palette.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildMcpBody(
    RuyiPalette palette,
    dynamic l10n,
    List<McpServerEntry> servers,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_mcpRuntimeAttached)
          Container(
            margin: const EdgeInsets.fromLTRB(24, 14, 24, 0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: palette.warningBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: palette.warningBorder.withValues(alpha: 0.6),
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline, size: 15, color: palette.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr(
                      context,
                      en: 'MCP runtime is not attached. Changes are saved to ~/.ruyi/mcp.json and take effect after the host starts its MCP runtime.',
                      zh: 'MCP 运行时尚未挂载。配置已保存到 ~/.ruyi/mcp.json，宿主启动 MCP 运行时后生效。',
                    ),
                    style: TextStyle(fontSize: 12, color: palette.textPrimary),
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
                      Icon(
                        Icons.hub_outlined,
                        size: 32,
                        color: palette.textMuted,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        l10n.noMcpServersConfigured as String,
                        style: TextStyle(
                          fontSize: 13.5,
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(24),
                  itemCount: servers.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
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
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: palette.bgCanvas,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: palette.borderHairline),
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
                                            style: TextStyle(
                                              fontSize: 13.5,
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
                                            horizontal: 5,
                                            vertical: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: palette.bgSubtle,
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            s.transport,
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontFamily: 'Menlo',
                                              color: palette.textMuted,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: badgeColor.withValues(alpha: 0.12),
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            badgeLabel,
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w500,
                                              color: badgeColor,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      s.displayTarget,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontFamily: 'Menlo',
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
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: palette.error,
                                          ),
                                        ),
                                      ),
                                    if (testResult != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Row(
                                          children: [
                                            Icon(
                                              testResult.ok
                                                  ? Icons.check_circle_outline
                                                  : Icons.error_outline,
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
                                                style: TextStyle(
                                                  fontSize: 11,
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
                              IconButton(
                                tooltip: tr(context, en: 'Test connection', zh: '测试连接'),
                                onPressed: isTesting ? null : () => _testMcpServer(s.name),
                                icon: isTesting
                                    ? const SizedBox(
                                        width: 13,
                                        height: 13,
                                        child: CircularProgressIndicator(strokeWidth: 1.6),
                                      )
                                    : Icon(
                                        Icons.wifi_tethering_outlined,
                                        size: 16,
                                        color: palette.textSecondary,
                                      ),
                                visualDensity: VisualDensity.compact,
                                splashRadius: 16,
                              ),
                              Switch(
                                value: s.enabled,
                                onChanged: (v) => _toggleMcp(s, v),
                              ),
                              IconButton(
                                tooltip: l10n.editAction as String,
                                onPressed: () => _openMcpEditor(existing: s),
                                icon: Icon(
                                  Icons.edit_outlined,
                                  size: 16,
                                  color: palette.textSecondary,
                                ),
                                visualDensity: VisualDensity.compact,
                                splashRadius: 16,
                              ),
                              IconButton(
                                tooltip: l10n.deleteAction as String,
                                onPressed: () => _deleteMcp(s),
                                icon: Icon(
                                  Icons.delete_outline,
                                  size: 16,
                                  color: palette.error.withValues(alpha: 0.8),
                                ),
                                visualDensity: VisualDensity.compact,
                                splashRadius: 16,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        Divider(height: 1, color: palette.borderHairline),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.mcpConfigHint as String,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontFamily: 'Menlo',
                    color: palette.textMuted,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => MacosBridge.revealInFinder(
                  LocalPluginsService.mcpConfigPath,
                ),
                child: Text(
                  l10n.revealInFinder as String,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ],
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

  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: selected ? palette.bgSubtle : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        hoverColor: palette.bgHover,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? palette.textPrimary : palette.textSecondary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? palette.textPrimary : palette.textSecondary,
                  ),
                ),
              ),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 10.5,
                  fontFamily: 'Menlo',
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
