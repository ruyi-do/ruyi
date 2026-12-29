import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../auth/presentation/cubit/auth_cubit.dart';
import '../../../auth/presentation/widgets/provider_auth_dialog.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../../host_connection/presentation/bloc/host_event.dart';
import '../../../host_connection/presentation/widgets/connect_host_dialog.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';
import '../widgets/composer_bar.dart';
import '../widgets/inspector_pane.dart';
import '../widgets/interaction_dock.dart';
import '../widgets/sessions_sidebar.dart';
import '../widgets/timeline_pane.dart';
import '../widgets/top_toolbar.dart';

class WorkbenchPage extends StatefulWidget {
  const WorkbenchPage({super.key});

  @override
  State<WorkbenchPage> createState() => _WorkbenchPageState();
}

class _WorkbenchPageState extends State<WorkbenchPage> {
  final TextEditingController _promptCtrl = TextEditingController();
  final ScrollController _timelineScroll = ScrollController();
  String _delivery = 'steer';
  int _inspectorTab = 0;

  @override
  void dispose() {
    _promptCtrl.dispose();
    _timelineScroll.dispose();
    super.dispose();
  }

  void _submitPrompt() {
    final text = _promptCtrl.text.trim();
    if (text.isEmpty) return;
    _promptCtrl.clear();
    context.read<WorkbenchBloc>().add(
          WorkbenchPromptSubmitted(text: text, delivery: _delivery),
        );
    if (_timelineScroll.hasClients) {
      _timelineScroll.animateTo(
        _timelineScroll.position.maxScrollExtent + 120,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _openAuthDialog() async {
    final wbBloc = context.read<WorkbenchBloc>();
    await showDialog<void>(
      context: context,
      builder: (_) => BlocProvider<AuthCubit>(
        create: (_) => sl<AuthCubit>()..load(),
        child: ProviderAuthDialog(
          providers: wbBloc.state.providers,
          onSaved: () => wbBloc.add(const WorkbenchCatalogRefreshRequested()),
        ),
      ),
    );
  }

  Future<void> _openHostDialog() async {
    final hostBloc = context.read<HostBloc>();
    await showDialog<void>(
      context: context,
      builder: (_) => BlocProvider<HostBloc>.value(
        value: hostBloc,
        child: ConnectHostDialog(initialUrl: hostBloc.state.endpoint?.baseUrl),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hostBloc = context.read<HostBloc>();
    final wbBloc = context.read<WorkbenchBloc>();
    final workspaceRoot = context.select((HostBloc b) => b.state.workspaceRoot);
    final activeSessionId = context.select((WorkbenchBloc b) => b.state.activeSessionId);

    return PlatformMenuBar(
      menus: [
        PlatformMenu(
          label: 'File',
          menus: [
            PlatformMenuItem(
              label: 'New Session',
              shortcut: const SingleActivator(LogicalKeyboardKey.keyN, meta: true),
              onSelected: () => wbBloc.add(
                WorkbenchCreateSessionRequested(workspaceRoot: workspaceRoot),
              ),
            ),
            PlatformMenuItem(
              label: 'Open Workspace…',
              shortcut: const SingleActivator(LogicalKeyboardKey.keyO, meta: true),
              onSelected: () async {
                final picked = await MacosBridge.pickDirectory(initialPath: workspaceRoot);
                if (picked != null && picked.isNotEmpty) {
                  hostBloc.add(HostWorkspacePicked(picked));
                }
              },
            ),
            PlatformMenuItem(
              label: 'Provider Keys…',
              shortcut: const SingleActivator(LogicalKeyboardKey.comma, meta: true),
              onSelected: _openAuthDialog,
            ),
          ],
        ),
        PlatformMenu(
          label: 'Session',
          menus: [
            PlatformMenuItem(
              label: 'Interrupt Turn',
              shortcut: const SingleActivator(LogicalKeyboardKey.period, meta: true),
              onSelected: activeSessionId == null
                  ? null
                  : () => wbBloc.add(const WorkbenchInterruptRequested()),
            ),
            PlatformMenuItem(
              label: 'Toggle Inspector',
              shortcut: const SingleActivator(
                LogicalKeyboardKey.keyI,
                meta: true,
                shift: true,
              ),
              onSelected: () => wbBloc.add(const WorkbenchInspectorToggled()),
            ),
          ],
        ),
      ],
      child: Scaffold(
        body: Column(
          children: [
            TopToolbar(
              onOpenAuth: _openAuthDialog,
              onOpenHost: _openHostDialog,
            ),
            _MissingAuthBanner(onConfigure: _openAuthDialog),
            const _ErrorBanner(),
            Expanded(
              child: Row(
                children: [
                  const SessionsSidebar(),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(
                          child: TimelinePane(scrollController: _timelineScroll),
                        ),
                        const InteractionDock(),
                        const Divider(height: 1),
                        ComposerBar(
                          promptController: _promptCtrl,
                          delivery: _delivery,
                          onDeliveryChanged: (v) => setState(() => _delivery = v),
                          onSubmit: _submitPrompt,
                        ),
                      ],
                    ),
                  ),
                  BlocSelector<WorkbenchBloc, WorkbenchState, bool>(
                    selector: (s) => s.inspectorOpen,
                    builder: (context, open) {
                      if (!open) return const SizedBox.shrink();
                      return Row(
                        children: [
                          const VerticalDivider(width: 1),
                          InspectorPane(
                            selectedTab: _inspectorTab,
                            onSelectTab: (idx) => setState(() => _inspectorTab = idx),
                          ),
                        ],
                      );
                    },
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

class _MissingAuthBanner extends StatelessWidget {
  const _MissingAuthBanner({required this.onConfigure});

  final VoidCallback onConfigure;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.connected != n.connected ||
          p.providers != n.providers ||
          p.activeModel != n.activeModel,
      builder: (context, state) {
        if (!state.connected || state.providers.isEmpty) {
          return const SizedBox.shrink();
        }
        final activeProvider = state.activeModel.contains('/')
            ? state.activeModel.split('/').first
            : 'deepseek';
        final match = state.providers.where((p) => p.id == activeProvider).toList();
        if (match.isEmpty || match.first.configured) {
          return const SizedBox.shrink();
        }
        return Container(
          width: double.infinity,
          color: const Color(0xFF2B2415),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Row(
            children: [
              const Icon(Icons.key_off_outlined, size: 16, color: Color(0xFFF0B44C)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'No API key configured for ${match.first.name}. Configure your key in auth.json to run real turns.',
                  style: const TextStyle(fontSize: 12, color: Color(0xFFF3D9A4)),
                ),
              ),
              TextButton(
                onPressed: onConfigure,
                child: const Text('Configure Key'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner();

  @override
  Widget build(BuildContext context) {
    final hostError = context.select((HostBloc b) => b.state.errorMessage);
    final wbError = context.select((WorkbenchBloc b) => b.state.errorMessage);
    final message = wbError ?? hostError;
    if (message == null) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      color: const Color(0xFF3A1B1E),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(
        children: [
          const Icon(Icons.error_outline, size: 16, color: Color(0xFFF06767)),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              message,
              style: const TextStyle(fontSize: 12, color: Color(0xFFFFC5C8)),
            ),
          ),
          if (wbError != null)
            IconButton(
              icon: const Icon(Icons.close, size: 14),
              onPressed: () => context.read<WorkbenchBloc>().add(const WorkbenchErrorCleared()),
            ),
        ],
      ),
    );
  }
}
