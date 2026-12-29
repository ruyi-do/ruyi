import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/ansi_parser.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../domain/usecases/diff_parser.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';
import '../../data/services/review_comments_store.dart';
import 'file_preview_dialog.dart';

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
    return SizedBox(
      width: width,
      child: Material(
        color: palette.bgSidebar,
        child: Container(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: palette.borderHairline)),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: palette.bgSubtle,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: palette.borderHairline),
                  ),
                  child: Row(
                    children: [
                      _TabChip(
                        label: l10n.overviewTab,
                        selected: selectedTab == 0,
                        onTap: () => onSelectTab(0),
                      ),
                      _TabChip(
                        label: l10n.diffTab,
                        selected: selectedTab == 1,
                        onTap: () => onSelectTab(1),
                      ),
                      _TabChip(
                        label: l10n.jobsTab,
                        selected: selectedTab == 2,
                        onTap: () => onSelectTab(2),
                      ),
                      _TabChip(
                        label: l10n.policyTab,
                        selected: selectedTab == 3,
                        onTap: () => onSelectTab(3),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: switch (selectedTab) {
                  0 => _OverviewInspector(onSelectTab: onSelectTab),
                  1 => const _DiffInspector(),
                  2 => const _JobsInspector(),
                  _ => const _PolicyInspector(),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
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
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: AnimatedContainer(
          duration: RuyiMotion.effective(context, RuyiMotion.instant),
          curve: RuyiMotion.curve,
          padding: const EdgeInsets.symmetric(vertical: 5),
          decoration: BoxDecoration(
            color: selected ? palette.bgCanvas : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            boxShadow: selected ? context.tokens.elevationLow : null,
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? palette.textPrimary : palette.textSecondary,
            ),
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

        final wsName = p.basename(hostState.workspaceRoot).isEmpty
            ? hostState.workspaceRoot
            : p.basename(hostState.workspaceRoot);

        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.bgCanvas,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: palette.borderHairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.auto_awesome,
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
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: palette.bgCanvas,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: palette.borderHairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            state.kernelAvailable ? Icons.bolt : Icons.warning_amber_rounded,
                            size: 12.5,
                            color: state.kernelAvailable ? palette.success : palette.error,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            state.kernelAvailable
                                ? tr(context, en: 'Kernel ready', zh: '内核就绪')
                                : l10n.kernelMissingTitle,
                            style: TextStyle(
                              fontSize: 11,
                              color: state.kernelAvailable ? palette.success : palette.error,
                            ),
                          ),
                        ],
                      ),
                      if (state.trustByTurn.isNotEmpty)
                        Builder(builder: (context) {
                          final keys = state.trustByTurn.keys.toList()..sort();
                          final last = state.trustByTurn[keys.last]!;
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.verified_outlined, size: 12.5, color: palette.textMuted),
                              const SizedBox(width: 3),
                              Text(
                                [
                                  'T${last.turnIndex}',
                                  if (last.cacheHitPercent != null)
                                    'cache ${last.cacheHitPercent!.toStringAsFixed(0)}%',
                                  if (last.durationMs != null)
                                    '${(last.durationMs! / 1000).toStringAsFixed(1)}s',
                                  'read ${last.observedFileCount}',
                                ].join(' · '),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'Menlo',
                                  color: palette.textSecondary,
                                ),
                              ),
                            ],
                          );
                        }),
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
                            Icon(
                              step.isDone
                                  ? Icons.check_circle_outline
                                  : Icons.radio_button_unchecked,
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
            _SectionHeader(title: l10n.environmentSection),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: palette.bgCanvas,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: palette.borderHairline),
              ),
              child: Column(
                children: [
                  _EnvRow(
                    icon: Icons.difference_outlined,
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
                    icon: Icons.computer_outlined,
                    label: hostState.endpoint == null
                        ? l10n.disconnected
                        : '${hostState.endpoint!.managed ? l10n.localLabel : l10n.remoteLabel} · ${hostState.endpoint!.baseUrl.replaceFirst("http://", "")}',
                  ),
                  const SizedBox(height: 6),
                  _EnvRow(
                    icon: Icons.folder_outlined,
                    label: wsName,
                    trailing: InkWell(
                      onTap: () => MacosBridge.revealInFinder(hostState.workspaceRoot),
                      child: Icon(
                        Icons.open_in_new,
                        size: 13,
                        color: palette.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  _EnvRow(
                    icon: Icons.shield_outlined,
                    label: '${state.preset} · ${state.approvalPolicy}',
                    trailing: TextButton(
                      onPressed: () => onSelectTab(3),
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(l10n.policyTab, style: const TextStyle(fontSize: 11)),
                    ),
                  ),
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
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: palette.bgCanvas,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: palette.borderHairline),
              ),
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
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: palette.bgCanvas,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: palette.borderHairline),
              ),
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
                                  Icon(
                                    Icons.description_outlined,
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
                Icon(
                  _expanded ? Icons.expand_more : Icons.chevron_right,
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

  final IconData icon;
  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      children: [
        Icon(icon, size: 14, color: palette.textMuted),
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
    RuyiToast.show(
      context,
      tr(context, en: 'File revert staged — review and commit or cancel', zh: '已暂存文件回滚，可检查后提交或取消'),
      kind: RuyiToastKind.info,
    );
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
          pState.diffScope != nState.diffScope,
      builder: (context, state) {
        if (state.activeSessionId != null) {
          _scheduleCommentsLoad(state.activeSessionId!);
        }
        final workspaceRoot = context.select((HostBloc b) => b.state.workspaceRoot);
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
            if (state.lastPreSnapId != null || state.stagedRevertSeq != null) ...[
              Padding(
                padding: const EdgeInsets.all(8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (state.stagedRevertSeq == null && state.lastPreSnapId != null)
                      FilledButton.tonal(
                        onPressed: () => context.read<WorkbenchBloc>().add(
                              WorkbenchStageRevertRequested(
                                snapshotId: state.lastPreSnapId,
                                targetSeq: state.lastPreSnapSeq,
                              ),
                            ),
                        child: Text(l10n.stageUndo),
                      ),
                    if (state.stagedRevertSeq != null) ...[
                      FilledButton(
                        onPressed: () => context
                            .read<WorkbenchBloc>()
                            .add(const WorkbenchCommitRevertRequested()),
                        child: Text(l10n.commitRevert),
                      ),
                      OutlinedButton(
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
                padding: const EdgeInsets.all(10),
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
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SegmentedButton<String>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      segments: [
                        ButtonSegment(
                          value: 'turn',
                          label: Text(
                            tr(context, en: 'This turn', zh: '本轮'),
                            style: const TextStyle(fontSize: 10.5),
                          ),
                        ),
                        ButtonSegment(
                          value: 'session',
                          label: Text(
                            tr(context, en: 'Session', zh: '本会话'),
                            style: const TextStyle(fontSize: 10.5),
                          ),
                        ),
                        ButtonSegment(
                          value: 'worktree',
                          label: Text(
                            tr(context, en: 'Uncommitted', zh: '未提交'),
                            style: const TextStyle(fontSize: 10.5),
                          ),
                        ),
                      ],
                      selected: <String>{state.diffScope},
                      onSelectionChanged: (sel) {
                        if (sel.isNotEmpty) {
                          setState(() => _selectedFile = null);
                          context
                              .read<WorkbenchBloc>()
                              .add(WorkbenchDiffScopeChanged(scope: sel.first));
                        }
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l10n.snapshotsSection,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (state.snapshots.isEmpty)
                    Text(
                      l10n.noSnapshotsRecorded,
                      style: TextStyle(fontSize: 12, color: palette.textMuted),
                    ),
                  for (final snap in state.snapshots.reversed.take(12))
                    ListTile(
                      key: ValueKey(snap.snapshotId),
                      dense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 6),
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
                          color: palette.textSecondary,
                        ),
                      ),
                      trailing: TextButton(
                        onPressed: () => context.read<WorkbenchBloc>().add(
                              WorkbenchSnapshotDiffRequested(
                                fromSnapshotId: snap.snapshotId,
                              ),
                            ),
                        child: Text(l10n.diffTab, style: const TextStyle(fontSize: 11)),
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
                            Icon(Icons.warning_amber_rounded, size: 13, color: palette.warning),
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
    try {
      final proc = await Process.start(
        'git',
        ['-C', widget.workspaceRoot, 'apply', '--reverse', '--whitespace=nowarn', '-'],
        workingDirectory: widget.workspaceRoot,
      );
      proc.stdin.write(patch);
      await proc.stdin.close();
      final stderrText = await proc.stderr.transform(utf8.decoder).join();
      final code = await proc.exitCode;
      if (!context.mounted) return;
      if (code == 0) {
        RuyiToast.show(
          context,
          tr(context, en: 'Hunk reverted in workspace', zh: '已在工作区回滚该 hunk'),
          kind: RuyiToastKind.success,
        );
        final bloc = context.read<WorkbenchBloc>();
        bloc.add(WorkbenchDiffScopeChanged(scope: bloc.state.diffScope));
      } else {
        RuyiToast.show(
          context,
          tr(
            context,
            en: 'Hunk revert failed (file may have changed): ${stderrText.trim()}',
            zh: 'hunk 回滚失败（文件可能已变化）：${stderrText.trim()}',
          ),
          kind: RuyiToastKind.error,
        );
      }
    } catch (e) {
      if (!context.mounted) return;
      RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
    }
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
                    child: Icon(
                      _collapsed ? Icons.chevron_right : Icons.expand_more,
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
                            icon: Icon(Icons.add_comment_outlined, size: 12.5, color: palette.textMuted),
                            onPressed: () => widget.onSendComment?.call(comment),
                          ),
                          IconButton(
                            tooltip: context.l10n.deleteAction,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                            padding: EdgeInsets.zero,
                            icon: Icon(Icons.delete_outline, size: 12.5, color: palette.textMuted),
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
              child: Text(
                line.text,
                softWrap: false,
                style: TextStyle(
                  fontSize: 11,
                  fontFamily: 'Menlo',
                  color: fg,
                  fontWeight: line.kind == DiffLineKind.fileHeader
                      ? FontWeight.w600
                      : FontWeight.normal,
                ),
              ),
            ),
          ),
          if (onComment != null)
            InkWell(
              onTap: onComment,
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Icon(Icons.add_comment_outlined, size: 12, color: palette.textMuted),
              ),
            ),
          if (onRevert != null)
            InkWell(
              onTap: onRevert,
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Icon(Icons.restore, size: 12, color: palette.warning),
              ),
            ),
        ],
      ),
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
                          icon: const Icon(Icons.copy, size: 14),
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
                            icon: const Icon(Icons.refresh, size: 15),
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

class _PolicyInspector extends StatelessWidget {
  const _PolicyInspector();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (pState, nState) =>
          pState.activeSessionId != nState.activeSessionId ||
          pState.approvalPolicy != nState.approvalPolicy ||
          pState.policyDigest != nState.policyDigest ||
          pState.savedRules != nState.savedRules,
      builder: (context, state) {
        if (state.activeSessionId == null) {
          return Center(
            child: Text(l10n.noActiveSession, style: TextStyle(color: palette.textMuted)),
          );
        }
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text(
              l10n.approvalPolicySection,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: 'ask', label: Text(l10n.policyAsk)),
                ButtonSegment(value: 'never', label: Text(l10n.policyNever)),
                if (state.approvalPolicy != 'ask' &&
                    state.approvalPolicy != 'never' &&
                    state.approvalPolicy.isNotEmpty)
                  ButtonSegment(
                    value: state.approvalPolicy,
                    label: Text(state.approvalPolicy),
                  ),
              ],
              selected: state.approvalPolicy.isEmpty
                  ? const <String>{}
                  : <String>{state.approvalPolicy},
              emptySelectionAllowed: true,
              onSelectionChanged: (sel) {
                if (sel.isNotEmpty) {
                  context
                      .read<WorkbenchBloc>()
                      .add(WorkbenchApprovalPolicyChanged(sel.first));
                }
              },
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: palette.bgCanvas,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: palette.borderHairline),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.policyDigestLabel(
                        state.policyDigest.isEmpty ? '-' : state.policyDigest,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontFamily: 'Menlo',
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                  if (state.policyDigest.isNotEmpty)
                    IconButton(
                      tooltip: l10n.copy,
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                      padding: EdgeInsets.zero,
                      icon: Icon(Icons.copy, size: 13, color: palette.textMuted),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: state.policyDigest));
                        RuyiToast.show(
                          context,
                          l10n.copied,
                          kind: RuyiToastKind.success,
                        );
                      },
                    ),
                ],
              ),
            ),
            const Divider(),
            Text(
              l10n.savedRulesSection,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            if (state.savedRules.isEmpty)
              Text(
                l10n.noSavedRules,
                style: TextStyle(color: palette.textMuted, fontSize: 12),
              ),
            for (final rule in state.savedRules)
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                title: Text(
                  rule.action,
                  style: TextStyle(fontSize: 12, color: palette.textPrimary),
                ),
                subtitle: Text(
                  rule.resource,
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'Menlo',
                    color: palette.textSecondary,
                  ),
                ),
                trailing: rule.ruleId == null
                    ? null
                    : IconButton(
                        tooltip: l10n.removeRule,
                        icon: const Icon(Icons.delete_outline, size: 16),
                        onPressed: () => context
                            .read<WorkbenchBloc>()
                            .add(WorkbenchRuleRemoved(rule.ruleId!)),
                      ),
              ),
          ],
        );
      },
    );
  }
}
