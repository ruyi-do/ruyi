import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/macos_bridge.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../../host_connection/presentation/bloc/host_event.dart';
import '../../../host_connection/presentation/bloc/host_state.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';

class TopToolbar extends StatelessWidget {
  const TopToolbar({
    super.key,
    required this.onOpenAuth,
    required this.onOpenHost,
  });

  final VoidCallback onOpenAuth;
  final VoidCallback onOpenHost;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: const BoxDecoration(
        color: Color(0xFF151921),
        border: Border(bottom: BorderSide(color: Color(0xFF272D38))),
      ),
      child: Row(
        children: [
          const Text(
            'ruyi',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          ),
          const SizedBox(width: 12),
          BlocBuilder<HostBloc, HostState>(
            builder: (context, hostState) {
              final ep = hostState.endpoint;
              final statusColor = hostState.isConnected
                  ? const Color(0xFF46C98B)
                  : hostState.isConnecting
                      ? const Color(0xFFF0B44C)
                      : const Color(0xFFF06767);
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    onTap: onOpenHost,
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0E1117),
                        border: Border.all(color: const Color(0xFF272D38)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: statusColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            hostState.isConnecting
                                ? 'Starting host…'
                                : ep == null
                                    ? 'Disconnected'
                                    : '${ep.managed ? "Managed" : "External"} · ${ep.baseUrl.replaceFirst("http://", "")}',
                            style: const TextStyle(fontSize: 12, color: Color(0xFFB5BFCE)),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await MacosBridge.pickDirectory(
                        initialPath: hostState.workspaceRoot,
                      );
                      if (picked != null && picked.isNotEmpty && context.mounted) {
                        context.read<HostBloc>().add(HostWorkspacePicked(picked));
                      }
                    },
                    icon: const Icon(Icons.folder_open, size: 15),
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: Text(
                        hostState.workspaceRoot,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Reveal workspace in Finder',
                    icon: const Icon(Icons.launch, size: 16),
                    onPressed: () => MacosBridge.revealInFinder(hostState.workspaceRoot),
                  ),
                ],
              );
            },
          ),
          const Spacer(),
          BlocBuilder<WorkbenchBloc, WorkbenchState>(
            buildWhen: (p, n) =>
                p.models != n.models ||
                p.activeModel != n.activeModel ||
                p.preset != n.preset ||
                p.inspectorOpen != n.inspectorOpen,
            builder: (context, wbState) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (wbState.models.isNotEmpty)
                    DropdownButton<String>(
                      value: wbState.models.any((m) => m.id == wbState.activeModel)
                          ? wbState.activeModel
                          : wbState.models.first.id,
                      underline: const SizedBox.shrink(),
                      style: const TextStyle(fontSize: 12, color: Color(0xFFE6EBF2)),
                      dropdownColor: const Color(0xFF171B22),
                      items: [
                        for (final m in wbState.models)
                          DropdownMenuItem(value: m.id, child: Text(m.id)),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          context.read<WorkbenchBloc>().add(WorkbenchModelChanged(val));
                        }
                      },
                    ),
                  const SizedBox(width: 8),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'build', label: Text('build')),
                      ButtonSegment(value: 'plan', label: Text('plan')),
                    ],
                    selected: <String>{wbState.preset},
                    onSelectionChanged: (sel) {
                      if (sel.isNotEmpty) {
                        context.read<WorkbenchBloc>().add(WorkbenchPresetChanged(sel.first));
                      }
                    },
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Provider API Keys',
                    icon: const Icon(Icons.key_outlined, size: 18),
                    onPressed: onOpenAuth,
                  ),
                  IconButton(
                    tooltip: 'Toggle Inspector',
                    icon: Icon(
                      wbState.inspectorOpen
                          ? Icons.view_sidebar
                          : Icons.view_sidebar_outlined,
                      size: 18,
                    ),
                    onPressed: () =>
                        context.read<WorkbenchBloc>().add(const WorkbenchInspectorToggled()),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
