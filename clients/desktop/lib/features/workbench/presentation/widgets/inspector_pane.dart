import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../host_connection/presentation/bloc/host_bloc.dart';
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
    return Container(
      width: 360,
      color: const Color(0xFF12161D),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('Diff & Revert')),
                ButtonSegment(value: 1, label: Text('Jobs')),
                ButtonSegment(value: 2, label: Text('Info & Logs')),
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
              _ => const _InfoLogsInspector(),
            },
          ),
        ],
      ),
    );
  }
}

class _DiffInspector extends StatelessWidget {
  const _DiffInspector();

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
                  if (state.activeDiff != null) ...[
                    const Divider(),
                    Text(
                      'Diff ${state.activeDiff!.fromSnapshotId} -> ${state.activeDiff!.toSnapshotId}',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF8B95A7)),
                    ),
                    const SizedBox(height: 6),
                    SelectableText(
                      state.activeDiff!.diff.isEmpty
                          ? '(no file differences)'
                          : state.activeDiff!.diff,
                      style: const TextStyle(fontSize: 11, fontFamily: 'Menlo'),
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

class _JobsInspector extends StatelessWidget {
  const _JobsInspector();

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) => p.jobs != n.jobs || p.activeJobOutput != n.activeJobOutput,
      builder: (context, state) {
        return ListView(
          padding: const EdgeInsets.all(10),
          children: [
            if (state.jobs.isEmpty)
              const Text('No background jobs', style: TextStyle(color: Color(0xFF8B95A7))),
            for (final job in state.jobs)
              ListTile(
                key: ValueKey(job.jobId),
                dense: true,
                title: Text('${job.jobId} · ${job.status}', style: const TextStyle(fontSize: 12)),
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
                        onPressed: () =>
                            context.read<WorkbenchBloc>().add(WorkbenchJobKilled(job.jobId)),
                        child: const Text('Kill'),
                      ),
                  ],
                ),
              ),
            if (state.activeJobOutput != null) ...[
              const Divider(),
              SelectableText(
                state.activeJobOutput!.content,
                style: const TextStyle(fontSize: 11, fontFamily: 'Menlo'),
              ),
            ],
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
            'Turns: ${metrics.turns}  Steps: ${metrics.steps}\nInput tokens: ${metrics.inputTokens}  Cache hit: ${(metrics.cacheHitRate * 100).toStringAsFixed(1)}%\nCost: \$${metrics.totalCostUsd.toStringAsFixed(4)}',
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
