import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/ui_feedback.dart';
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
import '../../domain/entities/workbench_entities.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/inspector_tab.dart';
import '../bloc/workbench_state.dart';
import '../widgets/command_palette_dialog.dart';
import '../widgets/composer_bar.dart';
import '../widgets/icon_rail.dart';
import '../widgets/new_session_dialog.dart';
import '../widgets/workbench_banners.dart';
import '../widgets/workbench_panel_layout.dart';
import '../widgets/workbench_panel_resize_handle.dart';
import '../widgets/inspector_shell.dart';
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
  final FocusNode _composerFocus = FocusNode();
  final FocusNode _errorRetryFocus = FocusNode();
  final GlobalKey<ComposerBarState> _composerKey =
      GlobalKey<ComposerBarState>();
  final ScrollController _timelineScroll = ScrollController();
  final List<String> _history = <String>[];
  int _historyIndex = -1;
  bool _navigatingHistory = false;
  StreamSubscription<Map<String, dynamic>>? _nativeSub;

  String _delivery = 'steer';
  bool _sidebarOpen = true;
  bool _sidebarAutoCollapsed = false;
  bool _inspectorAutoCollapsed = false;
  bool _inspectorOverlayOpen = false;
  double _sidebarWidth = 240;
  double _inspectorWidth = 330;
  bool _pluginsOpen = false;
  bool _pluginsMounted = false;
  bool _timelineSearchOpen = false;

  @override
  void initState() {
    super.initState();
    MacosBridge.setNotificationClickHandler((sid) {
      if (!mounted) return;
      context.read<WorkbenchBloc>().add(WorkbenchSelectSessionRequested(sid));
    });
    _nativeSub = MacosBridge.nativeEvents.listen(_handleNativeEvent);
    _loadLayoutPrefs();
  }

  Future<void> _loadLayoutPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final sw = prefs.getDouble('ruyi_sidebar_width');
      final iw = prefs.getDouble('ruyi_inspector_width');
      if (!mounted) return;
      setState(() {
        if (sw != null) _sidebarWidth = sw.clamp(200.0, 360.0);
        if (iw != null) _inspectorWidth = iw.clamp(260.0, 720.0);
      });
    } catch (_) {
      // Layout preferences are optional.
    }
  }

  Future<void> _saveLayoutPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('ruyi_sidebar_width', _sidebarWidth);
      await prefs.setDouble('ruyi_inspector_width', _inspectorWidth);
    } catch (_) {
      // Best-effort panel width persistence.
    }
  }

  void _handleNativeEvent(Map<String, dynamic> event) {
    if (!mounted) return;
    final method = event['method'];
    if (method == 'urlOpened') {
      final raw = '${event['url'] ?? ''}';
      final uri = Uri.tryParse(raw);
      if (uri == null || uri.scheme != 'ruyi') return;
      final host = uri.host;
      if (host == 'session') {
        final sid = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : '';
        if (sid.isNotEmpty) {
          context.read<WorkbenchBloc>().add(WorkbenchSelectSessionRequested(sid));
        }
        return;
      }
      if (host == 'new' || host == 'new-session' || uri.path == '/new') {
        _openNewSessionDialog(
          initialPrompt: uri.queryParameters['prompt'],
          initialMode: uri.queryParameters['mode'] ?? 'real',
        );
      }
      return;
    }
    if (method == 'quickAction' || method == 'globalHotkey') {
      final action = '${event['action'] ?? 'quickComposer'}';
      if (action == 'newSession') {
        _openNewSessionDialog();
      } else {
        _focusComposer();
      }
    }
  }

  void _focusComposer() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _composerFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    MacosBridge.setNotificationClickHandler(null);
    _nativeSub?.cancel();
    _composerFocus.dispose();
    _errorRetryFocus.dispose();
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
    unawaited(_restoreInspectorSessionPrefs(sessionId));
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

  double _currentBodyWidth() =>
      (MediaQuery.sizeOf(context).width - WorkbenchPanelLayout.iconRailWidth)
          .clamp(0.0, double.infinity);

  bool _inspectorFitsCurrentWindow(WorkbenchState state) =>
      WorkbenchPanelLayout.resolve(
        bodyWidth: _currentBodyWidth(),
        wantSidebarOpen: false,
        desiredSidebarWidth: _sidebarWidth,
        wantInspectorOpen: state.activeSessionId != null,
        desiredInspectorWidth: _inspectorWidth,
      ).inspectorOpen;

  void _toggleInspector() {
    final wb = context.read<WorkbenchBloc>();
    if (_inspectorOverlayOpen) {
      setState(() => _inspectorOverlayOpen = false);
      return;
    }
    final nextOpen = !wb.state.inspectorOpen;
    if (nextOpen && wb.state.activeSessionId != null && !_inspectorFitsCurrentWindow(wb.state)) {
      setState(() => _inspectorOverlayOpen = true);
      return;
    }
    wb.add(const WorkbenchInspectorToggled());
    unawaited(_saveInspectorSessionPrefs(wb.state.activeSessionId, open: nextOpen));
  }

  void _toggleSidebar({WorkbenchPanelLayout? currentLayout}) {
    final wb = context.read<WorkbenchBloc>();
    final wantInspectorOpen = wb.state.inspectorOpen && wb.state.activeSessionId != null;
    final bodyWidth = _currentBodyWidth();
    final layout = currentLayout ??
        WorkbenchPanelLayout.resolve(
          bodyWidth: bodyWidth,
          wantSidebarOpen: _sidebarOpen,
          desiredSidebarWidth: _sidebarWidth,
          wantInspectorOpen: wantInspectorOpen,
          desiredInspectorWidth: _inspectorWidth,
          sidebarAutoCollapsed: _sidebarAutoCollapsed,
          inspectorAutoCollapsed: _inspectorAutoCollapsed,
        );

    if (layout.sidebarOpen) {
      setState(() => _sidebarOpen = false);
      return;
    }

    // When the sidebar is hidden because the window is too narrow for both
    // side panels, yield the right inspector first so the first click opens
    // the sidebar immediately.
    final autoCollapsed = _sidebarOpen && !layout.sidebarOpen;
    if (wantInspectorOpen) {
      final fitsSidebarAlone = WorkbenchPanelLayout.resolve(
        bodyWidth: bodyWidth,
        wantSidebarOpen: true,
        desiredSidebarWidth: _sidebarWidth,
        wantInspectorOpen: false,
        desiredInspectorWidth: _inspectorWidth,
      ).sidebarOpen;
      if (fitsSidebarAlone) {
        if (!_sidebarOpen) {
          setState(() => _sidebarOpen = true);
        }
        _toggleInspector();
        return;
      }
    }

    if (autoCollapsed) {
      RuyiToast.show(
        context,
        tr(
          context,
          en: 'Window is too narrow to show the sidebar',
          zh: '窗口过窄，暂无法展开左侧边栏',
        ),
        kind: RuyiToastKind.info,
      );
      return;
    }

    setState(() => _sidebarOpen = true);
  }

  void _openInspectorTab(InspectorTabKind tab) {
    final wb = context.read<WorkbenchBloc>();
    if (wb.state.activeSessionId != null && !_inspectorFitsCurrentWindow(wb.state)) {
      wb.add(WorkbenchInspectorTabSelected(tab));
      setState(() => _inspectorOverlayOpen = true);
      unawaited(_saveInspectorSessionPrefs(wb.state.activeSessionId, tab: tab, open: true));
      return;
    }
    if (_inspectorOverlayOpen) {
      setState(() => _inspectorOverlayOpen = false);
    }
    wb.add(WorkbenchInspectorTabSelected(tab));
    unawaited(_saveInspectorSessionPrefs(wb.state.activeSessionId, tab: tab, open: true));
  }

  Future<void> _saveInspectorSessionPrefs(
    String? sessionId, {
    InspectorTabKind? tab,
    bool? open,
  }) async {
    if (sessionId == null || sessionId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (tab != null) {
        await prefs.setString('ruyi_inspector_tab_key_$sessionId', tab.storageKey);
        await prefs.remove('ruyi_inspector_tab_$sessionId');
      }
      if (open != null) await prefs.setBool('ruyi_inspector_open_$sessionId', open);
    } catch (_) {
      // Best-effort inspector state persistence.
    }
  }

  Future<void> _restoreInspectorSessionPrefs(String sessionId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final wb = context.read<WorkbenchBloc>();
      if (wb.state.activeSessionId != sessionId) return;
      final savedTab =
          InspectorTabKind.fromStorageKey(prefs.getString('ruyi_inspector_tab_key_$sessionId')) ??
              InspectorTabKind.fromStorage(prefs.getInt('ruyi_inspector_tab_$sessionId'));
      final savedOpen = prefs.getBool('ruyi_inspector_open_$sessionId');
      if (savedTab != null && savedTab != wb.state.inspectorTab) {
        wb.add(WorkbenchInspectorTabSelected(savedTab));
      }
      if (savedOpen != null && savedOpen != wb.state.inspectorOpen) {
        wb.add(WorkbenchInspectorOpenSet(savedOpen));
      }
    } catch (_) {
      // Best-effort inspector state restore.
    }
  }

  void _submitPrompt([List<WorkbenchAttachment> attachments = const <WorkbenchAttachment>[]]) {
    final text = _promptCtrl.text.trim();
    if (text.isEmpty) return;
    final wb = context.read<WorkbenchBloc>();
    final hostWs = context.read<HostBloc>().state.workspaceRoot;
    final ws = wb.state.activeWorkspaceRoot(hostWs);
    if (!wb.state.connected) {
      RuyiToast.show(
        context,
        tr(context, en: 'Host is not connected', zh: '宿主未连接'),
        kind: RuyiToastKind.error,
      );
      return;
    }
    if (text == '/new') {
      _promptCtrl.clear();
      _openNewSessionDialog();
      return;
    }
    if (text == '/dry-run') {
      _promptCtrl.clear();
      wb.add(WorkbenchCreateSessionRequested(workspaceRoot: ws, mode: 'dry-run'));
      return;
    }
    if (text == '/replay') {
      _promptCtrl.clear();
      wb.add(WorkbenchCreateSessionRequested(workspaceRoot: ws, mode: 'replay'));
      return;
    }
    if (!wb.state.kernelAvailable) {
      RuyiToast.show(
        context,
        context.l10n.kernelMissingBody,
        kind: RuyiToastKind.error,
      );
      return;
    }
    if (wb.state.activeSessionId == null) {
      _promptCtrl.clear();
      wb.add(WorkbenchCreateSessionRequested(
        workspaceRoot: ws,
        initialPrompt: text,
        attachments: attachments,
      ));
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
    wb.add(WorkbenchPromptSubmitted(
      text: text,
      delivery: _delivery,
      attachments: attachments,
    ));
  }

  Future<void> _openNewSessionDialog({
    String? initialPrompt,
    String? initialMode,
    bool initialWorktree = false,
  }) async {
    final wb = context.read<WorkbenchBloc>();
    final hostWs = context.read<HostBloc>().state.workspaceRoot;
    final ws = wb.state.activeWorkspaceRoot(hostWs);
    final req = await showDialog<NewSessionRequest>(
      context: context,
      builder: (_) => NewSessionDialog(
        initialWorkspace: ws,
        initialPrompt: initialPrompt,
        initialMode: initialMode ?? 'real',
        initialWorktree: initialWorktree,
        models: wb.state.models,
        activeModel: wb.state.session.activeModel,
        thinkingLevel: wb.state.thinkingLevel,
      ),
    );
    if (req == null || !mounted) return;
    wb.add(WorkbenchCreateSessionRequested(
      workspaceRoot: req.workspaceRoot,
      mode: req.mode,
      model: req.model,
      preset: req.preset,
      approval: req.approval,
      thinking: req.thinking,
      initialPrompt: req.initialPrompt,
      worktree: req.worktree,
    ));
  }

  void _submitQuickPrompt(String text) {
    _promptCtrl.text = text;
    _promptCtrl.selection = TextSelection.collapsed(offset: text.length);
    _submitPrompt();
  }

  Future<void> _showShortcutsHelp() async {
    final l10n = context.l10n;
    final rows = <(String, String)>[
      ('⌘N', l10n.newSession),
      ('⌘K', l10n.commandPaletteMenu),
      ('⌘F', tr(context, en: 'Search in conversation', zh: '会话内搜索')),
      ('⌘O', l10n.openWorkspace),
      ('⌘,', l10n.preferencesMenu),
      ('⇧⌘K', l10n.providerKeysMenu),
      ('⌘1–⌘5', tr(context, en: 'Inspector: New Tab / Review / Terminal / Files / Browser', zh: '检查器：新标签 / 审阅 / 终端 / 文件 / 浏览器')),
      ('⌘\\', l10n.toggleSidebar),
      ('⇧⌘I', l10n.toggleInspector),
      ('⌘J', tr(context, en: 'Toggle inspector', zh: '切换检查器')),
      ('⌥Space', tr(context, en: 'Global quick composer', zh: '全局快速输入')),
      ('⌘.', l10n.interruptTurn),
      ('⌥A', tr(context, en: 'Allow the first pending approval', zh: '允许首个待审批')),
      ('⌥⇧A', tr(context, en: 'Always allow the first pending approval', zh: '总是允许首个待审批')),
      ('⌥D', tr(context, en: 'Deny the first pending approval', zh: '拒绝首个待审批')),
      ('⌘/ ', tr(context, en: 'Shortcut help', zh: '快捷键帮助')),
    ];
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final palette = ctx.palette;
        return AlertDialog(
          backgroundColor: palette.bgCanvas,
          surfaceTintColor: Colors.transparent,
          title: Text(tr(ctx, en: 'Keyboard shortcuts', zh: '键盘快捷键')),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final row in rows)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Container(
                            constraints: const BoxConstraints(minWidth: 120),
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: palette.bgSubtle,
                              borderRadius: BorderRadius.circular(RuyiRadius.sm),
                              border: Border.all(color: palette.borderHairline),
                            ),
                            child: Text(
                              row.$1,
                              textAlign: TextAlign.center,
                              style: RuyiTextStyles.caption.copyWith(
                                
                                fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              row.$2,
                              style: RuyiTextStyles.bodySmall.copyWith( color: palette.textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(ctx.l10n.close),
            ),
          ],
        );
      },
    );
  }

  Future<void> _exportSessionMarkdown() async {
    final wb = context.read<WorkbenchBloc>();
    final state = wb.state;
    final sid = state.activeSessionId;
    if (sid == null) {
      RuyiToast.show(
        context,
        tr(context, en: 'Select a session first', zh: '请先选择会话'),
        kind: RuyiToastKind.warning,
      );
      return;
    }
    final outPath = await MacosBridge.saveFile(suggestedName: '$sid.md');
    if (outPath == null || outPath.isEmpty || !mounted) return;
    String title = sid;
    for (final s in state.sessions) {
      if (s.sessionId == sid && s.title.isNotEmpty) {
        title = s.title;
        break;
      }
    }
    final buffer = StringBuffer()
      ..writeln('# Ruyi session: $title')
      ..writeln()
      ..writeln('- session: `$sid`')
      ..writeln('- exported: ${DateTime.now().toIso8601String()}')
      ..writeln('- model: `${state.session.activeModel}` · preset: `${state.session.preset}` · approval: `${state.session.approvalPolicy}`')
      ..writeln();
    for (final card in state.visibleCards) {
      switch (card.kind) {
        case TimelineCardKind.user:
          buffer
            ..writeln('## User')
            ..writeln()
            ..writeln(card.body)
            ..writeln();
        case TimelineCardKind.assistant:
          final trust =
              card.turnIndex != null ? state.session.trustByTurn[card.turnIndex!] : null;
          buffer.writeln('## Assistant');
          if (trust != null) {
            final meta = <String>[
              if (trust.model != null) trust.model!,
              if (trust.cacheHitPercent != null)
                'cache ${trust.cacheHitPercent!.toStringAsFixed(0)}%',
              if (trust.durationMs != null)
                '${(trust.durationMs! / 1000).toStringAsFixed(1)}s',
              if (trust.snapshotId != null) 'snapshot ${trust.snapshotId}',
            ].join(' · ');
            if (meta.isNotEmpty) {
              buffer
                ..writeln()
                ..writeln('> $meta');
            }
          }
          buffer
            ..writeln()
            ..writeln(card.body)
            ..writeln();
        case TimelineCardKind.tool:
          buffer
            ..writeln('### Tool `${card.toolName ?? card.title}` (${card.toolStatus ?? ''})')
            ..writeln();
          if ((card.toolArgs ?? '').isNotEmpty) {
            buffer
              ..writeln('```')
              ..writeln(card.toolArgs)
              ..writeln('```')
              ..writeln();
          }
          if ((card.toolOutput ?? '').isNotEmpty) {
            buffer
              ..writeln('```')
              ..writeln(card.toolOutput)
              ..writeln('```')
              ..writeln();
          }
        case TimelineCardKind.reasoning:
          buffer
            ..writeln('### Reasoning')
            ..writeln()
            ..writeln(card.body)
            ..writeln();
        case TimelineCardKind.error:
        case TimelineCardKind.approval:
          buffer
            ..writeln('> **${card.title}**${card.errorCode != null ? ' (`${card.errorCode}`)' : ''}: ${card.body}')
            ..writeln();
        case TimelineCardKind.system:
        case TimelineCardKind.audit:
        case TimelineCardKind.plan:
          if (card.body.isNotEmpty) {
            buffer
              ..writeln('---')
              ..writeln()
              ..writeln('*${card.title}: ${card.body}*')
              ..writeln();
          }
      }
    }
    try {
      await File(outPath).writeAsString(buffer.toString(), flush: true);
      if (!mounted) return;
      RuyiToast.show(
        context,
        tr(context, en: 'Session report exported to Markdown', zh: '已导出会话 Markdown 报告'),
        kind: RuyiToastKind.success,
      );
    } catch (e) {
      if (!mounted) return;
      RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
    }
  }

  Future<void> _openCommandPalette() async {
    final wbBloc = context.read<WorkbenchBloc>();
    final hostBloc = context.read<HostBloc>();
    wbBloc.add(const WorkbenchSkillsRequested());
    await showDialog<void>(
      context: context,
      builder: (_) => CommandPaletteDialog(
        wbBloc: wbBloc,
        hostBloc: hostBloc,
        onToggleSidebar: _toggleSidebar,
        onOpenInspectorTab: _openInspectorTab,
        onOpenAuth: _openAuthDialog,
        onOpenHost: _openHostDialog,
        onOpenSettings: _openSettingsDialog,
        onNewSession: _openNewSessionDialog,
        onExportMarkdown: _exportSessionMarkdown,
        onInsertPrompt: (text) {
          _promptCtrl.text = text;
          _promptCtrl.selection = TextSelection.collapsed(offset: text.length);
          _focusComposer();
        },
      ),
    );
    if (mounted) _focusComposer();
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
      final channel = settingsCubit.state.updateChannel;
      sl<UpdateCubit>().checkForUpdates(includePrerelease: channel == 'preview');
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

  void _focusPendingInteraction() {
    if (_pluginsOpen) {
      setState(() => _pluginsOpen = false);
    }
    final wb = context.read<WorkbenchBloc>();
    final s = wb.state;
    if (s.session.pendingApprovals.isNotEmpty ||
        s.session.pendingQuestions.isNotEmpty) {
      // Current session already has pending interactions visible in InteractionDock.
      if (s.inspectorOpen) {
        wb.add(const WorkbenchInspectorToggled());
      }
      return;
    }
    for (final entry in s.sessionSummaries.entries) {
      if (entry.key != s.activeSessionId && entry.value.pendingCount > 0) {
        wb.add(WorkbenchSelectSessionRequested(entry.key));
        return;
      }
    }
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

  void _handleErrorStatusTap() {
    final wb = context.read<WorkbenchBloc>();
    final host = context.read<HostBloc>();
    final hasError =
        (wb.state.errorMessage?.startsWith('SSE stream error:') ?? false) ||
            host.state.errorMessage != null;
    if (!hasError) {
      unawaited(_openHostDialog());
      return;
    }
    final duration = RuyiMotion.effective(context, RuyiMotion.panel);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_timelineScroll.hasClients) {
        _timelineScroll.animateTo(
          _timelineScroll.position.maxScrollExtent,
          duration: duration,
          curve: RuyiMotion.curve,
        );
      }
      _errorRetryFocus.requestFocus();
    });
  }

  void _openModelChooser() {
    final opened = _composerKey.currentState?.openModelPicker() ?? false;
    if (!opened) unawaited(_openAuthDialog());
  }

  @override
  Widget build(BuildContext context) {
    final hostBloc = context.read<HostBloc>();
    final wbBloc = context.read<WorkbenchBloc>();
    final workspaceRoot = context.select((HostBloc b) => b.state.workspaceRoot);
    final activeSessionId = context.select((WorkbenchBloc b) => b.state.activeSessionId);
    final palette = context.palette;
    final l10n = context.l10n;

    final appProvidedMenus = <PlatformMenuItem>[
      for (final type in const [
        PlatformProvidedMenuItemType.about,
        PlatformProvidedMenuItemType.servicesSubmenu,
        PlatformProvidedMenuItemType.hide,
        PlatformProvidedMenuItemType.hideOtherApplications,
        PlatformProvidedMenuItemType.showAllApplications,
        PlatformProvidedMenuItemType.quit,
      ])
        if (PlatformProvidedMenuItem.hasMenu(type))
          PlatformProvidedMenuItem(type: type),
    ];
    final windowProvidedMenus = <PlatformMenuItem>[
      for (final type in const [
        PlatformProvidedMenuItemType.minimizeWindow,
        PlatformProvidedMenuItemType.zoomWindow,
        PlatformProvidedMenuItemType.toggleFullScreen,
        PlatformProvidedMenuItemType.arrangeWindowsInFront,
      ])
        if (PlatformProvidedMenuItem.hasMenu(type))
          PlatformProvidedMenuItem(type: type),
    ];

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
        BlocListener<WorkbenchBloc, WorkbenchState>(
          listenWhen: (p, n) =>
              p.gitRefreshNonce != n.gitRefreshNonce && n.connected,
          listener: (context, state) {
            final ws = context.read<HostBloc>().state.workspaceRoot;
            if (ws.isNotEmpty) {
              context.read<WorkbenchBloc>().add(WorkbenchGitStatusRefreshRequested(ws));
            }
          },
        ),
        BlocListener<WorkbenchBloc, WorkbenchState>(
          listenWhen: (p, n) => p.actionFeedbackNonce != n.actionFeedbackNonce,
          listener: (context, state) {
            final message = state.actionFeedback;
            if (message == null || message.isEmpty) return;
            RuyiToast.show(
              context,
              message,
              kind: state.actionFeedbackIsError ? RuyiToastKind.error : RuyiToastKind.success,
            );
          },
        ),
      ],
      child: PlatformMenuBar(
        menus: [
          if (appProvidedMenus.isNotEmpty)
            PlatformMenu(
              label: l10n.appTitle,
              menus: appProvidedMenus,
            ),
          PlatformMenu(
            label: l10n.menuFile,
            menus: [
              PlatformMenuItem(
                label: l10n.newSession,
                shortcut: const SingleActivator(LogicalKeyboardKey.keyN, meta: true),
                onSelected: _openNewSessionDialog,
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
                label: l10n.providerKeysMenu,
                shortcut: const SingleActivator(
                  LogicalKeyboardKey.keyK,
                  meta: true,
                  shift: true,
                ),
                onSelected: _openAuthDialog,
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
                onSelected: _toggleSidebar,
              ),
              PlatformMenuItem(
                label: l10n.toggleInspector,
                shortcut: const SingleActivator(
                  LogicalKeyboardKey.keyI,
                  meta: true,
                  shift: true,
                ),
                onSelected: _toggleInspector,
              ),
            ],
          ),
          if (windowProvidedMenus.isNotEmpty)
            PlatformMenu(
              label: tr(context, en: 'Window', zh: '窗口'),
              menus: windowProvidedMenus,
            ),
        ],
        child: CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.digit1, meta: true): () =>
                _openInspectorTab(InspectorTabKind.overview),
            const SingleActivator(LogicalKeyboardKey.digit2, meta: true): () =>
                _openInspectorTab(InspectorTabKind.review),
            const SingleActivator(LogicalKeyboardKey.digit3, meta: true): () =>
                _openInspectorTab(InspectorTabKind.terminal),
            const SingleActivator(LogicalKeyboardKey.digit4, meta: true): () =>
                _openInspectorTab(InspectorTabKind.files),
            const SingleActivator(LogicalKeyboardKey.digit5, meta: true): () =>
                _openInspectorTab(InspectorTabKind.browser),
            const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () {
              if (activeSessionId != null) {
                setState(() => _timelineSearchOpen = !_timelineSearchOpen);
              } else {
                _openCommandPalette();
              }
            },
            const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () {
              _openCommandPalette();
            },
            const SingleActivator(LogicalKeyboardKey.keyN, meta: true): () {
              _openNewSessionDialog();
            },
            const SingleActivator(LogicalKeyboardKey.keyJ, meta: true):
                _toggleInspector,
            const SingleActivator(LogicalKeyboardKey.slash, meta: true): () =>
                _showShortcutsHelp(),
            const SingleActivator(LogicalKeyboardKey.keyA, alt: true): () {
              final pending = wbBloc.state.session.pendingApprovals;
              if (pending.isNotEmpty) {
                wbBloc.add(WorkbenchApprovalResponded(
                  approval: pending.first,
                  decision: 'allow',
                ));
              }
            },
            const SingleActivator(LogicalKeyboardKey.keyA, alt: true, shift: true): () {
              final pending = wbBloc.state.session.pendingApprovals;
              if (pending.isNotEmpty) {
                wbBloc.add(WorkbenchApprovalResponded(
                  approval: pending.first,
                  decision: 'allow',
                  saveRule: true,
                ));
              }
            },
            const SingleActivator(LogicalKeyboardKey.keyD, alt: true): () {
              final pending = wbBloc.state.session.pendingApprovals;
              if (pending.isNotEmpty) {
                wbBloc.add(WorkbenchApprovalResponded(
                  approval: pending.first,
                  decision: 'deny',
                ));
              }
            },
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
          backgroundColor: palette.bgSidebar,
          body: LayoutBuilder(
            builder: (context, windowConstraints) {
              final inspectorOpen = context.select(
                (WorkbenchBloc b) =>
                    b.state.inspectorOpen && b.state.activeSessionId != null,
              );
              final bodyWidth =
                  (windowConstraints.maxWidth - WorkbenchPanelLayout.iconRailWidth)
                      .clamp(0.0, double.infinity);
              final panelLayout = WorkbenchPanelLayout.resolve(
                bodyWidth: bodyWidth,
                wantSidebarOpen: _sidebarOpen,
                desiredSidebarWidth: _sidebarWidth,
                wantInspectorOpen: inspectorOpen,
                desiredInspectorWidth: _inspectorWidth,
                sidebarAutoCollapsed: _sidebarAutoCollapsed,
                inspectorAutoCollapsed: _inspectorAutoCollapsed,
              );
              _sidebarAutoCollapsed = _sidebarOpen && !panelLayout.sidebarOpen;
              _inspectorAutoCollapsed = inspectorOpen && !panelLayout.inspectorOpen;
              if (panelLayout.inspectorOpen && _inspectorOverlayOpen) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _inspectorOverlayOpen) {
                    setState(() => _inspectorOverlayOpen = false);
                  }
                });
              }
              final showInspectorOverlay = !_pluginsOpen &&
                  _inspectorOverlayOpen &&
                  !panelLayout.inspectorOpen &&
                  context.select((WorkbenchBloc b) => b.state.activeSessionId != null);
              final expandCanvasLeft = !_pluginsOpen && !panelLayout.sidebarOpen;
              final railLeft = expandCanvasLeft
                  ? WorkbenchPanelLayout.collapsedCanvasLeftMargin
                  : 0.0;
              final railWidth = expandCanvasLeft
                  ? WorkbenchPanelLayout.collapsedIconRailWidth
                  : WorkbenchPanelLayout.iconRailWidth;
              final floatingLeftRailInset = expandCanvasLeft
                  ? WorkbenchPanelLayout.collapsedIconRailWidth
                  : 0.0;
              return Column(
                children: [
                  TopToolbar(
                    sidebarWidth: _pluginsOpen
                        ? WorkbenchPanelLayout.iconRailWidth + 240
                        : (panelLayout.sidebarOpen
                            ? WorkbenchPanelLayout.iconRailWidth +
                                panelLayout.sidebarWidth +
                                WorkbenchPanelLayout.resizeHandleWidth
                            : 128),
                    sidebarOpen: panelLayout.sidebarOpen,
                    pluginsOpen: _pluginsOpen,
                    canGoBack: _historyIndex > 0,
                    canGoForward: _historyIndex + 1 < _history.length,
                    onToggleSidebar: () => _toggleSidebar(currentLayout: panelLayout),
                    onGoBack: _goBack,
                    onGoForward: _goForward,
                    onOpenAuth: _openAuthDialog,
                    onToggleInspector: _toggleInspector,
                  ),
                  Expanded(
                    child: Stack(
                      children: [
                        IndexedStack(
                          index: _pluginsOpen ? 1 : 0,
                          children: [
                            Row(
                              children: [
                                SizedBox(
                                  width: expandCanvasLeft
                                      ? 0
                                      : WorkbenchPanelLayout.iconRailWidth,
                                ),
                                AnimatedSize(
                                  duration: RuyiMotion.effective(
                                    context,
                                    RuyiMotion.panel,
                                  ),
                                  curve: Curves.easeOutCubic,
                                  alignment: Alignment.centerLeft,
                                  clipBehavior: Clip.hardEdge,
                                  child: panelLayout.sidebarOpen
                                      ? Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            SizedBox(
                                              width: panelLayout.sidebarWidth,
                                              child: SessionsSidebar(
                                                width: panelLayout.sidebarWidth,
                                                onNewSession: _openNewSessionDialog,
                                                onNewWorktreeSession: () =>
                                                    _openNewSessionDialog(initialWorktree: true),
                                              ),
                                            ),
                                            WorkbenchPanelResizeHandle(
                                              tooltip: tr(context,
                                                  en: 'Resize sidebar', zh: '调整侧栏宽度'),
                                              onDrag: (dx) => setState(() {
                                                final maxSidebarWidth = (bodyWidth -
                                                        WorkbenchPanelLayout.minChatWidth -
                                                        WorkbenchPanelLayout.canvasRightMargin -
                                                        WorkbenchPanelLayout.resizeHandleWidth -
                                                        (panelLayout.inspectorOpen
                                                            ? _inspectorWidth
                                                            : 0.0))
                                                    .clamp(200.0, 360.0);
                                                _sidebarWidth = (_sidebarWidth + dx)
                                                    .clamp(200.0, maxSidebarWidth);
                                              }),
                                              onDragEnd: _saveLayoutPrefs,
                                              onDoubleTap: () {
                                                setState(() => _sidebarWidth = 240);
                                                _saveLayoutPrefs();
                                              },
                                            ),
                                          ],
                                        )
                                      : const SizedBox.shrink(),
                                ),
                                Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      expandCanvasLeft
                                          ? WorkbenchPanelLayout.collapsedCanvasLeftMargin
                                          : 0,
                                      0,
                                      WorkbenchPanelLayout.canvasRightMargin,
                                      8,
                                    ),
                                    child: Container(
                                      key: const ValueKey('workbench_canvas_card'),
                                      decoration: BoxDecoration(
                                        color: palette.bgCanvas,
                                        borderRadius: BorderRadius.circular(RuyiRadius.xl),
                                      ),
                                      foregroundDecoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(RuyiRadius.xl),
                                        border: Border.all(color: palette.borderHairline),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Builder(
                                      builder: (context) {
                                        final hasPending = context.select(
                                          (WorkbenchBloc b) =>
                                              b.state.session.pendingApprovals.isNotEmpty ||
                                              b.state.session.pendingQuestions.isNotEmpty,
                                        );
                                        return LayoutBuilder(
                                          builder: (context, constraints) {
                                            final maxDockHeight =
                                                (constraints.maxHeight * 0.35)
                                                    .clamp(120.0, 280.0);
                                            return Column(
                                              children: [
                                                ErrorBanner(
                                                  leftInset: floatingLeftRailInset,
                                                ),
                                                ModeBanner(
                                                  leftInset: floatingLeftRailInset,
                                                ),
                                                Expanded(
                                                  child: TimelinePane(
                                                    scrollController: _timelineScroll,
                                                    onOpenDiffTab: () =>
                                                        _openInspectorTab(InspectorTabKind.review),
                                                    onQuickPrompt: _submitQuickPrompt,
                                                    searchOpen: _timelineSearchOpen,
                                                    onCloseSearch: () =>
                                                        setState(() => _timelineSearchOpen = false),
                                                    floatingLeftRailInset:
                                                        floatingLeftRailInset,
                                                    onOpenHost: _openHostDialog,
                                                    onSwitchModel: _openModelChooser,
                                                    errorRetryFocusNode:
                                                        _errorRetryFocus,
                                                  ),
                                                ),
                                                if (hasPending)
                                                  InteractionDock(
                                                    maxHeight: maxDockHeight,
                                                    floatingLeftRailInset:
                                                        floatingLeftRailInset,
                                                  ),
                                                MissingAuthBanner(
                                                  onConfigure: _openAuthDialog,
                                                  floatingLeftRailInset:
                                                      floatingLeftRailInset,
                                                ),
                                                ComposerBar(
                                                  key: _composerKey,
                                                  promptController: _promptCtrl,
                                                  focusNode: _composerFocus,
                                                  delivery: _delivery,
                                                  onDeliveryChanged: (v) => setState(() => _delivery = v),
                                                  onSubmit: _submitPrompt,
                                                  onSubmitWithAttachments: _submitPrompt,
                                                  floatingLeftRailInset:
                                                      floatingLeftRailInset,
                                                  onOpenHost: _openHostDialog,
                                                  onErrorStatusTap: _handleErrorStatusTap,
                                                ),
                                              ],
                                            );
                                          },
                                        );
                                      },
                                    ),
                                  ),
                                  BlocSelector<WorkbenchBloc, WorkbenchState, InspectorTabKind>(
                                    selector: (s) => s.inspectorTab,
                                    builder: (context, inspectorTab) {
                                      return AnimatedSize(
                                        duration: RuyiMotion.effective(
                                          context,
                                          RuyiMotion.panel,
                                        ),
                                        curve: Curves.easeOutCubic,
                                        alignment: Alignment.centerRight,
                                        clipBehavior: Clip.hardEdge,
                                        child: panelLayout.inspectorOpen
                                            ? Stack(
                                                clipBehavior: Clip.none,
                                                children: [
                                                  InspectorPane(
                                                    width: panelLayout.inspectorWidth,
                                                    selectedTab: inspectorTab,
                                                    onSelectTab: _openInspectorTab,
                                                    onClose: _toggleInspector,
                                                  ),
                                                  Positioned(
                                                    left: -3,
                                                    top: 0,
                                                    bottom: 0,
                                                    child: WorkbenchPanelResizeHandle(
                                                      tooltip: tr(context,
                                                          en: 'Resize inspector', zh: '调整检查器宽度'),
                                                      onDrag: (dx) => setState(() {
                                                        final maxInspectorWidth = (bodyWidth -
                                                                WorkbenchPanelLayout.minChatWidth -
                                                                WorkbenchPanelLayout
                                                                    .canvasRightMargin -
                                                                (panelLayout.sidebarOpen
                                                                    ? _sidebarWidth +
                                                                        WorkbenchPanelLayout
                                                                            .resizeHandleWidth
                                                                    : 0.0))
                                                            .clamp(260.0, 720.0);
                                                        _inspectorWidth = (_inspectorWidth - dx)
                                                            .clamp(260.0, maxInspectorWidth);
                                                      }),
                                                      onDragEnd: _saveLayoutPrefs,
                                                      onDoubleTap: () {
                                                        setState(() => _inspectorWidth = 330);
                                                        _saveLayoutPrefs();
                                                      },
                                                    ),
                                                  ),
                                                ],
                                              )
                                            : const SizedBox.shrink(),
                                      );
                                    },
                                  ),
                                      ],
                                    ),
                                  ),
                                ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                const SizedBox(
                                  width: WorkbenchPanelLayout.iconRailWidth,
                                ),
                                Expanded(
                                  child: _pluginsMounted
                                      ? PluginsView(
                                          workspaceRoot: workspaceRoot,
                                          onClose: () =>
                                              setState(() => _pluginsOpen = false),
                                        )
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ),
                          ],
                        ),
                        Positioned(
                          left: railLeft,
                          top: 0,
                          bottom: expandCanvasLeft ? 8 : 0,
                          width: railWidth,
                          child: IconRail(
                            sidebarOpen: panelLayout.sidebarOpen,
                            pluginsActive: _pluginsOpen,
                            transparentBackground: expandCanvasLeft,
                            onToggleSidebar: () {
                              if (_pluginsOpen) {
                                setState(() => _pluginsOpen = false);
                              } else {
                                _toggleSidebar(currentLayout: panelLayout);
                              }
                            },
                            onSelectInspectorTab: (tab) {
                              setState(() => _pluginsOpen = false);
                              _openInspectorTab(tab);
                            },
                            onFocusPending: _focusPendingInteraction,
                            onOpenPlugins: _openPluginsView,
                            onOpenSettings: _openSettingsDialog,
                          ),
                        ),
                        if (showInspectorOverlay) ...[
                          Positioned.fill(
                            child: GestureDetector(
                              key: const ValueKey('inspector_overlay_scrim'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () => setState(() => _inspectorOverlayOpen = false),
                              child: ColoredBox(
                                color: context.tokens.overlayColor.withValues(alpha: 0.22),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 0,
                            top: 0,
                            bottom: 0,
                            child: BlocSelector<WorkbenchBloc, WorkbenchState, InspectorTabKind>(
                              selector: (s) => s.inspectorTab,
                              builder: (context, inspectorTab) {
                                final overlayWidth =
                                    (bodyWidth - 64).clamp(280.0, 480.0);
                                return Material(
                                  key: const ValueKey('inspector_overlay_drawer'),
                                  elevation: 12,
                                  shadowColor: context.tokens.overlayColor
                                      .withValues(alpha: 0.28),
                                  child: InspectorPane(
                                    width: overlayWidth,
                                    selectedTab: inspectorTab,
                                    onSelectTab: _openInspectorTab,
                                    onClose: () =>
                                        setState(() => _inspectorOverlayOpen = false),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
          ),
          ),
        ),
      ),
    );
  }
}





