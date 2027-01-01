part of '../inspector_shell.dart';

class _FileTreeEntry {
  _FileTreeEntry({required this.name, required this.path, required this.isDir});

  final String name;
  final String path;
  final bool isDir;
  final Map<String, _FileTreeEntry> children = <String, _FileTreeEntry>{};
}

_FileTreeEntry _buildFileTree(List<WorkspaceFileEntity> files) {
  final root = _FileTreeEntry(name: '', path: '', isDir: true);
  for (final file in files) {
    final parts = file.path.split('/');
    var cur = root;
    var acc = '';
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      if (part.isEmpty) continue;
      acc = acc.isEmpty ? part : '$acc/$part';
      final isDir = i < parts.length - 1;
      cur = cur.children.putIfAbsent(
        part,
        () => _FileTreeEntry(name: part, path: acc, isDir: isDir),
      );
    }
  }
  return root;
}

List<({int depth, _FileTreeEntry node})> _visibleFileTree(
  _FileTreeEntry root,
  Set<String> collapsed,
) {
  final out = <({int depth, _FileTreeEntry node})>[];
  void walk(_FileTreeEntry node, int depth) {
    final kids = node.children.values.toList()
      ..sort((a, b) {
        if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    for (final kid in kids) {
      out.add((depth: depth, node: kid));
      if (kid.isDir && !collapsed.contains(kid.path)) {
        walk(kid, depth + 1);
      }
    }
  }

  walk(root, 0);
  return out;
}

class _FilesInspector extends StatefulWidget {
  const _FilesInspector({
    this.openFileRequest,
    this.openFileSeq = 0,
    this.onOpenInPreview,
  });

  final String? openFileRequest;
  final int openFileSeq;
  final ValueChanged<({String path, String content})>? onOpenInPreview;

  @override
  State<_FilesInspector> createState() => _FilesInspectorState();
}

class _FilesInspectorState extends State<_FilesInspector> {
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _debounce;
  List<WorkspaceFileEntity> _files = const <WorkspaceFileEntity>[];
  bool _loading = false;
  bool _everLoaded = false;
  String? _error;
  String _loadedRoot = '';
  String? _openedFile;
  final Set<String> _collapsedDirs = <String>{};

  @override
  void initState() {
    super.initState();
    if (widget.openFileRequest != null && widget.openFileRequest!.isNotEmpty) {
      _openedFile = widget.openFileRequest;
    }
  }

  @override
  void didUpdateWidget(covariant _FilesInspector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.openFileSeq != oldWidget.openFileSeq &&
        widget.openFileRequest != null &&
        widget.openFileRequest!.isNotEmpty) {
      setState(() => _openedFile = widget.openFileRequest);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _scheduleLoad(String root) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () => _load(root));
  }

  Future<void> _load(String root) async {
    _debounce?.cancel();
    if (!mounted) return;
    final query = _searchCtrl.text.trim();
    setState(() {
      _loading = true;
      _error = null;
      _loadedRoot = root;
      _everLoaded = true;
    });
    try {
      final files = await sl<WorkbenchRepository>().listWorkspaceFiles(
        root: root.isEmpty ? null : root,
        query: query.isEmpty ? null : query,
        limit: 200,
      );
      if (!mounted) return;
      setState(() {
        _files = files;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
        _files = const <WorkspaceFileEntity>[];
      });
    }
  }

  Future<String?> _promptPath(
    String title, {
    String initial = '',
    String hint = '',
  }) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _PathPromptDialog(
        title: title,
        initial: initial,
        hint: hint,
      ),
    );
    return (result == null || result.isEmpty) ? null : result;
  }

  Future<void> _createEntry(String root, {required bool isDir}) async {
    final rel = await _promptPath(
      isDir
          ? tr(context, en: 'New folder', zh: '新建文件夹')
          : tr(context, en: 'New file', zh: '新建文件'),
      hint: isDir ? 'src/components' : 'src/example.dart',
    );
    if (rel == null || !mounted) return;
    try {
      await sl<WorkbenchRepository>().createWorkspaceFile(
        root: root,
        path: rel,
        isDir: isDir,
      );
      if (!mounted) return;
      await _load(root);
      if (!isDir && mounted) setState(() => _openedFile = rel);
    } catch (e) {
      if (!mounted) return;
      RuyiToast.show(context, '$e', kind: RuyiToastKind.error);
    }
  }

  Future<void> _renameEntry(String root, String fromPath) async {
    final toPath = await _promptPath(
      tr(context, en: 'Rename / move', zh: '重命名 / 移动'),
      initial: fromPath,
    );
    if (toPath == null || toPath == fromPath || !mounted) return;
    try {
      await sl<WorkbenchRepository>().renameWorkspaceFile(
        root: root,
        from: fromPath,
        to: toPath,
      );
      if (!mounted) return;
      if (_openedFile == fromPath) setState(() => _openedFile = toPath);
      await _load(root);
    } catch (e) {
      if (!mounted) return;
      RuyiToast.show(context, '$e', kind: RuyiToastKind.error);
    }
  }

  Future<void> _deleteEntry(String root, String relPath) async {
    final ok = await showRuyiConfirmDialog(
      context,
      title: tr(context, en: 'Delete "$relPath"?', zh: '删除“$relPath”？'),
      message: tr(
        context,
        en: 'This permanently removes the file or directory from the workspace.',
        zh: '这将从工作区永久删除该文件或文件夹。',
      ),
      confirmLabel: context.l10n.deleteAction,
      danger: true,
    );
    if (!ok || !mounted) return;
    try {
      await sl<WorkbenchRepository>().deleteWorkspaceFile(root: root, path: relPath);
      if (!mounted) return;
      if (_openedFile == relPath) setState(() => _openedFile = null);
      await _load(root);
    } catch (e) {
      if (!mounted) return;
      RuyiToast.show(context, '$e', kind: RuyiToastKind.error);
    }
  }

  Color _gitBadgeColor(RuyiPalette palette, String status) {
    if (status.contains('D')) return palette.error;
    if (status.contains('A') || status.contains('?')) return palette.success;
    return palette.warning;
  }

  String _gitBadgeLetter(String status) {
    if (status.contains('?')) return 'U';
    if (status.contains('A')) return 'A';
    if (status.contains('D')) return 'D';
    if (status.contains('M')) return 'M';
    return status.isEmpty ? '' : status.substring(0, 1);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final activeSession = context.select<WorkbenchBloc, SessionEntity?>((b) {
      final id = b.state.activeSessionId;
      if (id == null) return null;
      for (final s in b.state.sessions) {
        if (s.sessionId == id) return s;
      }
      return null;
    });
    final gitFiles = context.select<WorkbenchBloc, Map<String, String>>((b) {
      final status = b.state.gitStatus;
      if (status == null || status.files.isEmpty) return const <String, String>{};
      return {for (final f in status.files) f.path: f.status};
    });
    final hostRoot = context.select((HostBloc b) => b.state.workspaceRoot);
    final root = activeSession != null && activeSession.workspaceRoots.isNotEmpty
        ? activeSession.workspaceRoots.first
        : hostRoot;

    if (_openedFile != null) {
      return InspectorFileViewer(
        workspaceRoot: root,
        relativePath: _openedFile!,
        onBack: () => setState(() => _openedFile = null),
        onOpenInPreview: widget.onOpenInPreview,
      );
    }

    if ((!_everLoaded || root != _loadedRoot) && !_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load(root);
      });
    }
    return Column(
      children: [
        Container(
          color: palette.bgSidebar.withValues(alpha: 0.55),
          padding: const EdgeInsets.fromLTRB(RuyiSpace.sm, RuyiSpace.sm, 6, RuyiSpace.sm),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 28,
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (_) => _scheduleLoad(root),
                    style: RuyiTextStyles.caption.copyWith(color: palette.textPrimary),
                    decoration: InputDecoration(
                      hintText: tr(context, en: 'Filter files…', zh: '筛选文件…'),
                      hintStyle: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                      isDense: true,
                      filled: true,
                      fillColor: palette.bgCanvas,
                      prefixIcon: Padding(
                        padding: const EdgeInsets.only(left: 8, right: 4),
                        child: HugeIcon(
                          icon: RuyiIcons.search,
                          size: 13,
                          color: palette.textMuted,
                        ),
                      ),
                      prefixIconConstraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: RuyiRadius.radiusMd,
                        borderSide: BorderSide(
                          color: palette.borderHairline.withValues(alpha: 0.9),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: RuyiRadius.radiusMd,
                        borderSide: BorderSide(color: palette.accent, width: 1.25),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: tr(context, en: 'New file', zh: '新建文件'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: RuyiIcons.fileAdd,
                  size: 14,
                  color: palette.textSecondary,
                ),
                onPressed: root.isEmpty ? null : () => _createEntry(root, isDir: false),
              ),
              IconButton(
                tooltip: tr(context, en: 'New folder', zh: '新建文件夹'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: RuyiIcons.folderAdd,
                  size: 14,
                  color: palette.textSecondary,
                ),
                onPressed: root.isEmpty ? null : () => _createEntry(root, isDir: true),
              ),
              IconButton(
                tooltip: tr(context, en: 'Refresh', zh: '刷新'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: RuyiIcons.refresh,
                  size: 13.5,
                  color: palette.textSecondary,
                ),
                onPressed: () => _load(root),
              ),
            ],
          ),
        ),
        if (root.isNotEmpty)
          Container(
            color: palette.bgSidebar.withValues(alpha: 0.3),
            padding: const EdgeInsets.fromLTRB(RuyiSpace.md, 0, RuyiSpace.md, 6),
            child: Row(
              children: [
                HugeIcon(
                  icon: RuyiIcons.folder,
                  size: 12.5,
                  color: palette.textMuted,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Tooltip(
                    message: root,
                    child: Text(
                      p.basename(root).isEmpty ? root : p.basename(root),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.caption.copyWith(
                        fontWeight: FontWeight.w600,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: palette.bgSubtle,
                    borderRadius: BorderRadius.circular(RuyiRadius.pill),
                  ),
                  child: Text(
                    '${_files.length}',
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textMuted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.75)),
        Expanded(
          child: _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(RuyiSpace.lg),
                    child: Container(
                      padding: const EdgeInsets.all(RuyiSpace.md),
                      decoration: BoxDecoration(
                        color: palette.errorBg,
                        borderRadius: RuyiRadius.radiusMd,
                        border: Border.all(
                          color: palette.errorBorder.withValues(alpha: 0.65),
                        ),
                      ),
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: RuyiTextStyles.caption.copyWith(color: palette.error),
                      ),
                    ),
                  ),
                )
              : _loading && _files.isEmpty
                  ? Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.accent,
                        ),
                      ),
                    )
                  : _files.isEmpty
                      ? InspectorEmptyState(
                          icon: RuyiIcons.folder,
                          title: root.isEmpty
                              ? tr(context, en: 'Open a workspace first', zh: '请先打开工作区')
                              : tr(context, en: 'No matching files', zh: '没有匹配的文件'),
                          description: root.isEmpty
                              ? tr(
                                  context,
                                  en: 'Choose a project folder to browse and edit files.',
                                  zh: '选择一个项目目录以浏览和编辑文件。',
                                )
                              : tr(
                                  context,
                                  en: 'Try a different filter keyword or refresh.',
                                  zh: '换个筛选关键词或点击刷新。',
                                ),
                        )
                      : Builder(
                          builder: (context) {
                            final hasQuery = _searchCtrl.text.trim().isNotEmpty;
                            final entries = _visibleFileTree(
                              _buildFileTree(_files),
                              hasQuery ? const <String>{} : _collapsedDirs,
                            );
                            return ListView.builder(
                              padding: const EdgeInsets.fromLTRB(6, 6, 6, RuyiSpace.md),
                              itemCount: entries.length,
                              itemBuilder: (context, i) {
                                final entry = entries[i];
                                final node = entry.node;
                                final collapsed = _collapsedDirs.contains(node.path);
                                final gitStatus = node.isDir ? null : gitFiles[node.path];
                                return _FileTreeRow(
                                  node: node,
                                  depth: entry.depth,
                                  collapsed: collapsed,
                                  gitStatus: gitStatus,
                                  gitBadgeColor: gitStatus != null
                                      ? _gitBadgeColor(palette, gitStatus)
                                      : null,
                                  gitBadgeLetter:
                                      gitStatus != null ? _gitBadgeLetter(gitStatus) : null,
                                  onTap: node.isDir
                                      ? () => setState(() {
                                            if (!_collapsedDirs.remove(node.path)) {
                                              _collapsedDirs.add(node.path);
                                            }
                                          })
                                      : () => setState(() => _openedFile = node.path),
                                  onAddReference: () {
                                    context.read<WorkbenchBloc>().add(
                                          WorkbenchDraftAppended('@${node.path} '),
                                        );
                                    RuyiToast.show(
                                      context,
                                      tr(
                                        context,
                                        en: 'Reference added to composer',
                                        zh: '已把引用添加到输入框',
                                      ),
                                      kind: RuyiToastKind.success,
                                    );
                                  },
                                  onRename: () => _renameEntry(root, node.path),
                                  onDelete: () => _deleteEntry(root, node.path),
                                );
                              },
                            );
                          },
                        ),
        ),
      ],
    );
  }
}

class _FileTreeRow extends StatefulWidget {
  const _FileTreeRow({
    required this.node,
    required this.depth,
    required this.collapsed,
    required this.onTap,
    required this.onAddReference,
    required this.onRename,
    required this.onDelete,
    this.gitStatus,
    this.gitBadgeColor,
    this.gitBadgeLetter,
  });

  final _FileTreeEntry node;
  final int depth;
  final bool collapsed;
  final String? gitStatus;
  final Color? gitBadgeColor;
  final String? gitBadgeLetter;
  final VoidCallback onTap;
  final VoidCallback onAddReference;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  State<_FileTreeRow> createState() => _FileTreeRowState();
}

class _FileTreeRowState extends State<_FileTreeRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final node = widget.node;
    final gitColor = widget.gitBadgeColor;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          height: 24,
          duration: RuyiMotion.effective(context, RuyiMotion.instant),
          decoration: BoxDecoration(
            color: _hovered ? palette.bgHover.withValues(alpha: 0.55) : Colors.transparent,
            borderRadius: RuyiRadius.radiusSm,
          ),
          padding: EdgeInsets.fromLTRB(
            6 + widget.depth * 10.0,
            0,
            4,
            0,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (node.isDir) ...[
                HugeIcon(
                  icon: widget.collapsed
                      ? RuyiIcons.chevronRight
                      : RuyiIcons.chevronDown,
                  size: 11.5,
                  color: palette.textMuted,
                ),
                const SizedBox(width: 2),
                HugeIcon(
                  icon: widget.collapsed
                      ? RuyiIcons.folder
                      : RuyiIcons.folderOpen,
                  size: 13,
                  color: palette.textSecondary,
                ),
              ] else ...[
                const SizedBox(width: 13.5),
                HugeIcon(
                  icon: RuyiIcons.file,
                  size: 12.5,
                  color: gitColor ?? palette.textMuted,
                ),
              ],
              const SizedBox(width: 5),
              Expanded(
                child: Tooltip(
                  message: node.path,
                  child: Text(
                    node.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: (node.isDir
                            ? RuyiTextStyles.caption
                            : RuyiTextStyles.caption.copyWith(
                                fontFamily: RuyiTextStyles.monoFamily,
                                fontFamilyFallback: RuyiTextStyles.monoFallback,
                              ))
                        .copyWith(
                      fontWeight: node.isDir ? FontWeight.w500 : FontWeight.w400,
                      color: gitColor ??
                          (node.isDir ? palette.textPrimary : palette.textPrimary.withValues(alpha: 0.9)),
                    ),
                  ),
                ),
              ),
              if (widget.gitBadgeLetter != null && gitColor != null)
                Container(
                  margin: const EdgeInsets.only(right: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0.5),
                  decoration: BoxDecoration(
                    color: gitColor.withValues(alpha: 0.14),
                    borderRadius: RuyiRadius.radiusXs,
                  ),
                  child: Text(
                    widget.gitBadgeLetter!,
                    style: RuyiTextStyles.caption.copyWith(
                      fontWeight: FontWeight.w700,
                      color: gitColor,
                    ),
                  ),
                ),
              if (_hovered && !node.isDir)
                Tooltip(
                  message: tr(context, en: 'Add @ reference', zh: '添加 @ 引用'),
                  child: InkWell(
                    borderRadius: RuyiRadius.radiusXs,
                    onTap: widget.onAddReference,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                      child: Text(
                        '@',
                        style: RuyiTextStyles.caption.copyWith(
                          fontWeight: FontWeight.w600,
                          color: palette.accent,
                        ),
                      ),
                    ),
                  ),
                ),
              if (_hovered)
                PopupMenuButton<String>(
                  tooltip: tr(context, en: 'Actions', zh: '操作'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                  icon: HugeIcon(
                    icon: RuyiIcons.more,
                    size: 13,
                    color: palette.textSecondary,
                  ),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'rename',
                      child: Text(tr(context, en: 'Rename / move', zh: '重命名 / 移动')),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: Text(
                        context.l10n.deleteAction,
                        style: TextStyle(color: palette.error),
                      ),
                    ),
                  ],
                  onSelected: (act) {
                    if (act == 'rename') {
                      widget.onRename();
                    } else if (act == 'delete') {
                      widget.onDelete();
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PathPromptDialog extends StatefulWidget {
  const _PathPromptDialog({
    required this.title,
    this.initial = '',
    this.hint = '',
  });

  final String title;
  final String initial;
  final String hint;

  @override
  State<_PathPromptDialog> createState() => _PathPromptDialogState();
}

class _PathPromptDialogState extends State<_PathPromptDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title, style: RuyiTextStyles.section),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        style: RuyiTextStyles.mono,
        decoration: InputDecoration(hintText: widget.hint, isDense: true),
        onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: Text(context.l10n.save),
        ),
      ],
    );
  }
}

class _CommitMessageDialog extends StatefulWidget {
  const _CommitMessageDialog();

  @override
  State<_CommitMessageDialog> createState() => _CommitMessageDialogState();
}

class _CommitMessageDialogState extends State<_CommitMessageDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        tr(context, en: 'Commit workspace changes', zh: '提交工作区更改'),
        style: RuyiTextStyles.title,
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr(
                context,
                en: 'Stages and commits all uncommitted changes in this session workspace. Review the Uncommitted diff first.',
                zh: '将暂存并提交此会话工作区内的全部未提交改动；请先用「未提交」Diff 审查。',
              ),
              style: RuyiTextStyles.bodySmall.copyWith(color: context.palette.textSecondary),
            ),
            const SizedBox(height: RuyiSpace.md),
            TextField(
              controller: _ctrl,
              autofocus: true,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                hintText: tr(context, en: 'Commit message', zh: '提交信息'),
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
          onPressed: () {
            final message = _ctrl.text.trim();
            if (message.isEmpty) return;
            Navigator.of(context).pop(message);
          },
          child: Text(tr(context, en: 'Commit', zh: '提交')),
        ),
      ],
    );
  }
}
