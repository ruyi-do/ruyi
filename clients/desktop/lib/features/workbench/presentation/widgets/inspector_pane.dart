import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/ansi_parser.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/code_highlighter.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../app/di/injection.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../domain/entities/workbench_entities.dart';
import '../../domain/repositories/workbench_repository.dart';
import '../../domain/usecases/diff_parser.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';
import '../../data/services/review_comments_store.dart';
import 'file_preview_dialog.dart';
import 'inspector_file_viewer.dart';
import 'inspector_preview_tab.dart';
import 'inspector_terminal_tab.dart';

class _InspectorDockTab {
  const _InspectorDockTab({
    required this.index,
    required this.label,
    required this.shortcut,
    required this.icon,
    this.badge = 0,
  });

  final int index;
  final String label;
  final String shortcut;
  final List<List<dynamic>> icon;
  final int badge;
}

class InspectorPane extends StatelessWidget {
  const InspectorPane({
    super.key,
    required this.selectedTab,
    required this.onSelectTab,
    this.width = 330,
  });

  final int selectedTab;
  final ValueChanged<int> onSelectTab;
  final double width;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final dirtyCount = context.select<WorkbenchBloc, int>(
      (b) => b.state.gitStatus?.changedCount ?? 0,
    );
    final jobsCount = context.select<WorkbenchBloc, int>(
      (b) => b.state.jobs.where((j) => j.status == 'running').length,
    );
    final tabs = <_InspectorDockTab>[
      _InspectorDockTab(
        index: 0,
        label: tr(context, en: 'Overview', zh: '概览'),
        shortcut: '⌘1',
        icon: HugeIcons.strokeRoundedSparkles,
      ),
      _InspectorDockTab(
        index: 1,
        label: l10n.diffTab,
        shortcut: '⌘2',
        icon: HugeIcons.strokeRoundedFileDiff,
        badge: dirtyCount,
      ),
      _InspectorDockTab(
        index: 2,
        label: tr(context, en: 'Terminal', zh: '终端'),
        shortcut: '⌘3',
        icon: HugeIcons.strokeRoundedCommandLine,
        badge: jobsCount,
      ),
      _InspectorDockTab(
        index: 3,
        label: tr(context, en: 'Files', zh: '文件'),
        shortcut: '⌘4',
        icon: HugeIcons.strokeRoundedFolder01,
      ),
      _InspectorDockTab(
        index: 4,
        label: tr(context, en: 'Preview', zh: '预览'),
        shortcut: '⌘5',
        icon: HugeIcons.strokeRoundedGlobe02,
      ),
    ];
    final activeIndex = selectedTab.clamp(0, tabs.length - 1);
    final activeTab = tabs[activeIndex];
    return SizedBox(
      width: width,
      child: Material(
        color: palette.bgCanvas,
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: palette.borderHairline.withValues(alpha: 0.6),
              ),
            ),
          ),
          child: Column(
            children: [
              // Alma-style compact icon dock header: active title left, icon pills right.
              Container(
                height: 40,
                padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
                color: palette.bgSidebar,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        activeTab.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.caption.copyWith(
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: palette.bgSubtle,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: palette.borderHairline.withValues(alpha: 0.7),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final tab in tabs)
                            Tooltip(
                              message: '${tab.label} (${tab.shortcut})',
                              waitDuration: const Duration(milliseconds: 350),
                              child: InkWell(
                                key: ValueKey('inspector_tab_${tab.index}'),
                                onTap: () => onSelectTab(tab.index),
                                borderRadius: BorderRadius.circular(6),
                                child: AnimatedContainer(
                                  duration: RuyiMotion.effective(
                                    context,
                                    const Duration(milliseconds: 120),
                                  ),
                                  width: 28,
                                  height: 26,
                                  decoration: BoxDecoration(
                                    color: activeIndex == tab.index
                                        ? palette.bgCanvas
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(6),
                                    boxShadow: activeIndex == tab.index
                                        ? context.tokens.elevationLow
                                        : null,
                                  ),
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    alignment: Alignment.center,
                                    children: [
                                      HugeIcon(
                                        icon: tab.icon,
                                        size: 14,
                                        color: activeIndex == tab.index
                                            ? palette.accent
                                            : palette.textMuted,
                                      ),
                                      if (tab.badge > 0)
                                        Positioned(
                                          right: 2,
                                          top: 2,
                                          child: Container(
                                            constraints: const BoxConstraints(minWidth: 6, minHeight: 6),
                                            padding: const EdgeInsets.symmetric(horizontal: 3),
                                            decoration: BoxDecoration(
                                              color: tab.index == 1
                                                  ? palette.warning
                                                  : palette.accent,
                                              borderRadius: BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              tab.badge > 9 ? '9+' : '${tab.badge}',
                                              textAlign: TextAlign.center,
                                              style: RuyiTextStyles.caption.copyWith(
                                                fontSize: 8.5,
                                                height: 1.2,
                                                fontWeight: FontWeight.w700,
                                                color: palette.bgCanvas,
                                              ),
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
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: IndexedStack(
                  index: activeIndex,
                  children: [
                    _OverviewInspector(onSelectTab: onSelectTab),
                    const _DiffInspector(),
                    InspectorTerminalTab(
                      jobsBuilder: (_) => const _JobsInspector(),
                    ),
                    const _FilesInspector(),
                    const InspectorPreviewTab(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OverviewInspector extends StatelessWidget {
  const _OverviewInspector({required this.onSelectTab});

  static const _parser = UnifiedDiffParser();
  final ValueChanged<int> onSelectTab;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final hostState = context.watch<HostBloc>().state;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      builder: (context, state) {
        final metrics = state.metrics;
        final diff = state.activeDiff;
        final sections = diff == null
            ? const <DiffFileSection>[]
            : _parser.parseSections(diff.diff);
        final totalAdded = sections.fold<int>(0, (sum, s) => sum + s.addedCount);
        final totalRemoved = sections.fold<int>(0, (sum, s) => sum + s.removedCount);

        String? latestAssistant;
        for (final card in state.cards.reversed) {
          if (card.kind.name == 'assistant' && card.body.trim().isNotEmpty) {
            latestAssistant = card.body.trim();
            break;
          }
        }

        final matchedSessions = state.sessions.where((s) => s.sessionId == state.activeSessionId);
        final activeSession = matchedSessions.isEmpty ? null : matchedSessions.first;
        final wsPath = activeSession != null && activeSession.workspaceRoots.isNotEmpty
            ? activeSession.workspaceRoots.first
            : hostState.workspaceRoot;
        final wsName = p.basename(wsPath).isEmpty ? wsPath : p.basename(wsPath);

        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.bgSubtle,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      HugeIcon(
                        icon: HugeIcons.strokeRoundedSparkles,
                        size: 14,
                        color: palette.accent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          state.activeSessionId == null
                              ? l10n.noActiveSession
                              : state.turnRunning
                                  ? l10n.runningTurn(state.turn)
                                  : l10n.turnAndStep(state.turn, state.step),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    latestAssistant ??
                        (state.activeSessionId == null
                            ? l10n.createOrSelectHint
                            : l10n.readyForInstruction),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: palette.textSecondary,
                    ),
                  ),
                  if (metrics != null) ...[
                    const SizedBox(height: 10),
                    const Divider(height: 1),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(child: _MiniMetric(label: l10n.metricTurns, value: '${metrics.turns}')),
                        Flexible(child: _MiniMetric(label: l10n.metricTools, value: '${metrics.toolResults}')),
                        Flexible(
                          child: _MiniMetric(
                            label: l10n.metricCache,
                            value: '${(metrics.cacheHitRate * 100).toStringAsFixed(0)}%',
                          ),
                        ),
                        Flexible(
                          child: _MiniMetric(
                            label: l10n.metricCost,
                            value: '\$${metrics.totalCostUsd.toStringAsFixed(3)}',
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            _SectionHeader(
              title: tr(context, en: 'Trust & Runtime', zh: '信任与运行时'),
            ),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (state.activeModel.isNotEmpty) ...[
                        Row(
                          children: [
                            HugeIcon(
                              icon: HugeIcons.strokeRoundedBrain02,
                              size: 13,
                              color: palette.textMuted,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${state.activeModel.contains('/') ? state.activeModel.split('/').last : state.activeModel} · ${state.thinkingLevel}',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  color: palette.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                      ],
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              HugeIcon(
                                icon: state.kernelAvailable
                                    ? HugeIcons.strokeRoundedFlash
                                    : HugeIcons.strokeRoundedAlert02,
                                size: 12.5,
                                color: state.kernelAvailable ? palette.success : palette.error,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                state.kernelAvailable
                                    ? tr(context, en: 'Kernel ready', zh: '内核就绪')
                                    : l10n.kernelMissingTitle,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: state.kernelAvailable ? palette.success : palette.error,
                                ),
                              ),
                            ],
                          ),
                          if (state.trustByTurn.isNotEmpty)
                            Builder(builder: (context) {
                              final keys = state.trustByTurn.keys.toList()..sort();
                              final last = state.trustByTurn[keys.last]!;
                              final parts = <String>[
                                if (last.durationMs != null)
                                  '${(last.durationMs! / 1000).toStringAsFixed(1)}s',
                                if (last.cacheHitPercent != null)
                                  tr(
                                    context,
                                    en: 'cache ${last.cacheHitPercent!.toStringAsFixed(0)}%',
                                    zh: '缓存 ${last.cacheHitPercent!.toStringAsFixed(0)}%',
                                  ),
                              ];
                              if (parts.isEmpty) return const SizedBox.shrink();
                              return Text(
                                parts.join(' · '),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: palette.textSecondary,
                                ),
                              );
                            }),
                        ],
                      ),
                    ],
                  ),
                  if (state.planSteps.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    const Divider(height: 1),
                    const SizedBox(height: 6),
                    for (final step in state.planSteps.take(8))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            HugeIcon(
                              icon: step.isDone
                                  ? HugeIcons.strokeRoundedCheckmarkCircle02
                                  : HugeIcons.strokeRoundedCircle,
                              size: 12,
                              color: step.isDone ? palette.success : palette.textMuted,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                step.title,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: step.isDone
                                      ? palette.textMuted
                                      : palette.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (state.savedRules.isNotEmpty) ...[
              Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(left: 2, right: 2, bottom: 4),
                  initiallyExpanded: false,
                  dense: true,
                  title: Text(
                    tr(
                      context,
                      en: 'Saved permission rules (${state.savedRules.length})',
                      zh: '已保存权限规则（${state.savedRules.length}）',
                    ),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  children: [
                    for (final rule in state.savedRules)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${rule.action} · ${rule.resource}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11, color: palette.textSecondary),
                              ),
                            ),
                            if (rule.ruleId != null && rule.ruleId!.isNotEmpty)
                              IconButton(
                                tooltip: tr(context, en: 'Revoke rule', zh: '撤销规则'),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                                icon: HugeIcon(
                                  icon: HugeIcons.strokeRoundedDelete02,
                                  size: 13,
                                  color: palette.textMuted,
                                ),
                                onPressed: () => context
                                    .read<WorkbenchBloc>()
                                    .add(WorkbenchRuleRemoved(rule.ruleId!)),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            _SectionHeader(title: l10n.environmentSection),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
              child: Column(
                children: [
                  _EnvRow(
                    icon: HugeIcons.strokeRoundedFileDiff,
                    label: diff != null
                        ? '+$totalAdded  -$totalRemoved (${diff.paths.length} files)'
                        : l10n.snapshotsCount(state.snapshots.length),
                    trailing: TextButton(
                      onPressed: () => onSelectTab(1),
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(l10n.diffTab, style: const TextStyle(fontSize: 11)),
                    ),
                  ),
                  const SizedBox(height: 6),
                  _EnvRow(
                    icon: HugeIcons.strokeRoundedComputer,
                    label: hostState.endpoint == null
                        ? l10n.disconnected
                        : (hostState.endpoint!.managed ? l10n.localLabel : l10n.remoteLabel),
                  ),
                  const SizedBox(height: 6),
                  _EnvRow(
                    icon: HugeIcons.strokeRoundedFolder01,
                    label: wsName,
                    trailing: InkWell(
                      onTap: () => MacosBridge.revealInFinder(wsPath),
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedLinkSquare02,
                        size: 13,
                        color: palette.textMuted,
                      ),
                    ),
                  ),
                  if (state.gitStatus != null &&
                      state.gitStatus!.isRepo &&
                      state.gitStatus!.branch.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        HugeIcon(
                          icon: HugeIcons.strokeRoundedGitBranch,
                          size: 13.5,
                          color: state.gitStatus!.dirty
                              ? palette.warning
                              : palette.textMuted,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            state.gitStatus!.dirty
                                ? tr(
                                    context,
                                    en: '${state.gitStatus!.branch} · ${state.gitStatus!.changedCount} changed',
                                    zh: '${state.gitStatus!.branch} · ${state.gitStatus!.changedCount} 处改动',
                                  )
                                : state.gitStatus!.branch,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: state.gitStatus!.dirty
                                  ? palette.warning
                                  : palette.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            _SectionHeader(
              title: l10n.backgroundJobs,
              actionLabel: state.jobs.isEmpty ? null : l10n.viewAll,
              onAction: state.jobs.isEmpty ? null : () => onSelectTab(2),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
              child: state.jobs.isEmpty
                  ? Text(
                      l10n.noBackgroundJobs,
                      style: TextStyle(fontSize: 12, color: palette.textMuted),
                    )
                  : Column(
                      children: [
                        for (final job in state.jobs.take(5))
                          InkWell(
                            onTap: () {
                              context
                                  .read<WorkbenchBloc>()
                                  .add(WorkbenchJobOutputRequested(job.jobId));
                              onSelectTab(2);
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: job.status == 'running'
                                          ? palette.warning
                                          : job.status == 'exited'
                                              ? palette.success
                                              : palette.textMuted,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      job.command,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontFamily: 'Menlo',
                                        color: palette.textPrimary,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    job.status,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: palette.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 16),
            _SectionHeader(
              title: l10n.artifactsAndChanges,
              actionLabel: diff != null ? l10n.openDiff : null,
              onAction: diff != null ? () => onSelectTab(1) : null,
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
              child: diff == null || diff.paths.isEmpty
                  ? Text(
                      state.snapshots.isEmpty
                          ? l10n.noFileDiffsYet
                          : l10n.snapshotsRecordedHint(state.snapshots.length),
                      style: TextStyle(fontSize: 12, color: palette.textMuted),
                    )
                  : Column(
                      children: [
                        for (final filePath in diff.paths.take(8))
                          InkWell(
                            onTap: () => onSelectTab(1),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                children: [
                                  HugeIcon(
                                    icon: HugeIcons.strokeRoundedFile02,
                                    size: 13,
                                    color: palette.blue,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      filePath,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontFamily: 'Menlo',
                                        color: palette.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            if (hostState.logs.isNotEmpty) ...[
              const SizedBox(height: 16),
              _CollapsibleHostLogs(
                title: l10n.hostLogs,
                logs: hostState.logs,
              ),
            ],
          ],
        );
      },
    );
  }
}

class _CollapsibleHostLogs extends StatefulWidget {
  const _CollapsibleHostLogs({
    required this.title,
    required this.logs,
  });

  final String title;
  final List<String> logs;

  @override
  State<_CollapsibleHostLogs> createState() => _CollapsibleHostLogsState();
}

class _CollapsibleHostLogsState extends State<_CollapsibleHostLogs> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                HugeIcon(
                  icon: _expanded
                      ? HugeIcons.strokeRoundedArrowDown01
                      : HugeIcons.strokeRoundedArrowRight01,
                  size: 14,
                  color: palette.textMuted,
                ),
                const SizedBox(width: 4),
                Text(
                  widget.title,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: palette.textSecondary,
                  ),
                ),
                const Spacer(),
                Text(
                  '${widget.logs.length}',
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
        if (_expanded) ...[
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: palette.bgCanvas,
              border: Border.all(color: palette.borderHairline),
              borderRadius: BorderRadius.circular(8),
            ),
            child: SelectableText(
              widget.logs.reversed.take(12).toList().reversed.join('\n'),
              style: TextStyle(
                fontSize: 10.5,
                fontFamily: 'Menlo',
                color: palette.textSecondary,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              letterSpacing: 0.35,
              fontWeight: FontWeight.w600,
              color: palette.textMuted,
            ),
          ),
        ),
        if (actionLabel != null && onAction != null)
          InkWell(
            onTap: onAction,
            child: Text(
              actionLabel!,
              style: TextStyle(
                fontSize: 11,
                color: palette.blue,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
      ],
    );
  }
}

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 10, color: palette.textMuted),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            fontFamily: 'Menlo',
            fontFeatures: const [FontFeature.tabularFigures()],
            color: palette.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _EnvRow extends StatelessWidget {
  const _EnvRow({
    required this.icon,
    required this.label,
    this.trailing,
  });

  final List<List<dynamic>> icon;
  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      children: [
        HugeIcon(icon: icon, size: 14, color: palette.textMuted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: palette.textPrimary,
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class _DiffInspector extends StatefulWidget {
  const _DiffInspector();

  @override
  State<_DiffInspector> createState() => _DiffInspectorState();
}

class _DiffInspectorState extends State<_DiffInspector> {
  static const _parser = UnifiedDiffParser();
  static const _commentsStore = ReviewCommentsStore();
  String? _selectedFile;
  bool _splitMode = false;
  List<ReviewComment> _comments = const <ReviewComment>[];
  String? _commentsSessionId;
  bool _commentsLoading = false;

  void _scheduleCommentsLoad(String sessionId) {
    if (sessionId.isEmpty || sessionId == _commentsSessionId || _commentsLoading) return;
    _commentsSessionId = sessionId;
    _commentsLoading = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final list = await _commentsStore.list(sessionId);
        if (!mounted || _commentsSessionId != sessionId) return;
        setState(() {
          _comments = list;
          _commentsLoading = false;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() => _commentsLoading = false);
      }
    });
  }

  Future<void> _reloadComments() async {
    final sid = _commentsSessionId;
    if (sid == null || sid.isEmpty) return;
    try {
      final list = await _commentsStore.list(sid);
      if (!mounted) return;
      setState(() => _comments = list);
    } catch (_) {}
  }

  Future<void> _addReviewComment(String path, int? lineNo) async {
    final sid = _commentsSessionId;
    if (sid == null || sid.isEmpty) return;
    final ctrl = TextEditingController();
    final at = lineNo != null ? '$path:$lineNo' : path;
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          tr(context, en: 'Review comment', zh: '评审评论'),
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                at,
                style: TextStyle(
                  fontSize: 11.5,
                  fontFamily: 'Menlo',
                  color: context.palette.textMuted,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: ctrl,
                autofocus: true,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(
                  hintText: tr(
                    context,
                    en: 'Describe the issue or follow-up…',
                    zh: '描述问题或后续动作…',
                  ),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: Text(context.l10n.save),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (text == null || text.isEmpty || !mounted) return;
    await _commentsStore.add(sid, path: path, line: lineNo, body: text);
    await _reloadComments();
    if (mounted) {
      RuyiToast.show(
        context,
        tr(context, en: 'Review comment saved', zh: '评审评论已保存'),
        kind: RuyiToastKind.success,
      );
    }
  }

  Future<void> _deleteReviewComment(ReviewComment comment) async {
    final sid = _commentsSessionId;
    if (sid == null || sid.isEmpty) return;
    await _commentsStore.remove(sid, comment.id);
    await _reloadComments();
  }

  void _sendCommentToChat(ReviewComment comment) {
    final at = comment.line != null ? '${comment.path}:${comment.line}' : comment.path;
    context.read<WorkbenchBloc>().add(
          WorkbenchDraftAppended('@$at — ${comment.body}\n'),
        );
    RuyiToast.show(
      context,
      tr(context, en: 'Comment added to composer', zh: '评论已添加到输入框'),
      kind: RuyiToastKind.success,
    );
  }

  Future<void> _confirmRevertFile(String path, String snapshotId) async {
    final ok = await showRuyiConfirmDialog(
      context,
      title: tr(context, en: 'Revert this file?', zh: '回滚该文件？'),
      message: tr(
        context,
        en: 'Stages a revert of "$path" to snapshot ${snapshotId.substring(0, snapshotId.length.clamp(0, 12))}. Other files stay unchanged; you can cancel before committing.',
        zh: '将把“$path”暂存回滚到快照 ${snapshotId.substring(0, snapshotId.length.clamp(0, 12))}，其他文件保持不变；提交前可以取消。',
      ),
      confirmLabel: tr(context, en: 'Stage file revert', zh: '暂存回滚'),
      danger: true,
    );
    if (!ok || !mounted) return;
    context.read<WorkbenchBloc>().add(
          WorkbenchStageRevertRequested(snapshotId: snapshotId, paths: [path]),
        );
  }

  Future<void> _openCommitDialog(BuildContext context) async {
    final message = await showDialog<String>(
      context: context,
      builder: (ctx) => const _CommitMessageDialog(),
    );
    if (message == null || message.isEmpty || !context.mounted) return;
    context.read<WorkbenchBloc>().add(WorkbenchCommitWorkspaceRequested(message: message));
  }

  Future<void> _confirmMergeWorktree(BuildContext context, WorktreeStatusEntity wt) async {
    final base = wt.baseBranch.isEmpty ? 'base' : wt.baseBranch;
    final ok = await showRuyiConfirmDialog(
      context,
      title: tr(context, en: 'Merge worktree back?', zh: '合并 Worktree 回基线？'),
      message: tr(
        context,
        en: 'Merge ${wt.branch} into $base in ${wt.repoRoot}. The main repository must be clean and checked out on $base; conflicts are rejected before touching it.',
        zh: '将分支 ${wt.branch} 合并回 $base（主仓库：${wt.repoRoot}）。主仓库需干净且位于 $base；有冲突会在改动前被拒绝。',
      ),
      confirmLabel: tr(context, en: 'Merge', zh: '合并'),
    );
    if (!ok || !context.mounted) return;
    context.read<WorkbenchBloc>().add(const WorkbenchWorktreeMergeRequested());
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (pState, nState) =>
          pState.stagedRevertSeq != nState.stagedRevertSeq ||
          pState.lastPreSnapId != nState.lastPreSnapId ||
          pState.lastPreSnapSeq != nState.lastPreSnapSeq ||
          pState.snapshots != nState.snapshots ||
          pState.activeDiff != nState.activeDiff ||
          pState.diffScope != nState.diffScope ||
          pState.worktrees != nState.worktrees ||
          pState.gitStatus != nState.gitStatus ||
          pState.activeSessionId != nState.activeSessionId ||
          pState.sessions != nState.sessions ||
          pState.gitRefreshNonce != nState.gitRefreshNonce,
      builder: (context, state) {
        if (state.activeSessionId != null) {
          _scheduleCommentsLoad(state.activeSessionId!);
        }
        final workspaceRoot = context.select((HostBloc b) => b.state.workspaceRoot);
        final activeWorktree = state.activeSessionId == null
            ? null
            : state.worktrees[state.activeSessionId];
        SessionEntity? activeSession;
        if (state.activeSessionId != null) {
          for (final s in state.sessions) {
            if (s.sessionId == state.activeSessionId) {
              activeSession = s;
              break;
            }
          }
        }
        final isRealSession = activeSession == null || activeSession.mode.isEmpty || activeSession.mode == 'real';
        final bool? knownDirty = activeWorktree != null && activeWorktree.exists
            ? activeWorktree.dirty
            : (state.gitStatus != null && state.gitStatus!.isRepo ? state.gitStatus!.dirty : null);
        final canCommit = state.activeSessionId != null && isRealSession && (knownDirty == null || knownDirty);
        final diff = state.activeDiff;
        final sections = diff == null
            ? const <DiffFileSection>[]
            : _parser.parseSections(diff.diff);
        final visibleSections = (_selectedFile == null ||
                !sections.any((s) => s.path == _selectedFile))
            ? sections
            : sections.where((s) => s.path == _selectedFile).toList(growable: false);

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  Tooltip(
                    message: canCommit
                        ? tr(context, en: 'Commit workspace changes', zh: '提交工作区更改')
                        : tr(context, en: 'No uncommitted changes to commit', zh: '没有可提交的未提交改动'),
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 28),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        side: BorderSide(color: palette.borderHairline),
                        foregroundColor: palette.textPrimary,
                        backgroundColor: palette.bgSubtle,
                        textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                      ),
                      onPressed: canCommit ? () => _openCommitDialog(context) : null,
                      child: Text(tr(context, en: 'Commit changes', zh: '提交更改')),
                    ),
                  ),
                  if (isRealSession && activeWorktree != null && activeWorktree.exists && activeWorktree.ahead > 0)
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 28),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        side: BorderSide(color: palette.borderHairline),
                        foregroundColor: palette.textPrimary,
                        backgroundColor: palette.bgSubtle,
                        textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                      ),
                      onPressed: activeWorktree.dirty
                          ? null
                          : () => _confirmMergeWorktree(context, activeWorktree),
                      child: Text(
                        tr(
                          context,
                          en: 'Merge into ${activeWorktree.baseBranch.isEmpty ? 'base' : activeWorktree.baseBranch}',
                          zh: '合并回 ${activeWorktree.baseBranch.isEmpty ? '基线' : activeWorktree.baseBranch}',
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (state.lastPreSnapId != null || state.stagedRevertSeq != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Row(
                  children: [
                    if (state.stagedRevertSeq == null && state.lastPreSnapId != null)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 28),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          side: BorderSide(color: palette.borderHairline),
                          foregroundColor: palette.textPrimary,
                          backgroundColor: palette.bgSubtle,
                          textStyle: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(7),
                          ),
                        ),
                        onPressed: () => context.read<WorkbenchBloc>().add(
                              WorkbenchStageRevertRequested(
                                snapshotId: state.lastPreSnapId,
                                targetSeq: state.lastPreSnapSeq,
                              ),
                            ),
                        icon: HugeIcon(
                          icon: HugeIcons.strokeRoundedUndo,
                          size: 13,
                          color: palette.textSecondary,
                        ),
                        label: Text(l10n.stageUndo),
                      ),
                    if (state.stagedRevertSeq != null) ...[
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 28),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          textStyle: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(7),
                          ),
                        ),
                        onPressed: () => context
                            .read<WorkbenchBloc>()
                            .add(const WorkbenchCommitRevertRequested()),
                        child: Text(l10n.commitRevert),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 28),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          side: BorderSide(color: palette.borderHairline),
                          textStyle: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(7),
                          ),
                        ),
                        onPressed: () => context
                            .read<WorkbenchBloc>()
                            .add(const WorkbenchCancelRevertRequested()),
                        child: Text(l10n.redoCancel),
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1),
            ],
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  Text(
                    tr(context, en: 'Diff scope', zh: 'Diff 范围'),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: palette.bgSubtle,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        for (final opt in [
                          ('turn', tr(context, en: 'This turn', zh: '本轮')),
                          ('session', tr(context, en: 'Session', zh: '本会话')),
                          ('worktree', tr(context, en: 'Uncommitted', zh: '未提交')),
                        ])
                          Expanded(
                            child: InkWell(
                              onTap: () {
                                setState(() => _selectedFile = null);
                                context
                                    .read<WorkbenchBloc>()
                                    .add(WorkbenchDiffScopeChanged(scope: opt.$1));
                              },
                              borderRadius: BorderRadius.circular(6),
                              child: AnimatedContainer(
                                duration: RuyiMotion.effective(context, RuyiMotion.instant),
                                padding: const EdgeInsets.symmetric(vertical: 5),
                                decoration: BoxDecoration(
                                  color: state.diffScope == opt.$1
                                      ? palette.bgCanvas
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(6),
                                  boxShadow: state.diffScope == opt.$1
                                      ? context.tokens.elevationLow
                                      : null,
                                ),
                                child: Text(
                                  opt.$2,
                                  textAlign: TextAlign.center,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: state.diffScope == opt.$1
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: state.diffScope == opt.$1
                                        ? palette.textPrimary
                                        : palette.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Theme(
                    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: EdgeInsets.zero,
                      dense: true,
                      initiallyExpanded: false,
                      title: Text(
                        tr(
                          context,
                          en: 'Snapshot history (${state.snapshots.length})',
                          zh: '快照历史（${state.snapshots.length}）',
                        ),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                      children: [
                        if (state.snapshots.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              l10n.noSnapshotsRecorded,
                              style: TextStyle(fontSize: 12, color: palette.textMuted),
                            ),
                          )
                        else
                          for (final snap in state.snapshots.reversed.take(12))
                            ListTile(
                              key: ValueKey(snap.snapshotId),
                              dense: true,
                              visualDensity: const VisualDensity(vertical: -2),
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                't${snap.turn} · s${snap.step} (${snap.phase})',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.textPrimary,
                                ),
                              ),
                              subtitle: Text(
                                snap.snapshotId.length > 12
                                    ? snap.snapshotId.substring(0, 12)
                                    : snap.snapshotId,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'Menlo',
                                  color: palette.textMuted,
                                ),
                              ),
                              trailing: TextButton(
                                style: TextButton.styleFrom(
                                  minimumSize: Size.zero,
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () => context.read<WorkbenchBloc>().add(
                                      WorkbenchSnapshotDiffRequested(
                                        fromSnapshotId: snap.snapshotId,
                                      ),
                                    ),
                                child: Text(l10n.diffTab, style: const TextStyle(fontSize: 11)),
                              ),
                            ),
                      ],
                    ),
                  ),
                  if (diff != null) ...[
                    const Divider(),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Diff ${diff.fromSnapshotId} -> ${diff.toSnapshotId}',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                        Flexible(
                          flex: 0,
                          child: SegmentedButton<bool>(
                            showSelectedIcon: false,
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            segments: [
                              ButtonSegment(
                                value: false,
                                label: Text(l10n.unifiedMode, style: const TextStyle(fontSize: 10)),
                              ),
                              ButtonSegment(
                                value: true,
                                label: Text(l10n.splitMode, style: const TextStyle(fontSize: 10)),
                              ),
                            ],
                            selected: <bool>{_splitMode},
                            onSelectionChanged: (sel) {
                              if (sel.isNotEmpty) setState(() => _splitMode = sel.first);
                            },
                          ),
                        ),
                      ],
                    ),
                    if (diff.truncated)
                      Container(
                        margin: const EdgeInsets.only(top: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                        decoration: BoxDecoration(
                          color: palette.warningBg,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: palette.warningBorder),
                        ),
                        child: Row(
                          children: [
                            HugeIcon(icon: HugeIcons.strokeRoundedAlert02, size: 13, color: palette.warning),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                tr(
                                  context,
                                  en: 'Diff output was truncated (1 MB limit). Review the rest in your editor or narrow the scope.',
                                  zh: 'Diff 输出已截断（上限 1 MB）。请在编辑器中查看其余内容或缩小范围。',
                                ),
                                style: TextStyle(fontSize: 10.5, color: palette.textPrimary),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (sections.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          ChoiceChip(
                            label: Text(
                              l10n.allFilesCount(sections.length),
                              style: const TextStyle(fontSize: 10),
                            ),
                            selected: _selectedFile == null,
                            onSelected: (_) => setState(() => _selectedFile = null),
                            visualDensity: VisualDensity.compact,
                          ),
                          for (final sec in sections)
                            ChoiceChip(
                              label: Text(
                                sec.path,
                                style: const TextStyle(fontSize: 10, fontFamily: 'Menlo'),
                              ),
                              selected: _selectedFile == sec.path,
                              onSelected: (_) => setState(() => _selectedFile = sec.path),
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    if (visibleSections.isEmpty)
                      Text(
                        l10n.noFileDifferences,
                        style: TextStyle(fontSize: 11, color: palette.textMuted),
                      )
                    else
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final sec in visibleSections)
                            _DiffFileCard(
                              key: ValueKey('${diff.fromSnapshotId}:${diff.toSnapshotId}:${sec.path}:$_splitMode'),
                              section: sec,
                              splitMode: _splitMode,
                              workspaceRoot: workspaceRoot,
                              revertSnapshotId: (diff.fromSnapshotId.isNotEmpty &&
                                      diff.fromSnapshotId != 'HEAD' &&
                                      diff.fromSnapshotId != 'WORKTREE' &&
                                      diff.toSnapshotId != 'WORKTREE')
                                  ? diff.fromSnapshotId
                                  : null,
                              comments: _comments
                                  .where((c) => c.path == sec.path)
                                  .toList(growable: false),
                              onAddComment: (lineNo) => _addReviewComment(sec.path, lineNo),
                              onSendComment: _sendCommentToChat,
                              onDeleteComment: _deleteReviewComment,
                              onRevertFile: (snapshotId) =>
                                  _confirmRevertFile(sec.path, snapshotId),
                            ),
                        ],
                      ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _NumberedDiffLine {
  const _NumberedDiffLine(this.line, this.oldNo, this.newNo);

  final DiffLine line;
  final int? oldNo;
  final int? newNo;
}

List<_NumberedDiffLine> _numberDiffLines(List<DiffLine> lines) {
  final out = <_NumberedDiffLine>[];
  var oldNo = 0;
  var newNo = 0;
  final hunkRe = RegExp(r'^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@');
  for (final line in lines) {
    switch (line.kind) {
      case DiffLineKind.hunk:
        final m = hunkRe.firstMatch(line.text);
        if (m != null) {
          oldNo = int.tryParse(m.group(1) ?? '') ?? 0;
          newNo = int.tryParse(m.group(2) ?? '') ?? 0;
        }
        out.add(_NumberedDiffLine(line, null, null));
      case DiffLineKind.fileHeader:
        out.add(_NumberedDiffLine(line, null, null));
      case DiffLineKind.removed:
        out.add(_NumberedDiffLine(line, oldNo, null));
        oldNo += 1;
      case DiffLineKind.added:
        out.add(_NumberedDiffLine(line, null, newNo));
        newNo += 1;
      case DiffLineKind.context:
        out.add(_NumberedDiffLine(line, oldNo, newNo));
        oldNo += 1;
        newNo += 1;
    }
  }
  return out;
}

class _DiffFileCard extends StatefulWidget {
  const _DiffFileCard({
    super.key,
    required this.section,
    required this.splitMode,
    required this.workspaceRoot,
    required this.onAddComment,
    this.revertSnapshotId,
    this.comments = const <ReviewComment>[],
    this.onSendComment,
    this.onDeleteComment,
    this.onRevertFile,
  });

  final DiffFileSection section;
  final bool splitMode;
  final String workspaceRoot;
  final ValueChanged<int?> onAddComment;
  final String? revertSnapshotId;
  final List<ReviewComment> comments;
  final ValueChanged<ReviewComment>? onSendComment;
  final ValueChanged<ReviewComment>? onDeleteComment;
  final ValueChanged<String>? onRevertFile;

  @override
  State<_DiffFileCard> createState() => _DiffFileCardState();
}

class _DiffFileCardState extends State<_DiffFileCard> {
  bool _collapsed = false;

  String? _fullPath() {
    if (widget.section.path.isEmpty || widget.section.path == 'changes') return null;
    if (p.isAbsolute(widget.section.path)) return widget.section.path;
    if (widget.workspaceRoot.isEmpty) return widget.section.path;
    return p.join(widget.workspaceRoot, widget.section.path);
  }

  String _patchForHunk(int startIndex) {
    final lines = widget.section.lines;
    final header = <String>[];
    for (final l in lines) {
      if (l.kind == DiffLineKind.hunk) break;
      if (l.kind == DiffLineKind.fileHeader) header.add(l.text);
    }
    final hunkLines = <String>[];
    for (var i = startIndex; i < lines.length; i++) {
      final l = lines[i];
      if (i > startIndex &&
          (l.kind == DiffLineKind.hunk || l.kind == DiffLineKind.fileHeader)) {
        break;
      }
      hunkLines.add(l.text);
    }
    final out = <String>[
      'diff --git a/${widget.section.path} b/${widget.section.path}',
      ...header.where((h) => !h.startsWith('diff --git ')),
      ...hunkLines,
    ];
    return '${out.join('\n')}\n';
  }

  Future<void> _revertHunk(BuildContext context, int startIndex) async {
    if (widget.workspaceRoot.isEmpty) return;
    final patch = _patchForHunk(startIndex);
    final bloc = context.read<WorkbenchBloc>();
    bloc.add(
      WorkbenchRevertHunkRequested(path: widget.section.path, patch: patch),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final sec = widget.section;
    final numbered = _numberDiffLines(sec.lines);
    var firstLineNo = 1;
    for (final nl in numbered) {
      final n = nl.newNo ?? nl.oldNo;
      if (n != null) {
        firstLineNo = n;
        break;
      }
    }
    final fullPath = _fullPath();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: palette.bgCanvas,
        border: Border.all(color: palette.borderHairline),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: palette.bgSidebar,
            padding: const EdgeInsets.fromLTRB(4, 3, 4, 3),
            child: Row(
              children: [
                InkWell(
                  onTap: () => setState(() => _collapsed = !_collapsed),
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: HugeIcon(
                      icon: _collapsed
                          ? HugeIcons.strokeRoundedArrowRight01
                          : HugeIcons.strokeRoundedArrowDown01,
                      size: 15,
                      color: palette.textMuted,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    sec.path,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontFamily: 'Menlo',
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '+${sec.addedCount}',
                        style: TextStyle(color: palette.diffAddedText),
                      ),
                      const TextSpan(text: ' '),
                      TextSpan(
                        text: '-${sec.removedCount}',
                        style: TextStyle(color: palette.diffRemovedText),
                      ),
                    ],
                  ),
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontFamily: 'Menlo',
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: tr(context, en: 'File actions', zh: '文件操作'),
                  padding: EdgeInsets.zero,
                  iconSize: 14,
                  constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                  itemBuilder: (_) => [
                    if (widget.revertSnapshotId != null)
                      PopupMenuItem(
                        value: 'revert',
                        child: Text(tr(context, en: 'Revert file to snapshot', zh: '回滚该文件到快照')),
                      ),
                    PopupMenuItem(
                      value: 'copy',
                      child: Text(tr(context, en: 'Copy file diff', zh: '复制文件 Diff')),
                    ),
                    PopupMenuItem(
                      value: 'comment',
                      child: Text(tr(context, en: 'Add review comment', zh: '添加评审评论')),
                    ),
                    if (fullPath != null)
                      PopupMenuItem(
                        value: 'preview',
                        child: Text(tr(context, en: 'Preview file', zh: '预览文件')),
                      ),
                    if (fullPath != null)
                      PopupMenuItem(
                        value: 'editor',
                        child: Text(context.l10n.openInEditor),
                      ),
                    if (fullPath != null)
                      PopupMenuItem(
                        value: 'reveal',
                        child: Text(context.l10n.revealInFinder),
                      ),
                  ],
                  onSelected: (act) async {
                    switch (act) {
                      case 'revert':
                        if (widget.revertSnapshotId != null) {
                          widget.onRevertFile?.call(widget.revertSnapshotId!);
                        }
                      case 'copy':
                        Clipboard.setData(
                          ClipboardData(text: sec.lines.map((l) => l.text).join('\n')),
                        );
                        RuyiToast.show(
                          context,
                          tr(context, en: 'File diff copied', zh: '已复制文件 Diff'),
                          kind: RuyiToastKind.success,
                        );
                      case 'comment':
                        widget.onAddComment(firstLineNo);
                      case 'preview':
                        await showRuyiFilePreview(
                          context,
                          workspaceRoot: widget.workspaceRoot,
                          relativePath: sec.path,
                        );
                      case 'editor':
                        if (fullPath != null) {
                          await MacosBridge.openInEditor(fullPath, line: firstLineNo);
                        }
                      case 'reveal':
                        if (fullPath != null) {
                          await MacosBridge.revealInFinder(fullPath);
                        }
                    }
                  },
                ),
              ],
            ),
          ),
          if (!_collapsed)
            Padding(
              padding: const EdgeInsets.all(4),
              child: widget.splitMode
                  ? _SplitDiffView(section: sec, numbered: numbered, onCommand: widget.onAddComment)
                  : SelectionArea(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var i = 0; i < numbered.length; i++)
                            _DiffLineRow(
                              line: numbered[i].line,
                              oldNo: numbered[i].oldNo,
                              newNo: numbered[i].newNo,
                              onComment: numbered[i].line.kind == DiffLineKind.hunk
                                  ? () => widget.onAddComment(
                                        int.tryParse(
                                          RegExp(r'^@@ -\d+(?:,\d+)? \+(\d+)')
                                                  .firstMatch(numbered[i].line.text)
                                                  ?.group(1) ??
                                              '',
                                        ),
                                      )
                                  : null,
                              onRevert: numbered[i].line.kind == DiffLineKind.hunk &&
                                      widget.workspaceRoot.isNotEmpty
                                  ? () => _revertHunk(context, i)
                                  : null,
                            ),
                        ],
                      ),
                    ),
            ),
          if (widget.comments.isNotEmpty)
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: palette.bgSidebar,
                border: Border(top: BorderSide(color: palette.borderHairline)),
              ),
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final comment in widget.comments)
                    Container(
                      margin: const EdgeInsets.only(bottom: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      decoration: BoxDecoration(
                        color: palette.bgCanvas,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: palette.borderHairline),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: palette.bgSubtle,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: palette.borderHairline),
                            ),
                            child: Text(
                              comment.line != null ? 'L${comment.line}' : 'file',
                              style: TextStyle(
                                fontSize: 10,
                                fontFamily: 'Menlo',
                                fontFeatures: const [FontFeature.tabularFigures()],
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              comment.body,
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.4,
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: tr(context, en: 'Add comment to chat', zh: '把评论加入对话'),
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                            padding: EdgeInsets.zero,
                            icon: HugeIcon(icon: HugeIcons.strokeRoundedCommentAdd01, size: 12.5, color: palette.textMuted),
                            onPressed: () => widget.onSendComment?.call(comment),
                          ),
                          IconButton(
                            tooltip: context.l10n.deleteAction,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                            padding: EdgeInsets.zero,
                            icon: HugeIcon(icon: HugeIcons.strokeRoundedDelete02, size: 12.5, color: palette.textMuted),
                            onPressed: () => widget.onDeleteComment?.call(comment),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SplitDiffView extends StatelessWidget {
  const _SplitDiffView({
    required this.section,
    required this.numbered,
    required this.onCommand,
  });

  final DiffFileSection section;
  final List<_NumberedDiffLine> numbered;
  final ValueChanged<int?> onCommand;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    final removedBuf = <_NumberedDiffLine>[];
    final addedBuf = <_NumberedDiffLine>[];

    void flushPending() {
      final count = removedBuf.length > addedBuf.length
          ? removedBuf.length
          : addedBuf.length;
      for (var i = 0; i < count; i++) {
        final left = i < removedBuf.length ? removedBuf[i] : null;
        final right = i < addedBuf.length ? addedBuf[i] : null;
        rows.add(Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: left != null
                  ? _DiffLineRow(
                      line: left.line,
                      oldNo: left.oldNo,
                      newNo: left.newNo,
                    )
                  : const SizedBox(height: 18),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: right != null
                  ? _DiffLineRow(
                      line: right.line,
                      oldNo: right.oldNo,
                      newNo: right.newNo,
                    )
                  : const SizedBox(height: 18),
            ),
          ],
        ));
      }
      removedBuf.clear();
      addedBuf.clear();
    }

    for (final nl in numbered) {
      switch (nl.line.kind) {
        case DiffLineKind.fileHeader:
          continue;
        case DiffLineKind.hunk:
          flushPending();
          rows.add(_DiffLineRow(
            line: nl.line,
            onComment: () => onCommand(
              int.tryParse(
                RegExp(r'^@@ -\d+(?:,\d+)? \+(\d+)')
                        .firstMatch(nl.line.text)
                        ?.group(1) ??
                    '',
              ),
            ),
          ));
        case DiffLineKind.removed:
          removedBuf.add(nl);
        case DiffLineKind.added:
          addedBuf.add(nl);
        case DiffLineKind.context:
          flushPending();
          rows.add(Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _DiffLineRow(
                  line: nl.line,
                  oldNo: nl.oldNo,
                  newNo: nl.newNo,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _DiffLineRow(
                  line: nl.line,
                  oldNo: nl.oldNo,
                  newNo: nl.newNo,
                ),
              ),
            ],
          ));
      }
    }
    flushPending();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        ),
      ),
    );
  }
}

class _DiffLineRow extends StatelessWidget {
  const _DiffLineRow({
    required this.line,
    this.oldNo,
    this.newNo,
    this.onComment,
    this.onRevert,
  });

  final DiffLine line;
  final int? oldNo;
  final int? newNo;
  final VoidCallback? onComment;
  final VoidCallback? onRevert;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (bg, fg) = switch (line.kind) {
      DiffLineKind.added => (palette.bgDiffAdded, palette.diffAddedText),
      DiffLineKind.removed => (palette.bgDiffRemoved, palette.diffRemovedText),
      DiffLineKind.hunk => (palette.bgDiffHunk, palette.diffHunkText),
      DiffLineKind.fileHeader => (Colors.transparent, palette.textPrimary),
      DiffLineKind.context => (Colors.transparent, palette.textSecondary),
    };
    final showNumbers = line.kind != DiffLineKind.fileHeader &&
        line.kind != DiffLineKind.hunk;
    final lineStyle = TextStyle(
      fontSize: 11,
      fontFamily: 'Menlo',
      color: fg,
      fontWeight: line.kind == DiffLineKind.fileHeader
          ? FontWeight.w600
          : FontWeight.normal,
    );
    final plain = line.kind == DiffLineKind.fileHeader || line.kind == DiffLineKind.hunk;
    return Container(
      width: double.infinity,
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showNumbers) ...[
            SizedBox(
              width: 30,
              child: Text(
                oldNo?.toString() ?? '',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 10,
                  fontFamily: 'Menlo',
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: palette.textMuted,
                ),
              ),
            ),
            SizedBox(
              width: 30,
              child: Text(
                newNo?.toString() ?? '',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 10,
                  fontFamily: 'Menlo',
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: palette.textMuted,
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: plain
                  ? Text(line.text, softWrap: false, style: lineStyle)
                  : Text.rich(
                      highlightCode(line.text, palette: palette, baseStyle: lineStyle),
                      softWrap: false,
                    ),
            ),
          ),
          if (onComment != null)
            InkWell(
              onTap: onComment,
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: HugeIcon(icon: HugeIcons.strokeRoundedCommentAdd01, size: 12, color: palette.textMuted),
              ),
            ),
          if (onRevert != null)
            InkWell(
              onTap: onRevert,
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: HugeIcon(icon: HugeIcons.strokeRoundedUndo, size: 12, color: palette.warning),
              ),
            ),
        ],
      ),
    );
  }
}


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
  const _FilesInspector();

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
      );
    }

    if ((!_everLoaded || root != _loadedRoot) && !_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load(root);
      });
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 6, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => _scheduleLoad(root),
                  style: RuyiTextStyles.caption,
                  decoration: InputDecoration(
                    hintText: tr(context, en: 'Filter files…', zh: '筛选文件…'),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                  ),
                ),
              ),
              const SizedBox(width: 2),
              IconButton(
                tooltip: tr(context, en: 'New file', zh: '新建文件'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(icon: HugeIcons.strokeRoundedFileAdd, size: 14, color: palette.textMuted),
                onPressed: root.isEmpty ? null : () => _createEntry(root, isDir: false),
              ),
              IconButton(
                tooltip: tr(context, en: 'New folder', zh: '新建文件夹'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(icon: HugeIcons.strokeRoundedFolderAdd, size: 14, color: palette.textMuted),
                onPressed: root.isEmpty ? null : () => _createEntry(root, isDir: true),
              ),
              IconButton(
                tooltip: tr(context, en: 'Refresh', zh: '刷新'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(icon: HugeIcons.strokeRoundedRefresh, size: 13.5, color: palette.textMuted),
                onPressed: () => _load(root),
              ),
            ],
          ),
        ),
        if (root.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    p.basename(root).isEmpty ? root : p.basename(root),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.caption.copyWith(fontWeight: FontWeight.w600, color: palette.textMuted),
                  ),
                ),
                Text(
                  '${_files.length}',
                  style: RuyiTextStyles.mono.copyWith(color: palette.textMuted),
                ),
              ],
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11.5, color: palette.error),
                    ),
                  ),
                )
              : _loading && _files.isEmpty
                  ? const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
                  : _files.isEmpty
                      ? Center(
                          child: Text(
                            root.isEmpty
                                ? tr(context, en: 'Open a workspace first', zh: '请先打开工作区')
                                : tr(context, en: 'No matching files', zh: '没有匹配的文件'),
                            style: TextStyle(fontSize: 12, color: palette.textMuted),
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
                              padding: const EdgeInsets.fromLTRB(6, 4, 6, 12),
                              itemCount: entries.length,
                              itemBuilder: (context, i) {
                                final entry = entries[i];
                                final node = entry.node;
                                final collapsed = _collapsedDirs.contains(node.path);
                                final gitStatus = node.isDir ? null : gitFiles[node.path];
                                return InkWell(
                                  borderRadius: BorderRadius.circular(6),
                                  onTap: node.isDir
                                      ? () => setState(() {
                                            if (!_collapsedDirs.remove(node.path)) {
                                              _collapsedDirs.add(node.path);
                                            }
                                          })
                                      : () => setState(() => _openedFile = node.path),
                                  child: Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      6 + entry.depth * 12.0,
                                      4,
                                      2,
                                      4,
                                    ),
                                    child: Row(
                                      children: [
                                        HugeIcon(
                                          icon: node.isDir
                                              ? (collapsed
                                                  ? HugeIcons.strokeRoundedArrowRight01
                                                  : HugeIcons.strokeRoundedArrowDown01)
                                              : HugeIcons.strokeRoundedFile02,
                                          size: 12,
                                          color: node.isDir ? palette.textMuted : palette.textSecondary,
                                        ),
                                        const SizedBox(width: 5),
                                        Expanded(
                                          child: Tooltip(
                                            message: node.path,
                                            child: Text(
                                              node.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: RuyiTextStyles.caption.copyWith(
                                                fontFamily: node.isDir ? null : 'Menlo',
                                                fontWeight: node.isDir
                                                    ? FontWeight.w600
                                                    : FontWeight.w400,
                                                color: gitStatus != null
                                                    ? _gitBadgeColor(palette, gitStatus)
                                                    : (node.isDir
                                                        ? palette.textSecondary
                                                        : palette.textPrimary),
                                              ),
                                            ),
                                          ),
                                        ),
                                        if (gitStatus != null)
                                          Padding(
                                            padding: const EdgeInsets.only(right: 4),
                                            child: Text(
                                              _gitBadgeLetter(gitStatus),
                                              style: RuyiTextStyles.mono.copyWith(
                                                fontWeight: FontWeight.w700,
                                                color: _gitBadgeColor(palette, gitStatus),
                                              ),
                                            ),
                                          ),
                                        if (!node.isDir)
                                          Tooltip(
                                            message: tr(
                                              context,
                                              en: 'Add @ reference',
                                              zh: '添加 @ 引用',
                                            ),
                                            child: InkWell(
                                              borderRadius: BorderRadius.circular(4),
                                              onTap: () {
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
                                              child: Padding(
                                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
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
                                        PopupMenuButton<String>(
                                          tooltip: tr(context, en: 'Actions', zh: '操作'),
                                          padding: EdgeInsets.zero,
                                          iconSize: 13,
                                          constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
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
                                              _renameEntry(root, node.path);
                                            } else if (act == 'delete') {
                                              _deleteEntry(root, node.path);
                                            }
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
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
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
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
              style: TextStyle(fontSize: 12, color: context.palette.textSecondary),
            ),
            const SizedBox(height: 10),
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
class _JobsInspector extends StatefulWidget {
  const _JobsInspector();

  @override
  State<_JobsInspector> createState() => _JobsInspectorState();
}

class _JobsInspectorState extends State<_JobsInspector> {
  final TextEditingController _stdinCtrl = TextEditingController();
  final ScrollController _outputScroll = ScrollController();
  bool _appendNewline = true;
  int _lastOutputLength = -1;

  @override
  void dispose() {
    _stdinCtrl.dispose();
    _outputScroll.dispose();
    super.dispose();
  }

  void _sendCustom(String jobId) {
    final raw = _stdinCtrl.text;
    if (raw.isEmpty) return;
    _stdinCtrl.clear();
    context.read<WorkbenchBloc>().add(
          WorkbenchJobInputSent(
            jobId: jobId,
            data: _appendNewline ? '$raw\n' : raw,
          ),
        );
  }

  void _sendRaw(String jobId, String data) {
    context.read<WorkbenchBloc>().add(
          WorkbenchJobInputSent(jobId: jobId, data: data),
        );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (pState, nState) =>
          pState.jobs != nState.jobs ||
          pState.activeJobId != nState.activeJobId ||
          pState.activeJobOutput != nState.activeJobOutput,
      builder: (context, state) {
        final activeId = state.activeJobId;
        return Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(10),
                children: [
                  if (state.jobs.isEmpty)
                    Text(
                      l10n.noBackgroundJobs,
                      style: TextStyle(fontSize: 12, color: palette.textMuted),
                    ),
                  for (final job in state.jobs)
                    ListTile(
                      key: ValueKey(job.jobId),
                      dense: true,
                      onTap: () => context
                          .read<WorkbenchBloc>()
                          .add(WorkbenchJobOutputRequested(job.jobId)),
                      selected: job.jobId == activeId,
                      selectedTileColor: palette.bgSubtle,
                      title: Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: job.status == 'running'
                                  ? palette.warning
                                  : job.status == 'exited'
                                      ? palette.success
                                      : palette.textMuted,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '${job.jobId} · ${switch (job.status) {
                                'running' => tr(context, en: 'running', zh: '运行中'),
                                'exited' => tr(context, en: 'exited', zh: '已结束'),
                                'killed' => tr(context, en: 'killed', zh: '已终止'),
                                _ => job.status,
                              }}',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: palette.textPrimary),
                            ),
                          ),
                        ],
                      ),
                      subtitle: Text(
                        job.command,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, fontFamily: 'Menlo'),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: () => context
                                .read<WorkbenchBloc>()
                                .add(WorkbenchJobOutputRequested(job.jobId)),
                            child: Text(l10n.outputAction),
                          ),
                          if (job.status == 'running')
                            TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: palette.error,
                              ),
                              onPressed: () => context
                                  .read<WorkbenchBloc>()
                                  .add(WorkbenchJobKilled(job.jobId)),
                              child: Text(l10n.killAction),
                            ),
                        ],
                      ),
                    ),
                  if (state.activeJobOutput != null) ...[
                    const Divider(),
                    Row(
                      children: [
                        Text(
                          '${l10n.outputAction} (${activeId ?? ''})',
                          style: TextStyle(
                            fontSize: 11,
                            color: palette.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: l10n.copy,
                          icon: HugeIcon(icon: HugeIcons.strokeRoundedCopy01, size: 14, color: palette.textSecondary),
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(text: state.activeJobOutput!.content),
                            );
                            RuyiToast.show(
                              context,
                              l10n.copied,
                              kind: RuyiToastKind.success,
                            );
                          },
                        ),
                        if (activeId != null)
                          IconButton(
                            tooltip: l10n.refreshOutput,
                            icon: HugeIcon(icon: HugeIcons.strokeRoundedRefresh, size: 15, color: palette.textSecondary),
                            onPressed: () => context
                                .read<WorkbenchBloc>()
                                .add(WorkbenchJobOutputRequested(activeId)),
                          ),
                      ],
                    ),
                    Builder(builder: (context) {
                      final content = state.activeJobOutput!.content.isEmpty
                          ? l10n.emptyOutput
                          : state.activeJobOutput!.content;
                      if (content.length != _lastOutputLength) {
                        _lastOutputLength = content.length;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (_outputScroll.hasClients) {
                            _outputScroll.jumpTo(
                              _outputScroll.position.maxScrollExtent,
                            );
                          }
                        });
                      }
                      return Container(
                        constraints: const BoxConstraints(maxHeight: 280),
                        width: double.infinity,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: palette.bgCode,
                          border: Border.all(color: palette.borderHairline),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: SingleChildScrollView(
                          controller: _outputScroll,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SelectableText.rich(
                              AnsiParser.toTextSpan(
                                content,
                                baseStyle: TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'Menlo',
                                  color: palette.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
            if (activeId != null) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    _TermKey(
                      label: 'Ctrl+C',
                      onTap: () => _sendRaw(activeId, '\x03'),
                    ),
                    _TermKey(
                      label: 'Tab',
                      onTap: () => _sendRaw(activeId, '\t'),
                    ),
                    _TermKey(
                      label: '↑',
                      onTap: () => _sendRaw(activeId, '\x1b[A'),
                    ),
                    _TermKey(
                      label: '↓',
                      onTap: () => _sendRaw(activeId, '\x1b[B'),
                    ),
                    _TermKey(
                      label: 'Esc',
                      onTap: () => _sendRaw(activeId, '\x1b'),
                    ),
                    FilterChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        tr(context, en: '↵ newline', zh: '↵ 换行'),
                        style: const TextStyle(fontSize: 10.5),
                      ),
                      selected: _appendNewline,
                      onSelected: (v) => setState(() => _appendNewline = v),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _stdinCtrl,
                        onSubmitted: (_) => _sendCustom(activeId),
                        decoration: InputDecoration(
                          hintText: l10n.sendStdinHint,
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(
                      onPressed: () => _sendCustom(activeId),
                      child: Text(l10n.sendAction),
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _TermKey extends StatelessWidget {
  const _TermKey({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(5),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: palette.bgSubtle,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: palette.borderHairline),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontFamily: 'Menlo',
            color: palette.textSecondary,
          ),
        ),
      ),
    );
  }
}
