import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';

class SessionsSidebar extends StatelessWidget {
  const SessionsSidebar({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.connected != n.connected ||
          p.sessions != n.sessions ||
          p.activeSessionId != n.activeSessionId,
      builder: (context, state) {
        final workspaceRoot = context.select((HostBloc b) => b.state.workspaceRoot);
        return Container(
          width: 240,
          color: const Color(0xFF12161D),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: state.connected
                            ? () => context.read<WorkbenchBloc>().add(
                                  WorkbenchCreateSessionRequested(
                                    workspaceRoot: workspaceRoot,
                                  ),
                                )
                            : null,
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('New Session'),
                      ),
                    ),
                    const SizedBox(width: 6),
                    PopupMenuButton<String>(
                      tooltip: 'Create session in mode',
                      icon: const Icon(Icons.more_horiz, size: 18),
                      onSelected: (mode) => context.read<WorkbenchBloc>().add(
                            WorkbenchCreateSessionRequested(
                              workspaceRoot: workspaceRoot,
                              mode: mode,
                            ),
                          ),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'real', child: Text('New Real Session')),
                        PopupMenuItem(value: 'dry-run', child: Text('New Dry-Run Session')),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  itemCount: state.sessions.length,
                  itemBuilder: (context, index) {
                    final s = state.sessions[index];
                    final active = s.sessionId == state.activeSessionId;
                    return ListTile(
                      key: ValueKey(s.sessionId),
                      dense: true,
                      selected: active,
                      selectedTileColor: const Color(0xFF1D2636),
                      title: Text(
                        s.sessionId,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontFamily: 'Menlo'),
                      ),
                      subtitle: Text(
                        s.workspaceRoots.isNotEmpty ? s.workspaceRoots.first : '-',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: Color(0xFF8B95A7)),
                      ),
                      onTap: () => context
                          .read<WorkbenchBloc>()
                          .add(WorkbenchSelectSessionRequested(s.sessionId)),
                    );
                  },
                ),
              ),
              if (state.activeSessionId != null) ...[
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      TextButton(
                        onPressed: () => context
                            .read<WorkbenchBloc>()
                            .add(const WorkbenchResumeRequested()),
                        child: const Text('Resume', style: TextStyle(fontSize: 12)),
                      ),
                      TextButton(
                        onPressed: () => context
                            .read<WorkbenchBloc>()
                            .add(const WorkbenchForkRequested()),
                        child: const Text('Fork', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
