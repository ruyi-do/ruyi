import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../app/di/injection.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../domain/entities/workbench_entities.dart';
import '../../domain/repositories/workbench_repository.dart';
import '../../domain/usecases/diff_parser.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/inspector_tab.dart';
import '../bloc/workbench_state.dart';
import 'composer_bar.dart';
import 'context_breakdown_dialog.dart';
import 'inspector_tab_spec.dart';

/// Shared session overview & tool launcher content.
///
/// Used both in the top-right "Show Session Panel" popover and inside the
/// right sidebar when no secondary tool view is active.
class SessionOverviewContent extends StatefulWidget {
  const SessionOverviewContent({
    super.key,
    required this.onSelectTab,
    this.showHeader = true,
    this.compact = false,
  });

  final ValueChanged<InspectorTabKind> onSelectTab;
  final bool showHeader;
  final bool compact;

  static bool shouldRebuild(WorkbenchState prev, WorkbenchState next) =>
      prev.activeSessionId != next.activeSessionId ||
      prev.sessions != next.sessions ||
      prev.gitStatus != next.gitStatus ||
      prev.skills != next.skills ||
      prev.models != next.models ||
      prev.session.activeDiff != next.session.activeDiff ||
      prev.session.cards != next.session.cards ||
      prev.session.jobs != next.session.jobs ||
      prev.session.activeModel != next.session.activeModel ||
      prev.session.metrics != next.session.metrics ||
      prev.session.trustByTurn != next.session.trustByTurn ||
      prev.session.turn != next.session.turn;

  @override
  State<SessionOverviewContent> createState() => _SessionOverviewContentState();
}

class _SessionOverviewContentState extends State<SessionOverviewContent> {
  static const _parser = UnifiedDiffParser();
  static final RegExp _skillCmdRe =
      RegExp(r'(?:^|\s)/([a-zA-Z0-9][a-zA-Z0-9_-]{1,40})\b');
  static const Duration _mcpCacheTtl = Duration(seconds: 15);
  static List<McpServerStatusEntity>? _cachedMcpServers;
  static DateTime? _cachedMcpAt;

  List<McpServerStatusEntity> _mcpServers = const [];
  bool _mcpLoaded = false;

  String? _cachedDiffText;
  String? _pendingDiffText;
  List<DiffFileSection> _cachedDiffSections = const <DiffFileSection>[];
  int _cachedDiffAdded = 0;
  int _cachedDiffRemoved = 0;

  List<TimelineCard>? _cachedSkillsCards;
  List<SkillEntity>? _cachedSkillsList;
  List<String> _cachedUsedSkills = const <String>[];

  @override
  void initState() {
    super.initState();
    final cached = _cachedMcpServers;
    final cachedAt = _cachedMcpAt;
    if (cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < _mcpCacheTtl) {
      _mcpServers = cached;
      _mcpLoaded = true;
    } else {
      unawaited(_loadMcpServers());
    }
  }

  Future<void> _loadMcpServers() async {
    try {
      final result = await sl<WorkbenchRepository>().listMcpServers();
      final filtered = result.servers
          .where((s) => s.enabled || s.status == 'connected' || s.error.isNotEmpty)
          .toList(growable: false);
      _cachedMcpServers = filtered;
      _cachedMcpAt = DateTime.now();
      if (!mounted) return;
      setState(() {
        _mcpServers = filtered;
        _mcpLoaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _mcpLoaded = true);
    }
  }

  void _ensureDiffParsed(String? rawDiff) {
    if (rawDiff == null || rawDiff.isEmpty) {
      _pendingDiffText = null;
      if (_cachedDiffText != null) {
        _cachedDiffText = null;
        _cachedDiffSections = const <DiffFileSection>[];
        _cachedDiffAdded = 0;
        _cachedDiffRemoved = 0;
      }
      return;
    }
    if (identical(rawDiff, _cachedDiffText) || rawDiff == _cachedDiffText) {
      _pendingDiffText = null;
      return;
    }
    if (rawDiff.length < UnifiedDiffParser.asyncIsolateThreshold) {
      _pendingDiffText = null;
      final sections = _parser.parseSections(rawDiff);
      _cachedDiffText = rawDiff;
      _cachedDiffSections = sections;
      _cachedDiffAdded = sections.fold<int>(0, (sum, s) => sum + s.addedCount);
      _cachedDiffRemoved = sections.fold<int>(0, (sum, s) => sum + s.removedCount);
      return;
    }
    if (identical(rawDiff, _pendingDiffText) || rawDiff == _pendingDiffText) {
      return;
    }
    _pendingDiffText = rawDiff;
    unawaited(_parseDiffAsync(rawDiff));
  }

  Future<void> _parseDiffAsync(String rawDiff) async {
    final sections = await _parser.parseSectionsAsync(rawDiff);
    if (!mounted) return;
    if (!identical(rawDiff, _pendingDiffText) && rawDiff != _pendingDiffText) {
      return;
    }
    setState(() {
      _cachedDiffText = rawDiff;
      _pendingDiffText = null;
      _cachedDiffSections = sections;
      _cachedDiffAdded = sections.fold<int>(0, (sum, s) => sum + s.addedCount);
      _cachedDiffRemoved = sections.fold<int>(0, (sum, s) => sum + s.removedCount);
    });
  }

  /// Extracts skill names actually referenced/invoked in the current session.
  List<String> _extractUsedSkills(WorkbenchState state) {
    if (identical(state.session.cards, _cachedSkillsCards) &&
        identical(state.skills, _cachedSkillsList)) {
      return _cachedUsedSkills;
    }
    final knownSkills = state.skills.map((s) => s.name.trim()).where((s) => s.isNotEmpty).toList();
    if (knownSkills.isEmpty && state.session.cards.isEmpty) {
      _cachedSkillsCards = state.session.cards;
      _cachedSkillsList = state.skills;
      _cachedUsedSkills = const [];
      return const [];
    }
    final used = <String>{};
    for (final card in state.session.cards) {
      final title = card.title.toLowerCase();
      final body = card.body;
      if (card.kind.name == 'user') {
        for (final m in _skillCmdRe.allMatches(body)) {
          final name = m.group(1);
          if (name != null && knownSkills.any((k) => k.toLowerCase() == name.toLowerCase())) {
            used.add(knownSkills.firstWhere((k) => k.toLowerCase() == name.toLowerCase()));
          }
        }
      }
      if (card.kind.name == 'tool') {
        final lowerBody = body.toLowerCase();
        final lowerSource = '${card.title}\n$body'.toLowerCase();
        final toolName = title.trim();
        for (final skill in knownSkills) {
          final lower = skill.toLowerCase();
          if (_matchesSkillPath(lowerSource, lower)) {
            used.add(skill);
            continue;
          }
          if (_isExplicitSkillTool(toolName) &&
              _matchesSkillToken(lowerBody, lower)) {
            used.add(skill);
            continue;
          }
          if (lower.length < 3) continue;
          if (_matchesSkillToken(lowerBody, lower)) {
            used.add(skill);
          }
        }
      }
    }
    final result = used.toList(growable: false);
    _cachedSkillsCards = state.session.cards;
    _cachedSkillsList = state.skills;
    _cachedUsedSkills = result;
    return result;
  }

  static bool _matchesSkillPath(String text, String lowerName) {
    final escaped = RegExp.escape(lowerName);
    final directory = RegExp(
      r'''(?:^|[^a-z0-9._-])skills[/\\]NAME(?=[/\\\s"'`.,;:)\]\}]|$)'''
          .replaceFirst('NAME', escaped),
      caseSensitive: false,
    );
    final skillFile = RegExp(
      r'''(?:^|[^a-z0-9._-])NAME[/\\]skill\.md(?=[/\\\s"'`.,;:)\]\}]|$)'''
          .replaceFirst('NAME', escaped),
      caseSensitive: false,
    );
    return directory.hasMatch(text) || skillFile.hasMatch(text);
  }

  static bool _isExplicitSkillTool(String toolName) {
    final normalized = toolName.trim().toLowerCase();
    return normalized == 'skill' ||
        normalized == 'use_skill' ||
        normalized == 'load_skill' ||
        normalized.startsWith('skill_') ||
        normalized.endsWith('_skill');
  }

  static bool _matchesSkillToken(String text, String lowerName) {
    final pattern = RegExp(
      r'''(?:^|[\s/:"'`(\[])(?:TOKEN)(?:\$|[\s/:"'`.,;)\]])'''
          .replaceFirst('TOKEN', RegExp.escape(lowerName)),
      caseSensitive: false,
    );
    return pattern.hasMatch(text);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final hPad = widget.compact ? 8.0 : RuyiSpace.sm;
    final hostState = context.watch<HostBloc>().state;

    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: SessionOverviewContent.shouldRebuild,
      builder: (context, state) {
        final diff = state.session.activeDiff;
        _ensureDiffParsed(diff?.diff);
        final sections = _cachedDiffSections;
        final totalAdded = _cachedDiffAdded;
        final totalRemoved = _cachedDiffRemoved;
        final dirtyCount = state.gitStatus?.changedCount ?? 0;
        final usedSkills = _extractUsedSkills(state);
        final activeMcp = _mcpLoaded
            ? _mcpServers.where((s) => s.status == 'connected' || s.error.isNotEmpty).toList()
            : const <McpServerStatusEntity>[];
        final matchedSessions =
            state.sessions.where((s) => s.sessionId == state.activeSessionId);
        final activeSession = matchedSessions.isEmpty ? null : matchedSessions.first;
        final wsPath = activeSession != null && activeSession.workspaceRoots.isNotEmpty
            ? activeSession.workspaceRoots.first
            : hostState.workspaceRoot;
        final wsName = p.basename(wsPath).isEmpty ? wsPath : p.basename(wsPath);
        final hostLabel = hostState.endpoint == null
            ? l10n.disconnected
            : (hostState.endpoint!.managed ? l10n.localLabel : l10n.remoteLabel);
        final reviewSpec = inspectorTabSpec(context, InspectorTabKind.review);
        final filesSpec = inspectorTabSpec(context, InspectorTabKind.files);
        final terminalSpec = inspectorTabSpec(context, InspectorTabKind.terminal);
        final browserSpec = inspectorTabSpec(context, InspectorTabKind.browser);

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.showHeader)
              Padding(
                padding: EdgeInsets.fromLTRB(hPad + 4, widget.compact ? 8 : 8, hPad + 4, 4),
                child: Text(
                  tr(context, en: 'Overview', zh: '概览'),
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 2),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _LauncherRow(
                    key: const ValueKey('overview_entry_diff'),
                    icon: reviewSpec.icon,
                    label: reviewSpec.label,
                    trailing: (sections.isNotEmpty)
                        ? Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: '+$totalAdded',
                                  style: TextStyle(color: palette.diffAddedText),
                                ),
                                const TextSpan(text: ' '),
                                TextSpan(
                                  text: '-$totalRemoved',
                                  style: TextStyle(color: palette.diffRemovedText),
                                ),
                              ],
                            ),
                            style: RuyiTextStyles.mono.copyWith(
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          )
                        : (dirtyCount > 0
                            ? Text(
                                '$dirtyCount',
                                style: RuyiTextStyles.caption.copyWith(
                                  color: palette.warning,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              )
                            : null),
                    onTap: () => widget.onSelectTab(InspectorTabKind.review),
                  ),
                  _LauncherRow(
                    key: const ValueKey('overview_entry_files'),
                    icon: filesSpec.icon,
                    label: filesSpec.label,
                    onTap: () => widget.onSelectTab(InspectorTabKind.files),
                  ),
                  _LauncherRow(
                    key: const ValueKey('overview_entry_terminal'),
                    icon: terminalSpec.icon,
                    label: terminalSpec.label,
                    onTap: () => widget.onSelectTab(InspectorTabKind.terminal),
                  ),
                  _LauncherRow(
                    key: const ValueKey('overview_entry_browser'),
                    icon: browserSpec.icon,
                    label: browserSpec.label,
                    onTap: () => widget.onSelectTab(InspectorTabKind.browser),
                  ),
                ],
              ),
            ),
            if (state.session.jobs.isNotEmpty) ...[
            const SizedBox(height: 6),
            Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.65)),
            Padding(
              padding: EdgeInsets.fromLTRB(hPad + 4, 8, hPad + 4, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Text(
                        l10n.backgroundJobs,
                        style: RuyiTextStyles.caption.copyWith(
                          color: palette.textMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (state.session.jobs.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        _CountBadge(count: state.session.jobs.length),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (state.session.jobs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        l10n.noBackgroundJobs,
                        style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                      ),
                    )
                  else ...[
                    for (final job in state.session.jobs.take(3))
                      InkWell(
                        borderRadius: RuyiRadius.radiusSm,
                        onTap: () {
                          context
                              .read<WorkbenchBloc>()
                              .add(WorkbenchJobOutputRequested(job.jobId));
                          widget.onSelectTab(InspectorTabKind.terminal);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                          child: Row(
                            children: [
                              HugeIcon(
                                icon: RuyiIcons.shell,
                                size: 13,
                                color: job.status == 'running'
                                    ? palette.accent
                                    : palette.textMuted,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  job.command,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: RuyiTextStyles.caption.copyWith(
                                    color: palette.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    InkWell(
                      borderRadius: RuyiRadius.radiusSm,
                      onTap: () => widget.onSelectTab(InspectorTabKind.terminal),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                        child: Text(
                          l10n.viewAll,
                          style: RuyiTextStyles.caption.copyWith(
                            color: palette.textMuted,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.65)),
            ],
            Padding(
              padding: EdgeInsets.fromLTRB(hPad + 4, 8, hPad + 4, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Text(
                        tr(context, en: 'Skills & MCP', zh: 'Skills 与 MCP'),
                        style: RuyiTextStyles.caption.copyWith(
                          color: palette.textMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (usedSkills.isNotEmpty || activeMcp.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        _CountBadge(count: usedSkills.length + activeMcp.length),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (usedSkills.isEmpty && activeMcp.isEmpty)
                    Text(
                      tr(
                        context,
                        en: 'No skills used or MCP connected yet',
                        zh: '暂无已使用技能或已连接 MCP',
                      ),
                      style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                    ),
                  for (final skill in usedSkills.take(5))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3.5, horizontal: 2),
                      child: Row(
                        children: [
                          HugeIcon(
                            icon: RuyiIcons.sparkles,
                            size: 13,
                            color: palette.textSecondary,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              skill,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: RuyiTextStyles.caption.copyWith(
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  for (final server in activeMcp.take(5))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3.5, horizontal: 2),
                      child: Row(
                        children: [
                          Container(
                            width: 6.5,
                            height: 6.5,
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: server.error.isNotEmpty
                                  ? palette.error
                                  : palette.success,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Tooltip(
                              message: server.error.isNotEmpty ? server.error : server.name,
                              child: Text(
                                server.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: RuyiTextStyles.caption.copyWith(
                                  color: server.error.isNotEmpty
                                      ? palette.error
                                      : palette.textPrimary,
                                ),
                              ),
                            ),
                          ),
                          if (server.toolCount > 0 && server.error.isEmpty)
                            Text(
                              '${server.toolCount}',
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
            Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.65)),
            _EnvironmentSection(
              workspaceName: wsName,
              workspacePath: wsPath,
              branch: state.gitStatus != null &&
                      state.gitStatus!.isRepo &&
                      state.gitStatus!.branch.isNotEmpty
                  ? state.gitStatus!.branch
                  : null,
              dirty: state.gitStatus?.dirty ?? false,
              changedCount: state.gitStatus?.changedCount ?? 0,
              hostLabel: hostLabel,
              activeModel: state.session.activeModel,
              revealLabel: l10n.revealInFinder,
            ),
            Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.65)),
            Padding(
              padding: EdgeInsets.fromLTRB(hPad + 4, 8, hPad + 4, 8),
              child: _ContextUsageSection(
                state: state,
                skillsCount: usedSkills.length,
              ),
            ),
            const SizedBox(height: 4),
          ],
        );
      },
    );
  }
}

class _EnvironmentSection extends StatefulWidget {
  const _EnvironmentSection({
    required this.workspaceName,
    required this.workspacePath,
    required this.branch,
    required this.dirty,
    required this.changedCount,
    required this.hostLabel,
    required this.activeModel,
    required this.revealLabel,
  });

  final String workspaceName;
  final String workspacePath;
  final String? branch;
  final bool dirty;
  final int changedCount;
  final String hostLabel;
  final String activeModel;
  final String revealLabel;

  @override
  State<_EnvironmentSection> createState() => _EnvironmentSectionState();
}

class _EnvironmentSectionState extends State<_EnvironmentSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final parts = <String>[
      if (widget.workspaceName.isNotEmpty) widget.workspaceName,
      if (widget.branch != null && widget.branch!.isNotEmpty)
        widget.dirty ? '${widget.branch} · ${widget.changedCount}' : widget.branch!,
    ];
    final summary = parts.isEmpty ? widget.hostLabel : parts.join(' · ');
    final modelName = widget.activeModel.contains('/')
        ? widget.activeModel.split('/').last
        : widget.activeModel;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 36,
          child: InkWell(
            key: const ValueKey('inspector_environment_row'),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  HugeIcon(
                    icon: RuyiIcons.folder,
                    size: 13,
                    color: palette.textMuted,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.caption.copyWith(
                        color: palette.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  HugeIcon(
                    icon: _expanded ? RuyiIcons.chevronUp : RuyiIcons.chevronDown,
                    size: 13,
                    color: palette.textMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.workspaceName.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        HugeIcon(
                          icon: RuyiIcons.folder,
                          size: 13,
                          color: palette.textMuted,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Tooltip(
                            message: widget.workspacePath,
                            child: Text(
                              widget.workspacePath.isNotEmpty
                                  ? widget.workspacePath
                                  : widget.workspaceName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: RuyiTextStyles.caption.copyWith(
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                        ),
                        if (widget.workspacePath.isNotEmpty)
                          Tooltip(
                            message: widget.revealLabel,
                            child: InkWell(
                              key: const ValueKey('inspector_environment_reveal'),
                              borderRadius: RuyiRadius.radiusSm,
                              onTap: () =>
                                  MacosBridge.revealInFinder(widget.workspacePath),
                              child: SizedBox(
                                width: 28,
                                height: 28,
                                child: Center(
                                  child: HugeIcon(
                                    icon: RuyiIcons.externalLink,
                                    size: 12.5,
                                    color: palette.textMuted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (widget.branch != null && widget.branch!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        HugeIcon(
                          icon: RuyiIcons.gitBranch,
                          size: 13,
                          color: widget.dirty ? palette.warning : palette.textMuted,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            widget.dirty
                                ? '${widget.branch} · ${widget.changedCount}'
                                : widget.branch!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RuyiTextStyles.caption.copyWith(
                              color: widget.dirty
                                  ? palette.warning
                                  : palette.textPrimary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      HugeIcon(
                        icon: RuyiIcons.desktop,
                        size: 13,
                        color: palette.textMuted,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          widget.hostLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.caption.copyWith(
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                      if (modelName.isNotEmpty)
                        Flexible(
                          child: Text(
                            modelName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: RuyiTextStyles.caption.copyWith(
                              color: palette.textMuted,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ContextUsageSection extends StatelessWidget {
  const _ContextUsageSection({
    required this.state,
    required this.skillsCount,
  });

  final WorkbenchState state;
  final int skillsCount;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    ModelEntity? currentModel;
    for (final m in state.models) {
      if (m.id == state.session.activeModel) {
        currentModel = m;
        break;
      }
    }
    final contextLimit = (currentModel != null && currentModel.contextLimit > 0)
        ? currentModel.contextLimit
        : 128000;
    final metrics = state.session.metrics;
    final contextTokens = (metrics?.contextTokens ?? 0) > 0
        ? metrics!.contextTokens
        : (metrics?.inputTokens ?? 0);
    final cacheTokens = metrics?.cacheReadTokens ?? 0;
    final cacheWriteTokens = metrics?.cacheWriteTokens ?? 0;
    final outputTokens = metrics?.outputTokens ?? 0;
    final inputOnly =
        ((metrics?.inputTokens ?? 0) - cacheTokens - cacheWriteTokens).clamp(0, 1 << 30);
    final totalForBar = contextLimit <= 0 ? 1 : contextLimit;
    final usedFlex = (contextTokens / totalForBar * 1000).round().clamp(0, 1000);
    final remFlex = (1000 - usedFlex).clamp(0, 1000);
    final cumulativeSum = cacheTokens + cacheWriteTokens + inputOnly + outputTokens;
    int cacheFlex = 0;
    int cacheWriteFlex = 0;
    int inputFlex = 0;
    int outFlex = 0;
    if (usedFlex > 0) {
      if (cumulativeSum > 0) {
        cacheFlex = (usedFlex * cacheTokens / cumulativeSum).round().clamp(0, usedFlex);
        cacheWriteFlex =
            (usedFlex * cacheWriteTokens / cumulativeSum).round().clamp(0, usedFlex - cacheFlex);
        inputFlex = (usedFlex * inputOnly / cumulativeSum)
            .round()
            .clamp(0, usedFlex - cacheFlex - cacheWriteFlex);
        outFlex = (usedFlex - cacheFlex - cacheWriteFlex - inputFlex).clamp(0, usedFlex);
      } else {
        inputFlex = usedFlex;
      }
    }
    final pct = ((contextTokens / totalForBar) * 100).clamp(0.0, 100.0);

    final turnKeys = state.session.trustByTurn.keys.toList()..sort();
    final recentKeys =
        turnKeys.length > 16 ? turnKeys.sublist(turnKeys.length - 16) : turnKeys;
    var maxTurnTotal = 1;
    for (final k in recentKeys) {
      final t = state.session.trustByTurn[k]!;
      final sum = (t.inputTokens ?? 0) + (t.outputTokens ?? 0) + (t.cacheReadTokens ?? 0);
      if (sum > maxTurnTotal) maxTurnTotal = sum;
    }

    final toolCount = metrics?.toolResults ?? 0;
    final totalTokens = metrics?.totalTokens ?? 0;
    final turnCount = (metrics?.turns ?? 0) > state.session.turn
        ? metrics!.turns
        : state.session.turn;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          tr(context, en: 'Context usage', zh: '上下文占用'),
          style: RuyiTextStyles.caption.copyWith(
            color: palette.textMuted,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        InkWell(
          key: const ValueKey('inspector_context_row'),
          borderRadius: RuyiRadius.radiusSm,
          onTap: () => showContextBreakdownDialog(
            context,
            contextLimit: contextLimit,
            contextTokens: contextTokens,
            metrics: metrics,
            enabledSkillsCount:
                state.skills.where((skill) => skill.enabled).length,
            canCompact: state.activeSessionId != null &&
                !state.session.turnRunning &&
                state.connected,
            onCompact: () => context
                .read<WorkbenchBloc>()
                .add(const WorkbenchCompactRequested()),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: ComposerBar.formatCompactTokens(contextTokens),
                          style: RuyiTextStyles.caption.copyWith(
                            fontWeight: FontWeight.w700,
                            color: palette.textPrimary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        TextSpan(
                          text: ' / ${ComposerBar.formatCompactTokens(contextLimit)} tokens',
                          style: RuyiTextStyles.caption.copyWith(
                            color: palette.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        TextSpan(
                          text: ' · ${pct.toStringAsFixed(1)}%',
                          style: RuyiTextStyles.caption.copyWith(
                            fontWeight: FontWeight.w700,
                            color: palette.textPrimary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (totalTokens > 0)
                          TextSpan(
                            text: tr(
                              context,
                              en:
                                  ' · total ${ComposerBar.formatCompactTokens(totalTokens)}',
                              zh:
                                  ' · 累计 ${ComposerBar.formatCompactTokens(totalTokens)}',
                            ),
                            style: RuyiTextStyles.caption.copyWith(
                              color: palette.textMuted,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 2),
                HugeIcon(
                  icon: RuyiIcons.chevronRight,
                  size: 13,
                  color: palette.textMuted,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(RuyiRadius.pill),
          child: SizedBox(
            height: 7,
            child: Row(
              children: [
                if (cacheFlex > 0)
                  Expanded(flex: cacheFlex, child: Container(color: palette.accent)),
                if (cacheWriteFlex > 0)
                  Expanded(flex: cacheWriteFlex, child: Container(color: palette.warning)),
                if (inputFlex > 0)
                  Expanded(flex: inputFlex, child: Container(color: palette.blue)),
                if (outFlex > 0)
                  Expanded(flex: outFlex, child: Container(color: palette.success)),
                if (remFlex > 0)
                  Expanded(
                    flex: remFlex,
                    child: Container(color: palette.bgSubtle),
                  ),
              ],
            ),
          ),
        ),
        if (recentKeys.isNotEmpty) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        tr(context, en: 'Turn activity', zh: '本轮活动'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.caption.copyWith(
                          color: palette.textMuted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Tooltip(
                      message: tr(
                        context,
                        en: 'Each bar is one turn; height is token usage; colors split cache read, new input, and output.',
                        zh: '每根柱代表一轮；柱高为该轮 token 用量，颜色区分缓存读取、新增输入与输出。',
                      ),
                      child: HugeIcon(
                        icon: RuyiIcons.info,
                        size: 12,
                        color: palette.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              InkWell(
                borderRadius: RuyiRadius.radiusXs,
                onTap: () => _showTraceTimelineDialog(context, state),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tr(context, en: 'Timeline', zh: '时间线'),
                        style: RuyiTextStyles.caption.copyWith(
                          color: palette.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 2),
                      HugeIcon(
                        icon: RuyiIcons.chevronRight,
                        size: 12,
                        color: palette.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          LayoutBuilder(
            builder: (context, barConstraints) {
              final barCount = recentKeys.length.clamp(1, 16);
              final gaps = (barCount - 1) * 4.0;
              final barWidth =
                  ((barConstraints.maxWidth - gaps) / barCount).clamp(2.0, 20.0);
              return SizedBox(
                height: 36,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i < barCount; i++)
                      Padding(
                        padding: EdgeInsets.only(right: i == barCount - 1 ? 0 : 4),
                        child: SizedBox(
                          width: barWidth,
                          child: _TurnMiniBar(
                            key: ValueKey('turn_activity_bar_$i'),
                            stats: state.session.trustByTurn[recentKeys[i]]!,
                            maxTotal: maxTurnTotal,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 10,
            runSpacing: 2,
            children: [
              _TurnLegendDot(
                palette: palette,
                color: palette.accent,
                label: tr(context, en: 'Cache read', zh: '缓存读取'),
              ),
              _TurnLegendDot(
                palette: palette,
                color: palette.blue,
                label: tr(context, en: 'New input', zh: '新增输入'),
              ),
              _TurnLegendDot(
                palette: palette,
                color: palette.success,
                label: tr(context, en: 'Output', zh: '输出'),
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 2,
          children: [
            _ContextFootStat(
              value: '$toolCount',
              label: tr(context, en: 'tools', zh: '工具'),
            ),
            _ContextFootStat(
              value: '$skillsCount',
              label: tr(context, en: 'skills', zh: '技能'),
            ),
            _ContextFootStat(
              value: '$turnCount',
              label: tr(context, en: 'turns', zh: '轮次'),
            ),
          ],
        ),
      ],
    );
  }
}

class _TurnMiniBar extends StatelessWidget {
  const _TurnMiniBar({
    super.key,
    required this.stats,
    required this.maxTotal,
  });

  final TurnTrustStats stats;
  final int maxTotal;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final c = (stats.cacheReadTokens ?? 0).clamp(0, 1 << 30);
    final i = ((stats.inputTokens ?? 0) - c).clamp(0, 1 << 30);
    final o = (stats.outputTokens ?? 0).clamp(0, 1 << 30);
    final total = c + i + o;
    const trackHeight = 36.0;
    final fillHeight = maxTotal <= 0 ? 0.0 : (total / maxTotal * trackHeight).clamp(3.0, trackHeight);

    final compactTotal = ComposerBar.formatCompactTokens(total);
    final parts = <String>[
      tr(
        context,
        en: 'Turn ${stats.turnIndex} · $compactTotal tok',
        zh: '第 ${stats.turnIndex} 轮 · $compactTotal token',
      ),
      if (c > 0)
        tr(
          context,
          en: 'cache ${ComposerBar.formatCompactTokens(c)}',
          zh: '缓存 ${ComposerBar.formatCompactTokens(c)}',
        ),
      if (i > 0)
        tr(
          context,
          en: 'in ${ComposerBar.formatCompactTokens(i)}',
          zh: '输入 ${ComposerBar.formatCompactTokens(i)}',
        ),
      if (o > 0)
        tr(
          context,
          en: 'out ${ComposerBar.formatCompactTokens(o)}',
          zh: '输出 ${ComposerBar.formatCompactTokens(o)}',
        ),
      if (stats.effectCount > 0)
        tr(
          context,
          en: '${stats.effectCount} effects',
          zh: '${stats.effectCount} 项副作用',
        ),
    ];

    return Tooltip(
      message: parts.join(' · '),
      child: Container(
        height: trackHeight,
        decoration: BoxDecoration(
          color: palette.bgSubtle.withValues(alpha: 0.65),
          borderRadius: RuyiRadius.radiusXs,
        ),
        alignment: Alignment.bottomCenter,
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          height: total > 0 ? fillHeight : 2,
          width: double.infinity,
          child: total <= 0
              ? Container(color: palette.bgHover)
              : Column(
                  children: [
                    if (o > 0)
                      Expanded(flex: o, child: Container(color: palette.success)),
                    if (i > 0)
                      Expanded(flex: i, child: Container(color: palette.blue)),
                    if (c > 0)
                      Expanded(flex: c, child: Container(color: palette.accent)),
                  ],
                ),
        ),
      ),
    );
  }
}

class _TurnLegendDot extends StatelessWidget {
  const _TurnLegendDot({
    required this.palette,
    required this.color,
    required this.label,
  });

  final RuyiPalette palette;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: RuyiTextStyles.micro.copyWith(color: palette.textMuted),
        ),
      ],
    );
  }
}

class _ContextFootStat extends StatelessWidget {
  const _ContextFootStat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$value ',
            style: RuyiTextStyles.caption.copyWith(
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          TextSpan(
            text: label,
            style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
          ),
        ],
      ),
    );
  }
}

void _showTraceTimelineDialog(BuildContext context, WorkbenchState state) {
  final keys = state.session.trustByTurn.keys.toList()..sort();
  final reversed = keys.reversed.toList(growable: false);

  showDialog<void>(
    context: context,
    builder: (ctx) {
      final palette = ctx.palette;
      return AlertDialog(
        title: Text(tr(ctx, en: 'Execution Trace', zh: '执行轨迹')),
        content: SizedBox(
          width: 440,
          child: reversed.isEmpty
              ? Text(
                  tr(ctx, en: 'No turn trace recorded yet.', zh: '暂无轮次轨迹记录。'),
                  style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 360),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: reversed.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.6)),
                    itemBuilder: (_, idx) {
                      final key = reversed[idx];
                      final t = state.session.trustByTurn[key]!;
                      final inT = t.inputTokens ?? 0;
                      final outT = t.outputTokens ?? 0;
                      final cacheT = t.cacheReadTokens ?? 0;
                      final total = inT + outT + cacheT;
                      final meta = <String>[
                        if (t.durationMs != null)
                          '${(t.durationMs! / 1000).toStringAsFixed(1)}s',
                        if (t.cacheHitPercent != null)
                          '${t.cacheHitPercent!.toStringAsFixed(0)}% ${tr(ctx, en: 'cache', zh: '缓存')}',
                        if (t.costUsd != null) '\$${t.costUsd!.toStringAsFixed(4)}',
                      ];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: palette.bgSubtle,
                                borderRadius: RuyiRadius.radiusXs,
                              ),
                              child: Text(
                                'T${t.turnIndex}',
                                style: RuyiTextStyles.mono.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: palette.textPrimary,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${ComposerBar.formatCompactTokens(total)} tokens',
                                    style: RuyiTextStyles.caption.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: palette.textPrimary,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                  if (meta.isNotEmpty)
                                    Text(
                                      meta.join(' · '),
                                      style: RuyiTextStyles.caption.copyWith(
                                        color: palette.textMuted,
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (t.model != null && t.model!.isNotEmpty)
                              Flexible(
                                child: Text(
                                  t.model!.contains('/')
                                      ? t.model!.split('/').last
                                      : t.model!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.right,
                                  style: RuyiTextStyles.caption.copyWith(
                                    color: palette.textMuted,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(MaterialLocalizations.of(ctx).closeButtonLabel),
          ),
        ],
      );
    },
  );
}

class _LauncherRow extends StatefulWidget {
  const _LauncherRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailing,
  });

  final List<List<dynamic>> icon;
  final String label;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  State<_LauncherRow> createState() => _LauncherRowState();
}

class _LauncherRowState extends State<_LauncherRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: RuyiMotion.effective(context, RuyiMotion.instant),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6.5),
          decoration: BoxDecoration(
            color: _hovered ? palette.bgHover.withValues(alpha: 0.7) : Colors.transparent,
            borderRadius: RuyiRadius.radiusSm,
          ),
          child: Row(
            children: [
              HugeIcon(
                icon: widget.icon,
                size: 14.5,
                color: _hovered ? palette.textPrimary : palette.textSecondary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.bodySmall.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (widget.trailing != null) ...[
                const SizedBox(width: 8),
                widget.trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 0.5),
      decoration: BoxDecoration(
        color: palette.bgSubtle,
        borderRadius: BorderRadius.circular(RuyiRadius.pill),
      ),
      child: Text(
        '$count',
        style: RuyiTextStyles.caption.copyWith(
          color: palette.textMuted,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
