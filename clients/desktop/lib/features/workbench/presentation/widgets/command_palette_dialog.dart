import 'dart:async';

import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../app/di/injection.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../../host_connection/presentation/bloc/host_event.dart';
import '../../../updater/presentation/cubit/update_cubit.dart';
import '../../domain/entities/workbench_entities.dart';
import '../../domain/repositories/workbench_repository.dart';
import '../../domain/usecases/markdown_preview.dart';
import '../bloc/inspector_tab.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';

class _PaletteEntry {
  const _PaletteEntry({
    required this.section,
    required this.label,
    required this.hint,
    required this.icon,
    required this.run,
    this.accentSoftMatch = false,
  });

  final String section;
  final String label;
  final String hint;
  final List<List<dynamic>> icon;
  final FutureOr<void> Function() run;
  final bool accentSoftMatch;
}

String _formatPaletteTime(int updatedAt) {
  if (updatedAt <= 0) return '';
  final millis = updatedAt < 100000000000 ? updatedAt * 1000 : updatedAt;
  final dt = DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

class CommandPaletteDialog extends StatefulWidget {
  const CommandPaletteDialog({
    required this.wbBloc,
    required this.hostBloc,
    required this.onToggleSidebar,
    required this.onOpenInspectorTab,
    required this.onOpenAuth,
    required this.onOpenHost,
    required this.onOpenSettings,
    required this.onNewSession,
    required this.onExportMarkdown,
    required this.onInsertPrompt,
  });

  final WorkbenchBloc wbBloc;
  final HostBloc hostBloc;
  final VoidCallback onToggleSidebar;
  final ValueChanged<InspectorTabKind> onOpenInspectorTab;
  final VoidCallback onOpenAuth;
  final VoidCallback onOpenHost;
  final VoidCallback onOpenSettings;
  final Future<void> Function({String? initialPrompt, String? initialMode}) onNewSession;
  final Future<void> Function() onExportMarkdown;
  final ValueChanged<String> onInsertPrompt;

  @override
  State<CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends State<CommandPaletteDialog> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();
  final Map<int, GlobalKey> _rowKeys = <int, GlobalKey>{};
  String _query = '';
  int _active = 0;
  List<WorkspaceFileEntity> _files = const <WorkspaceFileEntity>[];
  Timer? _fileTimer;
  int _fileSeq = 0;
  List<SessionSearchHitEntity> _messageHits = const <SessionSearchHitEntity>[];
  Timer? _messageTimer;
  int _messageSeq = 0;
  String _messageFilter = 'all';
  bool _messageHasMore = false;
  int _messageNextOffset = 0;
  bool _messageLoadingMore = false;

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _fileTimer?.cancel();
    _messageTimer?.cancel();
    _scroll.dispose();
    _focus.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _rowKeys.clear();
    _fileTimer?.cancel();
    _messageTimer?.cancel();
    _fileSeq++;
    _messageSeq++;
    setState(() {
      _query = value;
      _active = 0;
      _files = const <WorkspaceFileEntity>[];
      _messageHits = const <SessionSearchHitEntity>[];
      _messageHasMore = false;
      _messageNextOffset = 0;
      _messageLoadingMore = false;
    });
    final q = value.trim();
    if (q.isEmpty || !sl.isRegistered<WorkbenchRepository>()) {
      return;
    }
    final repo = sl<WorkbenchRepository>();
    _fileTimer = Timer(const Duration(milliseconds: 120), () async {
      final seq = ++_fileSeq;
      try {
        final root = widget.wbBloc.state
            .activeWorkspaceRoot(widget.hostBloc.state.workspaceRoot);
        final res = await repo.listWorkspaceFiles(
          root: root.isEmpty ? null : root,
          query: q,
          limit: 8,
        );
        if (!mounted || seq != _fileSeq) return;
        setState(() => _files = res);
      } catch (e) {
        debugPrint('workspace file search failed: $e');
      }
    });
    if (q.length >= 2) {
      _scheduleMessageSearch(q, repo);
    }
  }

  void _scheduleMessageSearch(String q, WorkbenchRepository repo) {
    _messageTimer?.cancel();
    _messageTimer = Timer(const Duration(milliseconds: 120), () async {
      final seq = ++_messageSeq;
      try {
        final page = await repo.searchSessionMessagesPage(
          q,
          limit: 20,
          offset: 0,
          type: _messageFilter == 'all' ? null : _messageFilter,
        );
        if (!mounted || seq != _messageSeq) return;
        setState(() {
          _messageHits = page.hits;
          _messageHasMore = page.hasMore;
          _messageNextOffset = page.nextOffset;
          _messageLoadingMore = false;
        });
      } catch (_) {
        if (!mounted || seq != _messageSeq) return;
        setState(() {
          _messageHits = const <SessionSearchHitEntity>[];
          _messageHasMore = false;
          _messageNextOffset = 0;
          _messageLoadingMore = false;
        });
      }
    });
  }

  void _setMessageFilter(String filter) {
    if (_messageFilter == filter) return;
    _messageTimer?.cancel();
    _messageSeq++;
    _rowKeys.clear();
    setState(() {
      _messageFilter = filter;
      _active = 0;
      _messageHits = const <SessionSearchHitEntity>[];
      _messageHasMore = false;
      _messageNextOffset = 0;
      _messageLoadingMore = false;
    });
    final q = _query.trim();
    if (q.length >= 2 && sl.isRegistered<WorkbenchRepository>()) {
      _scheduleMessageSearch(q, sl<WorkbenchRepository>());
    }
  }

  Future<void> _loadMoreMessages() async {
    if (_messageLoadingMore || !_messageHasMore) return;
    final q = _query.trim();
    if (q.length < 2 || !sl.isRegistered<WorkbenchRepository>()) return;
    final seq = _messageSeq;
    setState(() => _messageLoadingMore = true);
    try {
      final page = await sl<WorkbenchRepository>().searchSessionMessagesPage(
            q,
            limit: 20,
            offset: _messageNextOffset,
            type: _messageFilter == 'all' ? null : _messageFilter,
          );
      if (!mounted || seq != _messageSeq) return;
      setState(() {
        final seen = <String>{
          for (final hit in _messageHits) '${hit.sessionId}\u0000${hit.seq}',
        };
        final merged = <SessionSearchHitEntity>[..._messageHits];
        for (final hit in page.hits) {
          if (seen.add('${hit.sessionId}\u0000${hit.seq}')) {
            merged.add(hit);
          }
        }
        _messageHits = merged;
        _messageHasMore = page.hasMore;
        _messageNextOffset = page.nextOffset;
        _messageLoadingMore = false;
      });
    } catch (_) {
      if (!mounted || seq != _messageSeq) return;
      setState(() => _messageLoadingMore = false);
    }
  }

  List<List<dynamic>> _messageHitIcon(String type) {
    switch (type) {
      case 'tool/result':
        return RuyiIcons.tool;
      case 'assistant/message':
        return RuyiIcons.sparkles;
      case 'user/message':
        return RuyiIcons.chat;
      default:
        return RuyiIcons.note;
    }
  }

  List<_PaletteEntry> _buildEntries(WorkbenchState wbState) {
    final l10n = context.l10n;
    final ws = widget.hostBloc.state.workspaceRoot;
    final activeRoot = wbState.activeWorkspaceRoot(ws);
    final wsName = p.basename(activeRoot).isEmpty ? activeRoot : p.basename(activeRoot);
    final entries = <_PaletteEntry>[
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.newRealSession,
        hint: '⌘N',
        icon: RuyiIcons.add,
        run: () => widget.onNewSession(),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.newDryRunSession,
        hint: '/dry-run',
        icon: RuyiIcons.test,
        run: () => widget.wbBloc.add(
          WorkbenchCreateSessionRequested(workspaceRoot: ws, mode: 'dry-run'),
        ),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: tr(context, en: 'New replay session', zh: '新建回放会话'),
        hint: '/replay',
        icon: RuyiIcons.retry,
        run: () => widget.wbBloc.add(
          WorkbenchCreateSessionRequested(workspaceRoot: ws, mode: 'replay'),
        ),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.openWorkspace,
        hint: '⌘O',
        icon: RuyiIcons.folderAdd,
        run: () async {
          final picked = await MacosBridge.pickDirectory(initialPath: ws);
          if (picked != null && picked.isNotEmpty) {
            widget.hostBloc.add(HostWorkspacePicked(picked));
          }
        },
      ),
      if (wbState.activeSessionId != null)
        _PaletteEntry(
          section: tr(context, en: 'Actions', zh: '操作'),
          label: l10n.compactContext,
          hint: '/compact',
          icon: RuyiIcons.collapseAlt,
          run: () => widget.wbBloc.add(const WorkbenchCompactRequested()),
        ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.openOverviewCmd,
        hint: '⌘1',
        icon: RuyiIcons.overview,
        run: () => widget.onOpenInspectorTab(InspectorTabKind.overview),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.openDiffCmd,
        hint: '⌘2',
        icon: RuyiIcons.fileDiff,
        run: () => widget.onOpenInspectorTab(InspectorTabKind.review),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.openJobsCmd,
        hint: '⌘3',
        icon: RuyiIcons.terminal,
        run: () => widget.onOpenInspectorTab(InspectorTabKind.terminal),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: tr(context, en: 'Open Files', zh: '打开文件'),
        hint: '⌘4',
        icon: RuyiIcons.file,
        run: () => widget.onOpenInspectorTab(InspectorTabKind.files),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: tr(context, en: 'Open Browser', zh: '打开浏览器'),
        hint: '⌘5',
        icon: RuyiIcons.browser,
        run: () => widget.onOpenInspectorTab(InspectorTabKind.browser),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.toggleSidebar,
        hint: '⌘\\',
        icon: RuyiIcons.sidebar,
        run: widget.onToggleSidebar,
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: tr(
          context,
          en: wbState.showAuditCards ? 'Hide audit trail' : 'Show audit trail',
          zh: wbState.showAuditCards ? '隐藏审计轨迹' : '显示审计轨迹',
        ),
        hint: '',
        icon: RuyiIcons.policy,
        run: () => widget.wbBloc
            .add(WorkbenchAuditVisibilityChanged(!wbState.showAuditCards)),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.providerKeysMenu,
        hint: '⇧⌘K',
        icon: RuyiIcons.apiKey,
        run: widget.onOpenAuth,
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.preferencesMenu,
        hint: '⌘,',
        icon: RuyiIcons.filters,
        run: widget.onOpenSettings,
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.checkForUpdatesCmd,
        hint: l10n.updatesSection,
        icon: RuyiIcons.update,
        run: () {
          if (sl.isRegistered<UpdateCubit>()) {
            sl<UpdateCubit>().checkForUpdates();
          }
          widget.onOpenSettings();
        },
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.hostConnection,
        hint: '${l10n.localLabel} / ${l10n.remoteLabel}',
        icon: RuyiIcons.host,
        run: widget.onOpenHost,
      ),
      if (wbState.activeSessionId != null)
        _PaletteEntry(
          section: tr(context, en: 'Actions', zh: '操作'),
          label: tr(context, en: 'Export session as Markdown report', zh: '导出会话为 Markdown 报告'),
          hint: '.md',
          icon: RuyiIcons.note,
          run: widget.onExportMarkdown,
        ),
      for (final s in wbState.sessions)
        _PaletteEntry(
          section: tr(context, en: 'Sessions', zh: '会话'),
          label: s.title.isNotEmpty
              ? s.title
              : tr(context, en: 'Untitled session', zh: '未命名会话'),
          hint: [
            if (wsName.isNotEmpty) wsName,
            if (_formatPaletteTime(s.updatedAt).isNotEmpty)
              _formatPaletteTime(s.updatedAt),
          ].join(' · '),
          icon: RuyiIcons.chat,
          run: () => widget.wbBloc.add(WorkbenchSelectSessionRequested(s.sessionId)),
        ),
      for (final sk in wbState.skills)
        if (sk.enabled)
          _PaletteEntry(
            section: tr(context, en: 'Skills', zh: '技能'),
            label: '/${sk.name}',
            hint: sk.description.isNotEmpty ? sk.description : sk.source,
            icon: RuyiIcons.sparkles,
            run: () => widget.onInsertPrompt('/${sk.name} '),
          ),
    ];
    final q = _query.trim().toLowerCase();
    final matched = q.isEmpty
        ? entries
        : entries
            .where((e) =>
                e.label.toLowerCase().contains(q) ||
                e.hint.toLowerCase().contains(q) ||
                e.section.toLowerCase().contains(q))
            .toList(growable: false);
    return <_PaletteEntry>[
      ...matched,
      for (final f in _files)
        _PaletteEntry(
          section: tr(context, en: 'Files', zh: '文件'),
          label: f.path,
          hint: p.extension(f.path).replaceFirst('.', ''),
          icon: RuyiIcons.file,
          run: () => widget.onInsertPrompt('@${f.path} '),
        ),
      for (final m in _messageHits)
        _PaletteEntry(
          section: tr(context, en: 'Messages', zh: '消息命中'),
          label: _messagePreviewLabel(context, m),
          hint: m.sessionTitle.isNotEmpty &&
                  m.sessionTitle != _messagePreviewLabel(context, m)
              ? m.sessionTitle
              : '',
          icon: _messageHitIcon(m.type),
          accentSoftMatch: true,
          run: () => widget.wbBloc.add(
            WorkbenchSelectSessionRequested(
              m.sessionId,
              focusSeq: m.seq >= 0 ? m.seq : null,
            ),
          ),
        ),
    ];
  }

  String _messagePreviewLabel(BuildContext context, SessionSearchHitEntity hit) {
    final preview = stripMarkdownForPreview(hit.snippet);
    if (preview.isNotEmpty) return preview;
    if (hit.sessionTitle.isNotEmpty) return hit.sessionTitle;
    return tr(context, en: 'Message result', zh: '消息命中');
  }

  KeyEventResult _handleKey(WorkbenchState wbState, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final entries = _buildEntries(wbState);
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && entries.isNotEmpty) {
      setState(() => _active = (_active + 1) % entries.length);
      _scrollActiveIntoView();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && entries.isNotEmpty) {
      setState(() => _active = (_active - 1 + entries.length) % entries.length);
      _scrollActiveIntoView();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter && entries.isNotEmpty) {
      _run(entries[_active.clamp(0, entries.length - 1)]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _run(_PaletteEntry entry) {
    Navigator.of(context).pop();
    entry.run();
  }

  List<InlineSpan> _highlightLabel(
    String text,
    TextStyle style,
    Color highlightColor, {
    Color? highlightBackground,
  }) {
    final q = _query.trim();
    if (q.isEmpty) return [TextSpan(text: text, style: style)];
    final lowerText = text.toLowerCase();
    final lowerQuery = q.toLowerCase();
    final spans = <InlineSpan>[];
    var start = 0;
    while (true) {
      final idx = lowerText.indexOf(lowerQuery, start);
      if (idx < 0) {
        if (start < text.length) {
          spans.add(TextSpan(text: text.substring(start), style: style));
        }
        break;
      }
      if (idx > start) {
        spans.add(TextSpan(text: text.substring(start, idx), style: style));
      }
      spans.add(TextSpan(
        text: text.substring(idx, idx + q.length),
        style: style.copyWith(
          color: highlightColor,
          backgroundColor: highlightBackground,
          fontWeight: FontWeight.w700,
        ),
      ));
      start = idx + q.length;
    }
    return spans;
  }

  void _scrollActiveIntoView() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _rowKeys[_active]?.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.5,
        duration: RuyiMotion.effective(ctx, RuyiMotion.micro),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final wbState = widget.wbBloc.state;
    final entries = _buildEntries(wbState);

    final rows = <Widget>[];
    String? lastSection;
    for (var i = 0; i < entries.length; i++) {
      final item = entries[i];
      if (item.section != lastSection) {
        lastSection = item.section;
        rows.add(Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Text(
            item.section.toUpperCase(),
            style: RuyiTextStyles.micro.copyWith(
              
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: palette.textMuted,
            ),
          ),
        ));
      }
      final selected = i == _active;
      rows.add(KeyedSubtree(
        key: _rowKeys.putIfAbsent(i, () => GlobalKey()),
        child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Material(
          color: selected ? palette.bgSubtle : Colors.transparent,
          borderRadius: BorderRadius.circular(RuyiRadius.md),
          child: InkWell(
            onTap: () => _run(item),
            onHover: (_) => setState(() => _active = i),
            borderRadius: BorderRadius.circular(RuyiRadius.md),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7.5),
              child: Row(
                children: [
                  HugeIcon(
                    icon: item.icon,
                    size: 16,
                    color: selected ? palette.accent : palette.textSecondary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: _highlightLabel(
                          item.label,
                          RuyiTextStyles.body.copyWith(
                            color: palette.textPrimary,
                            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                          ),
                          palette.accent,
                          highlightBackground:
                              item.accentSoftMatch ? palette.accentSoft : null,
                        ),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (item.hint.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 180),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: selected
                              ? palette.bgCanvas.withValues(alpha: 0.75)
                              : palette.bgSubtle.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(RuyiRadius.sm),
                          border: Border.all(
                            color: palette.borderHairline.withValues(alpha: 0.8),
                          ),
                        ),
                        child: Text(
                          item.hint,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.micro.copyWith(
                            
                            fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                            color: palette.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        ),
      ));
    }

    return Dialog(
      backgroundColor: palette.bgCanvas,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RuyiRadius.lg),
        side: BorderSide(color: palette.borderHairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Container(
        width: 580,
        height: 460,
        decoration: BoxDecoration(
          color: palette.bgCanvas,
          boxShadow: context.tokens.elevationHigh,
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Focus(
                onKeyEvent: (_, event) => _handleKey(wbState, event),
                child: TextField(
                  controller: _ctrl,
                  focusNode: _focus,
                  autofocus: true,
                  onChanged: _onQueryChanged,
                  style: RuyiTextStyles.body.copyWith( color: palette.textPrimary),
                  decoration: InputDecoration(
                    hintText: l10n.commandPaletteHint,
                    prefixIcon: Padding(
                      padding: const EdgeInsets.all(8),
                      child: HugeIcon(
                        icon: RuyiIcons.search,
                        size: 16,
                        color: palette.textMuted,
                      ),
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    isDense: true,
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            if (_query.trim().length >= 2)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                decoration: BoxDecoration(
                  color: palette.bgSubtle.withValues(alpha: 0.45),
                  border: Border(
                    bottom: BorderSide(color: palette.borderHairline),
                  ),
                ),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    _PaletteFilterChip(
                      label: tr(context, en: 'All', zh: '全部'),
                      selected: _messageFilter == 'all',
                      onTap: () => _setMessageFilter('all'),
                    ),
                    _PaletteFilterChip(
                      label: tr(context, en: 'User', zh: '用户'),
                      selected: _messageFilter == 'user',
                      onTap: () => _setMessageFilter('user'),
                    ),
                    _PaletteFilterChip(
                      label: tr(context, en: 'Assistant', zh: '助手'),
                      selected: _messageFilter == 'assistant',
                      onTap: () => _setMessageFilter('assistant'),
                    ),
                    _PaletteFilterChip(
                      label: tr(context, en: 'Tools', zh: '工具'),
                      selected: _messageFilter == 'tool',
                      onTap: () => _setMessageFilter('tool'),
                    ),
                    _PaletteFilterChip(
                      label: tr(context, en: 'Titles', zh: '标题'),
                      selected: _messageFilter == 'title',
                      onTap: () => _setMessageFilter('title'),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: rows.isEmpty
                  ? Center(
                      child: Text(
                        tr(context, en: 'No matching commands', zh: '没有匹配的命令'),
                        style: RuyiTextStyles.bodySmall.copyWith( color: palette.textMuted),
                      ),
                    )
                  : ListView(
                      controller: _scroll,
                      padding: const EdgeInsets.only(top: 4, bottom: 8),
                      children: rows,
                    ),
            ),
            if (_query.trim().length >= 2 &&
                (_messageHasMore || _messageLoadingMore)) ...[
              const Divider(height: 1),
              SizedBox(
                height: 38,
                child: TextButton.icon(
                  key: const ValueKey('load-more-message-hits'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: _messageLoadingMore ? null : _loadMoreMessages,
                  icon: _messageLoadingMore
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.6),
                        )
                      : HugeIcon(
                          icon: RuyiIcons.chevronDown,
                          size: 14,
                          color: palette.textSecondary,
                        ),
                  label: Text(
                    _messageLoadingMore
                        ? tr(context, en: 'Loading messages…', zh: '正在加载消息…')
                        : tr(context, en: 'Load more messages', zh: '加载更多消息'),
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ),
            ],
            const Divider(height: 1),
            Container(
              key: const ValueKey('command_palette_footer'),
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: palette.bgSidebar),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr(
                        context,
                        en: '↑↓ Select · ⏎ Open · esc Close',
                        zh: '↑↓ 选择 · ⏎ 打开 · esc 关闭',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.caption.copyWith(
                        color: palette.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    tr(
                      context,
                      en: '${entries.length} results',
                      zh: '${entries.length} 项结果',
                    ),
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textMuted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaletteFilterChip extends StatelessWidget {
  const _PaletteFilterChip({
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
              style: RuyiTextStyles.micro.copyWith(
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
