import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../data/local_plugins_service.dart';

enum _PluginsSection {
  skills,
  mcp,
}

class PluginsDialog extends StatefulWidget {
  const PluginsDialog({
    super.key,
    required this.workspaceRoot,
    this.service = const LocalPluginsService(),
  });

  final String workspaceRoot;
  final LocalPluginsService service;

  @override
  State<PluginsDialog> createState() => _PluginsDialogState();
}

class _PluginsDialogState extends State<PluginsDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  _PluginsSection _active = _PluginsSection.skills;
  String _query = '';
  bool _loading = true;
  List<SkillEntry> _skills = const <SkillEntry>[];
  List<McpServerEntry> _servers = const <McpServerEntry>[];
  SkillEntry? _selectedSkill;

  @override
  void initState() {
    super.initState();
    _reload();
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
    setState(() {
      _skills = skills;
      _servers = servers;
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
          ? p.join(widget.workspaceRoot, '.agents', 'skills')
          : p.join(LocalPluginsService.homeDir, '.agents', 'skills');
      final skill = await widget.service.createSkill(
        name: nameCtrl.text,
        description: descCtrl.text,
        targetRootDir: targetRoot,
        sourceLabel: isWorkspace ? 'workspace' : '~/.agents',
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
      await _reload();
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
  }

  Future<void> _deleteMcp(McpServerEntry entry) async {
    final nextList = _servers.where((s) => s.name != entry.name).toList();
    setState(() => _servers = nextList);
    await widget.service.saveMcpServers(nextList);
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

    return Dialog(
      elevation: 0,
      backgroundColor: palette.bgCanvas,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.borderHairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 820,
        height: 540,
        child: Row(
          children: [
            // Left navigation sidebar (Codex / Claude style).
            Container(
              width: 190,
              decoration: BoxDecoration(
                color: palette.bgSidebar,
                border: Border(right: BorderSide(color: palette.borderHairline)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 18, 16, 12),
                    child: Text(
                      l10n.pluginsTitle,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: palette.textMuted,
                        letterSpacing: 0.2,
                      ),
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
                            _selectedSkill = null;
                          }),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                    child: InkWell(
                      onTap: () => MacosBridge.revealInFinder(
                        LocalPluginsService.mcpConfigPath,
                      ),
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 4,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.folder_open_outlined,
                              size: 13.5,
                              color: palette.textMuted,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'mcp.json',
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
                ],
              ),
            ),
            // Right main pane.
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header with search + primary action.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
                    child: Row(
                      children: [
                        Text(
                          _active == _PluginsSection.skills
                              ? l10n.skillsTab
                              : l10n.mcpTab,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            color: palette.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: SizedBox(
                            height: 30,
                            child: TextField(
                              controller: _searchCtrl,
                              onChanged: (v) => setState(() => _query = v),
                              style: TextStyle(
                                fontSize: 12,
                                color: palette.textPrimary,
                              ),
                              decoration: InputDecoration(
                                hintText: l10n.searchPluginsHint,
                                isDense: true,
                                prefixIcon: const Icon(Icons.search, size: 15),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 6,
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
                        const SizedBox(width: 10),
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
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: l10n.refreshAction,
                          onPressed: _reload,
                          icon: Icon(
                            Icons.refresh,
                            size: 17,
                            color: palette.textSecondary,
                          ),
                          visualDensity: VisualDensity.compact,
                          splashRadius: 16,
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: Icon(
                            Icons.close,
                            size: 18,
                            color: palette.textSecondary,
                          ),
                          visualDensity: VisualDensity.compact,
                          splashRadius: 16,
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
    if (_selectedSkill != null) {
      final s = _selectedSkill!;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 16, 8),
            child: Row(
              children: [
                IconButton(
                  onPressed: () => setState(() => _selectedSkill = null),
                  icon: Icon(
                    Icons.arrow_back,
                    size: 17,
                    color: palette.textSecondary,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                      Text(
                        s.skillFilePath,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontFamily: 'Menlo',
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => MacosBridge.revealInFinder(s.directoryPath),
                  icon: const Icon(Icons.folder_open_outlined, size: 14),
                  label: Text(
                    l10n.revealInFinder as String,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: palette.borderHairline),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SelectableText(
                s.content,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  fontFamily: 'Menlo',
                  color: palette.textPrimary,
                ),
              ),
            ),
          ),
        ],
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: skills.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, idx) {
        final s = skills[idx];
        return Material(
          color: palette.bgCanvas,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: () => setState(() => _selectedSkill = s),
            borderRadius: BorderRadius.circular(10),
            hoverColor: palette.bgHover,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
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
                                color: palette.bgSubtle,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                s.sourceLabel,
                                style: TextStyle(
                                  fontSize: 10,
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
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: l10n.revealInFinder as String,
                    onPressed: () => MacosBridge.revealInFinder(s.directoryPath),
                    icon: Icon(
                      Icons.folder_open_outlined,
                      size: 15,
                      color: palette.textMuted,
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
        Expanded(
          child: servers.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.hub_outlined,
                        size: 28,
                        color: palette.textMuted,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        l10n.noMcpServersConfigured as String,
                        style: TextStyle(
                          fontSize: 13,
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: servers.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final s = servers[idx];
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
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
                                    Text(
                                      s.name,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: s.enabled
                                            ? palette.textPrimary
                                            : palette.textMuted,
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
                                        borderRadius: BorderRadius.circular(4),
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
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  s.displayTarget,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontFamily: 'Menlo',
                                    color: palette.textSecondary,
                                  ),
                                ),
                              ],
                            ),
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
                              size: 15,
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
                              size: 15,
                              color: palette.textMuted,
                            ),
                            visualDensity: VisualDensity.compact,
                            splashRadius: 16,
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        Divider(height: 1, color: palette.borderHairline),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.mcpConfigHint as String,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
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
                  style: const TextStyle(fontSize: 11.5),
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
