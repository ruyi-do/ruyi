import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../auth/data/datasources/auth_local_datasource.dart';
import '../../../auth/presentation/cubit/auth_cubit.dart';
import '../../../auth/presentation/widgets/provider_auth_dialog.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../../host_connection/presentation/bloc/host_event.dart';
import '../../../host_connection/presentation/widgets/connect_host_dialog.dart';
import '../../../plugins/presentation/widgets/plugins_view.dart';
import '../../../settings/presentation/cubit/settings_cubit.dart';
import '../../../settings/presentation/widgets/settings_dialog.dart';
import '../../../updater/presentation/cubit/update_cubit.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';
import '../widgets/composer_bar.dart';
import '../widgets/icon_rail.dart';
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
  final List<String> _history = <String>[];
  int _historyIndex = -1;
  bool _navigatingHistory = false;

  String _delivery = 'steer';
  bool _sidebarOpen = true;
  bool _pluginsOpen = false;
  bool _pluginsMounted = false;
  int _inspectorTab = 0;

  @override
  void initState() {
    super.initState();
    MacosBridge.setNotificationClickHandler((sid) {
      if (!mounted) return;
      context.read<WorkbenchBloc>().add(WorkbenchSelectSessionRequested(sid));
    });
  }

  @override
  void dispose() {
    MacosBridge.setNotificationClickHandler(null);
    _promptCtrl.dispose();
    _timelineScroll.dispose();
    super.dispose();
  }

  void _recordSessionVisit(String? sessionId) {
    if (sessionId == null || sessionId.isEmpty) return;
    if (_navigatingHistory) {
      _navigatingHistory = false;
      return;
    }
    if (_historyIndex >= 0 &&
        _historyIndex < _history.length &&
        _history[_historyIndex] == sessionId) {
      return;
    }
    if (_historyIndex + 1 < _history.length) {
      _history.removeRange(_historyIndex + 1, _history.length);
    }
    _history.add(sessionId);
    _historyIndex = _history.length - 1;
    setState(() {});
  }

  void _goBack() {
    if (_historyIndex <= 0) return;
    _historyIndex -= 1;
    _navigatingHistory = true;
    final sid = _history[_historyIndex];
    setState(() {});
    context.read<WorkbenchBloc>().add(WorkbenchSelectSessionRequested(sid));
  }

  void _goForward() {
    if (_historyIndex + 1 >= _history.length) return;
    _historyIndex += 1;
    _navigatingHistory = true;
    final sid = _history[_historyIndex];
    setState(() {});
    context.read<WorkbenchBloc>().add(WorkbenchSelectSessionRequested(sid));
  }

  void _openInspectorTab(int tab) {
    final wb = context.read<WorkbenchBloc>();
    if (!wb.state.inspectorOpen) {
      wb.add(const WorkbenchInspectorToggled());
    }
    setState(() => _inspectorTab = tab);
  }

  void _submitPrompt() {
    final text = _promptCtrl.text.trim();
    if (text.isEmpty) return;
    final wb = context.read<WorkbenchBloc>();
    final ws = context.read<HostBloc>().state.workspaceRoot;
    if (text == '/new') {
      if (!wb.state.connected) return;
      _promptCtrl.clear();
      wb.add(WorkbenchCreateSessionRequested(workspaceRoot: ws));
      return;
    }
    if (text == '/dry-run') {
      if (!wb.state.connected) return;
      _promptCtrl.clear();
      wb.add(WorkbenchCreateSessionRequested(workspaceRoot: ws, mode: 'dry-run'));
      return;
    }
    if (wb.state.activeSessionId == null || !wb.state.connected) {
      return;
    }
    _promptCtrl.clear();
    switch (text) {
      case '/compact':
        wb.add(const WorkbenchCompactRequested());
        return;
      case '/plan':
        wb.add(const WorkbenchPresetChanged('plan'));
        return;
      case '/build':
        wb.add(const WorkbenchPresetChanged('build'));
        return;
    }
    wb.add(
      WorkbenchPromptSubmitted(text: text, delivery: _delivery),
    );
    if (_timelineScroll.hasClients) {
      _timelineScroll.animateTo(
        _timelineScroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _openCommandPalette() async {
    final wbBloc = context.read<WorkbenchBloc>();
    final hostBloc = context.read<HostBloc>();
    await showDialog<void>(
      context: context,
      builder: (_) => _CommandPaletteDialog(
        wbBloc: wbBloc,
        hostBloc: hostBloc,
        onToggleSidebar: () => setState(() => _sidebarOpen = !_sidebarOpen),
        onOpenInspectorTab: _openInspectorTab,
        onOpenAuth: _openAuthDialog,
        onOpenHost: _openHostDialog,
        onOpenSettings: _openSettingsDialog,
      ),
    );
  }

  Future<void> _openSettingsDialog({bool checkForUpdates = false}) async {
    SettingsCubit? settingsCubit;
    try {
      settingsCubit = context.read<SettingsCubit>();
    } on Object {
      if (sl.isRegistered<SettingsCubit>()) {
        settingsCubit = sl<SettingsCubit>();
      }
    }
    if (settingsCubit == null) return;
    if (checkForUpdates && sl.isRegistered<UpdateCubit>()) {
      sl<UpdateCubit>().checkForUpdates();
    }
    final wbBloc = context.read<WorkbenchBloc>();
    await showDialog<void>(
      context: context,
      builder: (_) => MultiBlocProvider(
        providers: [
          BlocProvider<SettingsCubit>.value(value: settingsCubit!),
          BlocProvider<WorkbenchBloc>.value(value: wbBloc),
        ],
        child: SettingsDialog(
          onOpenProviderKeys: _openAuthDialog,
        ),
      ),
    );
  }

  Future<void> _openAuthDialog() async {
    final wbBloc = context.read<WorkbenchBloc>();
    await showDialog<void>(
      context: context,
      builder: (_) => MultiBlocProvider(
        providers: [
          BlocProvider<WorkbenchBloc>.value(value: wbBloc),
          BlocProvider<AuthCubit>(create: (_) => sl<AuthCubit>()..load()),
        ],
        child: BlocBuilder<WorkbenchBloc, WorkbenchState>(
          buildWhen: (prev, next) => prev.providers != next.providers,
          builder: (_, wbState) => ProviderAuthDialog(
            providers: wbState.providers,
            onSaved: () => wbBloc.add(const WorkbenchCatalogRefreshRequested()),
            onSyncMagpie: (draftEntries) async {
              await sl<AuthLocalDataSource>().saveEntries(draftEntries);
              final res = await sl<RuyiApiClientManager>().requireClient().reloadProviders();
              wbBloc.add(const WorkbenchCatalogRefreshRequested());
              return (
                count: (res['magpieModels'] as num?)?.toInt(),
                error: res['magpieError'] as String?,
              );
            },
          ),
        ),
      ),
    );
  }

  void _openPluginsView() {
    setState(() {
      _pluginsMounted = true;
      _pluginsOpen = true;
    });
  }

  void _onChatRailPressed() {
    setState(() {
      if (_pluginsOpen) {
        _pluginsOpen = false;
      } else {
        _sidebarOpen = !_sidebarOpen;
      }
    });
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
    final palette = context.palette;
    final l10n = context.l10n;

    return MultiBlocListener(
      listeners: [
        BlocListener<WorkbenchBloc, WorkbenchState>(
          listenWhen: (p, n) => p.activeSessionId != n.activeSessionId,
          listener: (context, state) => _recordSessionVisit(state.activeSessionId),
        ),
        BlocListener<WorkbenchBloc, WorkbenchState>(
          listenWhen: (p, n) => !p.connected && n.connected,
          listener: (context, state) {
            final ws = context.read<HostBloc>().state.workspaceRoot;
            if (ws.isNotEmpty) {
              context.read<WorkbenchBloc>().add(WorkbenchGitStatusRefreshRequested(ws));
            }
          },
        ),
      ],
      child: PlatformMenuBar(
        menus: [
          PlatformMenu(
            label: l10n.menuFile,
            menus: [
              PlatformMenuItem(
                label: l10n.newSession,
                shortcut: const SingleActivator(LogicalKeyboardKey.keyN, meta: true),
                onSelected: () => wbBloc.add(
                  WorkbenchCreateSessionRequested(workspaceRoot: workspaceRoot),
                ),
              ),
              PlatformMenuItem(
                label: l10n.openWorkspace,
                shortcut: const SingleActivator(LogicalKeyboardKey.keyO, meta: true),
                onSelected: () async {
                  final picked = await MacosBridge.pickDirectory(
                    initialPath: workspaceRoot,
                  );
                  if (picked != null && picked.isNotEmpty) {
                    hostBloc.add(HostWorkspacePicked(picked));
                  }
                },
              ),
              PlatformMenuItem(
                label: l10n.preferencesMenu,
                shortcut: const SingleActivator(LogicalKeyboardKey.comma, meta: true),
                onSelected: _openSettingsDialog,
              ),
            ],
          ),
          PlatformMenu(
            label: l10n.menuSession,
            menus: [
              PlatformMenuItem(
                label: l10n.commandPaletteMenu,
                shortcut: const SingleActivator(LogicalKeyboardKey.keyK, meta: true),
                onSelected: _openCommandPalette,
              ),
              PlatformMenuItem(
                label: l10n.compactContext,
                onSelected: activeSessionId == null
                    ? null
                    : () => wbBloc.add(const WorkbenchCompactRequested()),
              ),
              PlatformMenuItem(
                label: l10n.interruptTurn,
                shortcut: const SingleActivator(LogicalKeyboardKey.period, meta: true),
                onSelected: activeSessionId == null
                    ? null
                    : () => wbBloc.add(const WorkbenchInterruptRequested()),
              ),
              PlatformMenuItem(
                label: l10n.toggleSidebar,
                shortcut: const SingleActivator(LogicalKeyboardKey.backslash, meta: true),
                onSelected: () => setState(() => _sidebarOpen = !_sidebarOpen),
              ),
              PlatformMenuItem(
                label: l10n.toggleInspector,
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
          backgroundColor: palette.bgCanvas,
          body: Column(
            children: [
              TopToolbar(
                sidebarOpen: _sidebarOpen,
                canGoBack: _historyIndex > 0,
                canGoForward: _historyIndex + 1 < _history.length,
                onToggleSidebar: () => setState(() => _sidebarOpen = !_sidebarOpen),
                onGoBack: _goBack,
                onGoForward: _goForward,
                onOpenAuth: _openAuthDialog,
                onOpenHost: _openHostDialog,
              ),
              const _ErrorBanner(),
              Expanded(
                child: Row(
                  children: [
                    IconRail(
                      sidebarOpen: _sidebarOpen,
                      inspectorTab: _inspectorTab,
                      pluginsActive: _pluginsOpen,
                      onToggleSidebar: _onChatRailPressed,
                      onSelectInspectorTab: (idx) {
                        setState(() => _pluginsOpen = false);
                        _openInspectorTab(idx);
                      },
                      onOpenAuth: _openAuthDialog,
                      onOpenHost: _openHostDialog,
                      onOpenPlugins: _openPluginsView,
                      onOpenSettings: _openSettingsDialog,
                    ),
                    Expanded(
                      child: IndexedStack(
                        index: _pluginsOpen ? 1 : 0,
                        children: [
                          Row(
                            children: [
                              if (_sidebarOpen) const SessionsSidebar(),
                              Expanded(
                                child: Column(
                                  children: [
                                    Expanded(
                                      child: TimelinePane(
                                        scrollController: _timelineScroll,
                                        onOpenDiffTab: () => _openInspectorTab(1),
                                      ),
                                    ),
                                    const InteractionDock(),
                                    _MissingAuthBanner(onConfigure: _openAuthDialog),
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
                                selector: (s) =>
                                    s.inspectorOpen && s.activeSessionId != null,
                                builder: (context, open) {
                                  if (!open) return const SizedBox.shrink();
                                  return InspectorPane(
                                    selectedTab: _inspectorTab,
                                    onSelectTab: (idx) => setState(() => _inspectorTab = idx),
                                  );
                                },
                              ),
                            ],
                          ),
                          if (_pluginsMounted)
                            PluginsView(workspaceRoot: workspaceRoot)
                          else
                            const SizedBox.shrink(),
                        ],
                      ),
                    ),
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

class _MissingAuthBanner extends StatelessWidget {
  const _MissingAuthBanner({required this.onConfigure});

  final VoidCallback onConfigure;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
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
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Container(
              margin: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              decoration: BoxDecoration(
                color: palette.warningBg,
                border: Border.all(
                  color: palette.warningBorder.withValues(alpha: 0.7),
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  Icon(Icons.key_off_outlined, size: 15, color: palette.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.missingAuthBanner(match.first.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: palette.textPrimary),
                    ),
                  ),
                  TextButton(
                    onPressed: onConfigure,
                    child: Text(l10n.configureKey),
                  ),
                ],
              ),
            ),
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
    final palette = context.palette;
    final hostError = context.select((HostBloc b) => b.state.errorMessage);
    final wbError = context.select((WorkbenchBloc b) => b.state.errorMessage);
    final message = wbError ?? hostError;
    if (message == null) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: palette.errorBg,
        border: Border(bottom: BorderSide(color: palette.errorBorder)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 16, color: palette.error),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              message,
              style: TextStyle(fontSize: 12, color: palette.error),
            ),
          ),
          IconButton(
            icon: Icon(Icons.close, size: 14, color: palette.error),
            onPressed: () {
              if (wbError != null) {
                context.read<WorkbenchBloc>().add(const WorkbenchErrorCleared());
              } else {
                context.read<HostBloc>().add(const HostErrorCleared());
              }
            },
          ),
        ],
      ),
    );
  }
}

class _CommandPaletteDialog extends StatefulWidget {
  const _CommandPaletteDialog({
    required this.wbBloc,
    required this.hostBloc,
    required this.onToggleSidebar,
    required this.onOpenInspectorTab,
    required this.onOpenAuth,
    required this.onOpenHost,
    required this.onOpenSettings,
  });

  final WorkbenchBloc wbBloc;
  final HostBloc hostBloc;
  final VoidCallback onToggleSidebar;
  final ValueChanged<int> onOpenInspectorTab;
  final VoidCallback onOpenAuth;
  final VoidCallback onOpenHost;
  final VoidCallback onOpenSettings;

  @override
  State<_CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends State<_CommandPaletteDialog> {
  final TextEditingController _ctrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final wbState = widget.wbBloc.state;
    final ws = widget.hostBloc.state.workspaceRoot;
    final items = <({String label, String hint, IconData icon, VoidCallback run})>[
      (
        label: l10n.newRealSession,
        hint: '⌘N',
        icon: Icons.add,
        run: () => widget.wbBloc.add(WorkbenchCreateSessionRequested(workspaceRoot: ws)),
      ),
      (
        label: l10n.newDryRunSession,
        hint: '/dry-run',
        icon: Icons.science_outlined,
        run: () => widget.wbBloc.add(
          WorkbenchCreateSessionRequested(workspaceRoot: ws, mode: 'dry-run'),
        ),
      ),
      (
        label: l10n.openWorkspace,
        hint: '⌘O',
        icon: Icons.create_new_folder_outlined,
        run: () async {
          final picked = await MacosBridge.pickDirectory(initialPath: ws);
          if (picked != null && picked.isNotEmpty) {
            widget.hostBloc.add(HostWorkspacePicked(picked));
          }
        },
      ),
      if (wbState.activeSessionId != null)
        (
          label: l10n.compactContext,
          hint: '/compact',
          icon: Icons.compress_outlined,
          run: () => widget.wbBloc.add(const WorkbenchCompactRequested()),
        ),
      (
        label: l10n.openOverviewCmd,
        hint: '1',
        icon: Icons.space_dashboard_outlined,
        run: () => widget.onOpenInspectorTab(0),
      ),
      (
        label: l10n.openDiffCmd,
        hint: '2',
        icon: Icons.difference_outlined,
        run: () => widget.onOpenInspectorTab(1),
      ),
      (
        label: l10n.openJobsCmd,
        hint: '3',
        icon: Icons.terminal_outlined,
        run: () => widget.onOpenInspectorTab(2),
      ),
      (
        label: l10n.openPolicyCmd,
        hint: '4',
        icon: Icons.verified_user_outlined,
        run: () => widget.onOpenInspectorTab(3),
      ),
      (
        label: l10n.toggleSidebar,
        hint: '⌘\\',
        icon: Icons.view_sidebar_outlined,
        run: widget.onToggleSidebar,
      ),
      (
        label: l10n.providerKeysMenu,
        hint: '⌘,',
        icon: Icons.key_outlined,
        run: widget.onOpenAuth,
      ),
      (
        label: l10n.preferencesMenu,
        hint: l10n.themeSection,
        icon: Icons.tune_outlined,
        run: widget.onOpenSettings,
      ),
      (
        label: l10n.checkForUpdatesCmd,
        hint: l10n.updatesSection,
        icon: Icons.system_update_alt_outlined,
        run: () {
          if (sl.isRegistered<UpdateCubit>()) {
            sl<UpdateCubit>().checkForUpdates();
          }
          widget.onOpenSettings();
        },
      ),
      (
        label: l10n.hostConnection,
        hint: '${l10n.localLabel} / ${l10n.remoteLabel}',
        icon: Icons.dns_outlined,
        run: widget.onOpenHost,
      ),
      for (final s in wbState.sessions)
        (
          label: s.title.isNotEmpty ? s.title : s.sessionId,
          hint: s.sessionId,
          icon: Icons.chat_bubble_outline,
          run: () => widget.wbBloc.add(WorkbenchSelectSessionRequested(s.sessionId)),
        ),
    ];

    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? items
        : items
            .where((it) =>
                it.label.toLowerCase().contains(q) || it.hint.toLowerCase().contains(q))
            .toList(growable: false);

    return Dialog(
      child: SizedBox(
        width: 520,
        height: 400,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: _ctrl,
                autofocus: true,
                onChanged: (v) => setState(() => _query = v),
                onSubmitted: (_) {
                  if (filtered.isNotEmpty) {
                    Navigator.of(context).pop();
                    filtered.first.run();
                  }
                },
                decoration: InputDecoration(
                  hintText: l10n.commandPaletteHint,
                  prefixIcon: const Icon(Icons.search, size: 18),
                  isDense: true,
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: filtered.length,
                itemBuilder: (context, index) {
                  final item = filtered[index];
                  return ListTile(
                    dense: true,
                    leading: Icon(item.icon, size: 16, color: palette.textSecondary),
                    title: Text(
                      item.label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: palette.textPrimary),
                    ),
                    trailing: Text(
                      item.hint,
                      style: TextStyle(
                        fontSize: 11,
                        fontFamily: 'Menlo',
                        color: palette.textMuted,
                      ),
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      item.run();
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
