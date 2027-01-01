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
        for (final skill in knownSkills) {
          final lower = skill.toLowerCase();
          if (title.contains(lower) ||
              (body.contains('SKILL.md') && body.toLowerCase().contains(lower))) {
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
            Padding(
              padding: EdgeInsets.fromLTRB(hPad + 4, 8, hPad + 4, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l10n.environmentSection,
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (wsName.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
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
                              message: wsPath,
                              child: Text(
                                wsName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: RuyiTextStyles.caption.copyWith(
                                  color: palette.textPrimary,
                                ),
                              ),
                            ),
                          ),
                          if (wsPath.isNotEmpty)
                            Tooltip(
                              message: l10n.revealInFinder,
                              child: InkWell(
                                borderRadius: RuyiRadius.radiusXs,
                                onTap: () => MacosBridge.revealInFinder(wsPath),
                                child: Padding(
                                  padding: const EdgeInsets.all(2),
                                  child: HugeIcon(
                                    icon: RuyiIcons.externalLink,
                                    size: 12.5,
                                    color: palette.textMuted,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (state.gitStatus != null &&
                      state.gitStatus!.isRepo &&
                      state.gitStatus!.branch.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                      child: Row(
                        children: [
                          HugeIcon(
                            icon: RuyiIcons.gitBranch,
                            size: 13,
                            color: state.gitStatus!.dirty
                                ? palette.warning
                                : palette.textMuted,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              state.gitStatus!.dirty
                                  ? '${state.gitStatus!.branch} · ${state.gitStatus!.changedCount}'
                                  : state.gitStatus!.branch,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: RuyiTextStyles.caption.copyWith(
                                color: state.gitStatus!.dirty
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
                    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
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
                            hostLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RuyiTextStyles.caption.copyWith(
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                        if (state.session.activeModel.isNotEmpty)
                          Flexible(
                            child: Text(
                              state.session.activeModel.contains('/')
                                  ? state.session.activeModel.split('/').last
                                  : state.session.activeModel,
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
    final turnCount = (metrics?.turns ?? 0) > state.session.turn
        ? metrics!.turns
        : state.session.turn;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          tr(context, en: 'Context', zh: '上下文'),
          style: RuyiTextStyles.caption.copyWith(
            color: palette.textMuted,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        InkWell(
          borderRadius: RuyiRadius.radiusSm,
          onTap: () => _showContextBreakdownDialog(
            context,
            state: state,
            contextLimit: contextLimit,
            contextTokens: contextTokens,
            cacheTokens: cacheTokens,
            cacheWriteTokens: cacheWriteTokens,
            inputOnly: inputOnly,
            outputTokens: outputTokens,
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
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${pct.toStringAsFixed(1)}%',
                  style: RuyiTextStyles.caption.copyWith(
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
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
              Text(
                tr(context, en: 'Delta', zh: '增量'),
                style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
              ),
              const Spacer(),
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
          SizedBox(
            height: 36,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < 16; i++) ...[
                  if (i > 0) const SizedBox(width: 2.5),
                  Expanded(
                    child: i < recentKeys.length
                        ? _TurnMiniBar(
                            stats: state.session.trustByTurn[recentKeys[i]]!,
                            maxTotal: maxTurnTotal,
                          )
                        : Container(
                            height: 36,
                            decoration: BoxDecoration(
                              color: palette.bgSubtle.withValues(alpha: 0.55),
                              borderRadius: RuyiRadius.radiusXs,
                            ),
                          ),
                  ),
                ],
              ],
            ),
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
  const _TurnMiniBar({required this.stats, required this.maxTotal});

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

    final parts = <String>[
      'T${stats.turnIndex} · ${ComposerBar.formatCompactTokens(total)} tok',
      if (c > 0) 'cache ${ComposerBar.formatCompactTokens(c)}',
      if (i > 0) 'in ${ComposerBar.formatCompactTokens(i)}',
      if (o > 0) 'out ${ComposerBar.formatCompactTokens(o)}',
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

void _showContextBreakdownDialog(
  BuildContext context, {
  required WorkbenchState state,
  required int contextLimit,
  required int contextTokens,
  required int cacheTokens,
  required int cacheWriteTokens,
  required int inputOnly,
  required int outputTokens,
}) {
  final remaining = (contextLimit - contextTokens).clamp(0, contextLimit);
  final cumulativeTotal = cacheTokens + cacheWriteTokens + inputOnly + outputTokens;
  final metrics = state.session.metrics;
  showDialog<void>(
    context: context,
    builder: (ctx) {
      final palette = ctx.palette;
      final windowDenom = contextLimit <= 0 ? 1 : contextLimit;
      final cumDenom = cumulativeTotal <= 0 ? 1 : cumulativeTotal;
      Widget row(Color color, String label, int tokens, {required int denom}) {
        final share = (tokens / denom * 100).clamp(0.0, 100.0);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: RuyiTextStyles.bodySmall.copyWith(color: palette.textPrimary),
                ),
              ),
              Text(
                ComposerBar.formatCompactTokens(tokens),
                style: RuyiTextStyles.mono.copyWith(
                  color: palette.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 44,
                child: Text(
                  '${share.toStringAsFixed(1)}%',
                  textAlign: TextAlign.right,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        );
      }

      return AlertDialog(
        title: Text(tr(ctx, en: 'Context Breakdown', zh: '上下文详情')),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr(ctx, en: 'Current window', zh: '当前窗口'),
                style: RuyiTextStyles.caption.copyWith(
                  color: palette.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${ComposerBar.formatCompactTokens(contextTokens)} / ${ComposerBar.formatCompactTokens(contextLimit)} tokens',
                style: RuyiTextStyles.mono.copyWith(
                  fontWeight: FontWeight.w600,
                  color: palette.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 6),
              row(
                palette.accent,
                tr(ctx, en: 'Used in window', zh: '当前窗口已用'),
                contextTokens,
                denom: windowDenom,
              ),
              row(
                palette.bgHover,
                tr(ctx, en: 'Remaining window', zh: '剩余窗口'),
                remaining,
                denom: windowDenom,
              ),
              const SizedBox(height: 10),
              Divider(height: 1, color: palette.borderHairline),
              const SizedBox(height: 10),
              Text(
                tr(ctx, en: 'Session cumulative', zh: '会话累计'),
                style: RuyiTextStyles.caption.copyWith(
                  color: palette.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              row(palette.accent, tr(ctx, en: 'Cache read', zh: '缓存读取'), cacheTokens, denom: cumDenom),
              row(palette.warning, tr(ctx, en: 'Cache write', zh: '缓存写入'), cacheWriteTokens, denom: cumDenom),
              row(palette.blue, tr(ctx, en: 'Fresh input', zh: '新增输入'), inputOnly, denom: cumDenom),
              row(palette.success, tr(ctx, en: 'Model output', zh: '模型输出'), outputTokens, denom: cumDenom),
              if (metrics != null) ...[
                const SizedBox(height: 8),
                Divider(height: 1, color: palette.borderHairline),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 16,
                  runSpacing: 6,
                  children: [
                    _ContextFootStat(
                      value: '\$${metrics.totalCostUsd.toStringAsFixed(4)}',
                      label: tr(ctx, en: 'cost', zh: '总费用'),
                    ),
                    _ContextFootStat(
                      value: metrics.cacheReported
                          ? '${(metrics.cacheHitRate * 100).toStringAsFixed(0)}%'
                          : 'n/a',
                      label: tr(ctx, en: 'cache hit', zh: '缓存命中'),
                    ),
                    _ContextFootStat(
                      value: '${metrics.compactions}',
                      label: tr(ctx, en: 'compactions', zh: '压缩次数'),
                    ),
                    _ContextFootStat(
                      value: '${metrics.seriesStartsTotal}',
                      label: tr(ctx, en: 'series starts', zh: '系列冷启动'),
                    ),
                    _ContextFootStat(
                      value: '${metrics.toolResults}',
                      label: tr(ctx, en: 'tool calls', zh: '工具调用'),
                    ),
                  ],
                ),
              ],
            ],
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
