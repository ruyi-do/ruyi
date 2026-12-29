import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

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
    return SizedBox(
      width: 380,
      child: Material(
        color: const Color(0xFF12161D),
        child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('Diff')),
                ButtonSegment(value: 1, label: Text('Jobs')),
                ButtonSegment(value: 2, label: Text('Policy')),
                ButtonSegment(value: 3, label: Text('Info')),
              ],
              selected: <int>{selectedTab},
              onSelectionChanged: (s) {
                if (s.isNotEmpty) onSelectTab(s.first);
              },
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: switch (selectedTab) {
              0 => const _DiffInspector(),
              1 => const _JobsInspector(),
              2 => const _PolicyInspector(),
              _ => const _InfoLogsInspector(),
            },
          ),
        ],
      ),
      ),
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
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.stagedRevertSeq != n.stagedRevertSeq ||
          p.lastPreSnapId != n.lastPreSnapId ||
          p.lastPreSnapSeq != n.lastPreSnapSeq ||
          p.snapshots != n.snapshots ||
          p.activeDiff != n.activeDiff,
      builder: (context, state) {
        final diff = state.activeDiff;
        final sections = diff == null ? const <DiffFileSection>[] : _parser.parseSections(diff.diff);
        final visibleSections = (_selectedFile == null ||
                !sections.any((s) => s.path == _selectedFile))
            ? sections
            : sections.where((s) => s.path == _selectedFile).toList(growable: false);

        return Column(
          children: [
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
                      child: const Text('Stage Undo'),
                    ),
                  if (state.stagedRevertSeq != null) ...[
                    FilledButton(
                      onPressed: () => context
                          .read<WorkbenchBloc>()
                          .add(const WorkbenchCommitRevertRequested()),
                      child: const Text('Commit Revert'),
                    ),
                    OutlinedButton(
                      onPressed: () => context
                          .read<WorkbenchBloc>()
                          .add(const WorkbenchCancelRevertRequested()),
                      child: const Text('Redo (Cancel)'),
                    ),
                  ],
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(10),
                children: [
                  const Text(
                    'Snapshots',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  for (final snap in state.snapshots.reversed.take(12))
                    ListTile(
                      key: ValueKey(snap.snapshotId),
                      dense: true,
                      title: Text(
                        't${snap.turn} · s${snap.step} (${snap.phase})',
                        style: const TextStyle(fontSize: 12),
                      ),
                      subtitle: Text(
                        snap.snapshotId,
                        style: const TextStyle(fontSize: 11, fontFamily: 'Menlo'),
                      ),
                      trailing: TextButton(
                        onPressed: () => context.read<WorkbenchBloc>().add(
                              WorkbenchSnapshotDiffRequested(
                                fromSnapshotId: snap.snapshotId,
                              ),
                            ),
                        child: const Text('Diff', style: TextStyle(fontSize: 11)),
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
                            style: const TextStyle(fontSize: 11, color: Color(0xFF8B95A7)),
                          ),
                        ),
                        SegmentedButton<bool>(
                          segments: const [
                            ButtonSegment(value: false, label: Text('Unified', style: TextStyle(fontSize: 10))),
                            ButtonSegment(value: true, label: Text('Split', style: TextStyle(fontSize: 10))),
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
                            label: Text('All (${sections.length})', style: const TextStyle(fontSize: 10)),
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
                      const Text(
                        '(no file differences)',
                        style: TextStyle(fontSize: 11, color: Color(0xFF8B95A7)),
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
                                  color: const Color(0xFF0B0E14),
                                  border: Border.all(color: const Color(0xFF272D38)),
                                  borderRadius: BorderRadius.circular(6),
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
    final rows = section.toSplitRows();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            section.path,
            style: const TextStyle(fontSize: 11, fontFamily: 'Menlo', fontWeight: FontWeight.w600),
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
                  child: row.left != null ? _DiffLineRow(line: row.left!) : const SizedBox.shrink(),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: row.right != null ? _DiffLineRow(line: row.right!) : const SizedBox.shrink(),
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
    final (bg, fg) = switch (line.kind) {
      DiffLineKind.added => (const Color(0xFF132E22), const Color(0xFF7CE8B0)),
      DiffLineKind.removed => (const Color(0xFF33181C), const Color(0xFFFF9CA3)),
      DiffLineKind.hunk => (const Color(0xFF14243B), const Color(0xFF7CC0FF)),
      DiffLineKind.fileHeader => (Colors.transparent, const Color(0xFFE6EBF2)),
      DiffLineKind.context => (Colors.transparent, const Color(0xFFA0AABB)),
    };
    return Container(
      width: double.infinity,
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      child: Text(
        line.text,
        style: TextStyle(
          fontSize: 11,
          fontFamily: 'Menlo',
          color: fg,
          fontWeight: line.kind == DiffLineKind.fileHeader ? FontWeight.w600 : FontWeight.normal,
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
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.jobs != n.jobs ||
          p.activeJobId != n.activeJobId ||
          p.activeJobOutput != n.activeJobOutput,
      builder: (context, state) {
        final activeId = state.activeJobId;
        return Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(10),
                children: [
                  if (state.jobs.isEmpty)
                    const Text(
                      'No background jobs',
                      style: TextStyle(color: Color(0xFF8B95A7)),
                    ),
                  for (final job in state.jobs)
                    ListTile(
                      key: ValueKey(job.jobId),
                      dense: true,
                      selected: job.jobId == activeId,
                      title: Text(
                        '${job.jobId} · ${job.status}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      subtitle: Text(job.command, overflow: TextOverflow.ellipsis),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: () => context
                                .read<WorkbenchBloc>()
                                .add(WorkbenchJobOutputRequested(job.jobId)),
                            child: const Text('Output'),
                          ),
                          if (job.status == 'running')
                            TextButton(
                              onPressed: () => context
                                  .read<WorkbenchBloc>()
                                  .add(WorkbenchJobKilled(job.jobId)),
                              child: const Text('Kill'),
                            ),
                        ],
                      ),
                    ),
                  if (state.activeJobOutput != null) ...[
                    const Divider(),
                    Row(
                      children: [
                        Text(
                          'Output (${activeId ?? ''})',
                          style: const TextStyle(fontSize: 11, color: Color(0xFF8B95A7)),
                        ),
                        const Spacer(),
                        if (activeId != null)
                          IconButton(
                            tooltip: 'Refresh output',
                            icon: const Icon(Icons.refresh, size: 15),
                            onPressed: () => context
                                .read<WorkbenchBloc>()
                                .add(WorkbenchJobOutputRequested(activeId)),
                          ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0B0E14),
                        border: Border.all(color: const Color(0xFF272D38)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: SelectableText(
                        state.activeJobOutput!.content.isEmpty
                            ? '(empty output)'
                            : state.activeJobOutput!.content,
                        style: const TextStyle(fontSize: 11, fontFamily: 'Menlo'),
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
                        decoration: const InputDecoration(
                          hintText: 'Send stdin to job…',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(
                      onPressed: () => _sendStdin(activeId),
                      child: const Text('Send'),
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
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.activeSessionId != n.activeSessionId ||
          p.approvalPolicy != n.approvalPolicy ||
          p.policyDigest != n.policyDigest ||
          p.savedRules != n.savedRules,
      builder: (context, state) {
        if (state.activeSessionId == null) {
          return const Center(
            child: Text('No active session', style: TextStyle(color: Color(0xFF8B95A7))),
          );
        }
        return ListView(
          padding: const EdgeInsets.all(10),
          children: [
            const Text('Approval Policy', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'ask', label: Text('ask')),
                ButtonSegment(value: 'never', label: Text('never')),
              ],
              selected: <String>{state.approvalPolicy},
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
              'Digest: ${state.policyDigest.isEmpty ? "-" : state.policyDigest}',
              style: const TextStyle(fontSize: 10, fontFamily: 'Menlo', color: Color(0xFF8B95A7)),
            ),
            const Divider(),
            const Text('Saved Rules', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            if (state.savedRules.isEmpty)
              const Text('No saved rules', style: TextStyle(color: Color(0xFF8B95A7), fontSize: 12)),
            for (final rule in state.savedRules)
              ListTile(
                dense: true,
                title: Text(rule.action, style: const TextStyle(fontSize: 12)),
                subtitle: Text(
                  rule.resource,
                  style: const TextStyle(fontSize: 11, fontFamily: 'Menlo'),
                ),
                trailing: rule.ruleId == null
                    ? null
                    : IconButton(
                        tooltip: 'Remove rule',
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

class _InfoLogsInspector extends StatelessWidget {
  const _InfoLogsInspector();

  @override
  Widget build(BuildContext context) {
    final metrics = context.select((WorkbenchBloc b) => b.state.metrics);
    final logs = context.select((HostBloc b) => b.state.logs);
    return ListView(
      padding: const EdgeInsets.all(10),
      children: [
        if (metrics != null) ...[
          const Text('Metrics', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
          const SizedBox(height: 6),
          Text(
            'Turns: ${metrics.turns}  Steps: ${metrics.steps}  Events: ${metrics.eventCount}\n'
            'Tools: ${metrics.toolResults}  Errors: ${metrics.errors}\n'
            'Tokens in/out/cache: ${metrics.inputTokens} / ${metrics.outputTokens} / ${metrics.cacheReadTokens}\n'
            'Cache hit: ${(metrics.cacheHitRate * 100).toStringAsFixed(1)}%  Cost: \$${metrics.totalCostUsd.toStringAsFixed(4)}',
            style: const TextStyle(fontSize: 12, fontFamily: 'Menlo'),
          ),
          const Divider(),
        ],
        const Text('Host Logs', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
        const SizedBox(height: 6),
        SelectableText(
          logs.join('\n'),
          style: const TextStyle(fontSize: 11, fontFamily: 'Menlo', color: Color(0xFF9AA5B8)),
        ),
      ],
    );
  }
}
