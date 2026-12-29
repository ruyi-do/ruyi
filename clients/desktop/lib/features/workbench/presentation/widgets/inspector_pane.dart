import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/ansi_parser.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../domain/usecases/diff_parser.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';

class InspectorPane extends StatelessWidget {
  const InspectorPane({
    super.key,
    required this.selectedTab,
    required this.onSelectTab,
  });

  final int selectedTab;
  final ValueChanged<int> onSelectTab;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return SizedBox(
      width: 330,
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
                    borderRadius: BorderRadius.circular(8),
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
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 5),
          decoration: BoxDecoration(
            color: selected ? palette.bgCanvas : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            boxShadow: selected
                ? const [
                    BoxShadow(
                      color: Color(0x0D000000),
                      blurRadius: 2,
                      offset: Offset(0, 1),
                    ),
                  ]
                : null,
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
                        _MiniMetric(label: l10n.metricTurns, value: '${metrics.turns}'),
                        _MiniMetric(label: l10n.metricTools, value: '${metrics.toolResults}'),
                        _MiniMetric(
                          label: l10n.metricCache,
                          value: '${(metrics.cacheHitRate * 100).toStringAsFixed(0)}%',
                        ),
                        _MiniMetric(
                          label: l10n.metricCost,
                          value: '\$${metrics.totalCostUsd.toStringAsFixed(3)}',
                        ),
                      ],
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
        Text(
          title,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: palette.textSecondary,
          ),
        ),
        const Spacer(),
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
            fontSize: 12,
            fontWeight: FontWeight.w600,
            fontFamily: 'Menlo',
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
  String? _selectedFile;
  bool _splitMode = false;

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
          pState.activeDiff != nState.activeDiff,
      builder: (context, state) {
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
                        snap.snapshotId,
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
                        SegmentedButton<bool>(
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
                      ],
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
                      SelectionArea(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final sec in visibleSections)
                              Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: palette.bgCanvas,
                                  border: Border.all(color: palette.borderHairline),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: _splitMode
                                    ? _SplitDiffView(section: sec)
                                    : Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          for (final line in sec.lines) _DiffLineRow(line: line),
                                        ],
                                      ),
                              ),
                          ],
                        ),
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

class _SplitDiffView extends StatelessWidget {
  const _SplitDiffView({required this.section});

  final DiffFileSection section;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final rows = section.toSplitRows();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            section.path,
            style: TextStyle(
              fontSize: 11,
              fontFamily: 'Menlo',
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
        ),
        for (final row in rows)
          if (row.isHunk && row.left != null)
            _DiffLineRow(line: row.left!)
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: row.left != null
                      ? _DiffLineRow(line: row.left!)
                      : const SizedBox.shrink(),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: row.right != null
                      ? _DiffLineRow(line: row.right!)
                      : const SizedBox.shrink(),
                ),
              ],
            ),
      ],
    );
  }
}

class _DiffLineRow extends StatelessWidget {
  const _DiffLineRow({required this.line});

  final DiffLine line;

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
    return Container(
      width: double.infinity,
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Text(
          line.text,
          softWrap: false,
          style: TextStyle(
            fontSize: 11,
            fontFamily: 'Menlo',
            color: fg,
            fontWeight: line.kind == DiffLineKind.fileHeader ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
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

  @override
  void dispose() {
    _stdinCtrl.dispose();
    super.dispose();
  }

  void _sendStdin(String jobId) {
    final raw = _stdinCtrl.text;
    if (raw.isEmpty) return;
    _stdinCtrl.clear();
    context.read<WorkbenchBloc>().add(
          WorkbenchJobInputSent(jobId: jobId, data: '$raw\n'),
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
                      title: Text(
                        '${job.jobId} · ${job.status}',
                        style: TextStyle(fontSize: 12, color: palette.textPrimary),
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
                    Container(
                      constraints: const BoxConstraints(maxHeight: 280),
                      width: double.infinity,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: palette.bgCanvas,
                        border: Border.all(color: palette.borderHairline),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SingleChildScrollView(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SelectableText.rich(
                            AnsiParser.toTextSpan(
                              state.activeJobOutput!.content.isEmpty
                                  ? l10n.emptyOutput
                                  : state.activeJobOutput!.content,
                              baseStyle: TextStyle(
                                fontSize: 11,
                                fontFamily: 'Menlo',
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (activeId != null) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _stdinCtrl,
                        onSubmitted: (_) => _sendStdin(activeId),
                        decoration: InputDecoration(
                          hintText: l10n.sendStdinHint,
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(
                      onPressed: () => _sendStdin(activeId),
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
            Text(
              l10n.policyDigestLabel(
                state.policyDigest.isEmpty ? '-' : state.policyDigest,
              ),
              style: TextStyle(
                fontSize: 10.5,
                fontFamily: 'Menlo',
                color: palette.textSecondary,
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
