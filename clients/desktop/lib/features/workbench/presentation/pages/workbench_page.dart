import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/error_mapper.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../core/widgets/ruyi_dialog_controls.dart';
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
import '../../domain/repositories/workbench_repository.dart';
import '../../domain/usecases/markdown_preview.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/inspector_tab.dart';
import '../bloc/workbench_state.dart';
import '../widgets/composer_bar.dart';
import '../widgets/icon_rail.dart';
import '../widgets/inspector_shell.dart';
import '../widgets/interaction_dock.dart';
import '../widgets/sessions_sidebar.dart';
import '../widgets/timeline_pane.dart';
import '../widgets/top_toolbar.dart';

class WorkbenchPanelLayout {
  const WorkbenchPanelLayout({
    required this.sidebarOpen,
    required this.sidebarWidth,
    required this.inspectorOpen,
    required this.inspectorWidth,
  });

  static const double iconRailWidth = 52.0;
  static const double collapsedIconRailWidth = 56.0;
  static const double collapsedCanvasLeftMargin = 8.0;
  static const double resizeHandleWidth = 6.0;
  static const double canvasRightMargin = 8.0;
  // Grounded in live macOS screenshot measurements (1366x893, ZH, 1:1 px):
  // Composer Row 1 needs ~546px idle, ~584px running (+Stop), ~640px running + longer model id;
  // Row 2 needs ~519px without branch, ~584px with short branch, ~639px with feature branch.
  static const double minChatWidth = 640.0;
  static const double expandHysteresis = 24.0;

  final bool sidebarOpen;
  final double sidebarWidth;
  final bool inspectorOpen;
  final double inspectorWidth;

  /// Progressively collapses side panels to keep the center timeline/composer
  /// at least [minChatWidth] wide without crushing the panels:
  /// 1. Keep both panels if they fit.
  /// 2. Otherwise collapse the left sidebar first.
  /// 3. If the right inspector still doesn't fit, collapse it too.
  static WorkbenchPanelLayout resolve({
    required double bodyWidth,
    required bool wantSidebarOpen,
    required double desiredSidebarWidth,
    required bool wantInspectorOpen,
    required double desiredInspectorWidth,
    bool sidebarAutoCollapsed = false,
    bool inspectorAutoCollapsed = false,
  }) {
    final sidebarReserve = wantSidebarOpen ? desiredSidebarWidth + resizeHandleWidth : 0.0;
    final inspectorReserve = wantInspectorOpen ? desiredInspectorWidth : 0.0;
    final sidebarThreshold = minChatWidth + (sidebarAutoCollapsed ? expandHysteresis : 0.0);
    final inspectorThreshold = minChatWidth + (inspectorAutoCollapsed ? expandHysteresis : 0.0);

    if (sidebarReserve + inspectorReserve <= bodyWidth - sidebarThreshold - canvasRightMargin) {
      return WorkbenchPanelLayout(
        sidebarOpen: wantSidebarOpen,
        sidebarWidth: wantSidebarOpen ? desiredSidebarWidth : 0.0,
        inspectorOpen: wantInspectorOpen,
        inspectorWidth: wantInspectorOpen ? desiredInspectorWidth : 0.0,
      );
    }

    // Step 1: Close the left sidebar first to preserve the center column.
    if (inspectorReserve <= bodyWidth - inspectorThreshold - canvasRightMargin) {
      return WorkbenchPanelLayout(
        sidebarOpen: false,
        sidebarWidth: 0.0,
        inspectorOpen: wantInspectorOpen,
        inspectorWidth: wantInspectorOpen ? desiredInspectorWidth : 0.0,
      );
    }

    // Step 2: Still too narrow — close the right inspector as well.
    return const WorkbenchPanelLayout(
      sidebarOpen: false,
      sidebarWidth: 0.0,
      inspectorOpen: false,
      inspectorWidth: 0.0,
    );
  }
}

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
    final req = await showDialog<_NewSessionRequest>(
      context: context,
      builder: (_) => _NewSessionDialog(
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
      builder: (_) => _CommandPaletteDialog(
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
                                            _PanelResizeHandle(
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
                                                _ErrorBanner(
                                                  leftInset: floatingLeftRailInset,
                                                ),
                                                _ModeBanner(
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
                                                _MissingAuthBanner(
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
                                                    child: _PanelResizeHandle(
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

class _MissingAuthBanner extends StatelessWidget {
  const _MissingAuthBanner({
    required this.onConfigure,
    this.floatingLeftRailInset = 0,
  });

  final VoidCallback onConfigure;
  final double floatingLeftRailInset;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.connected != n.connected ||
          p.providers != n.providers ||
          p.session.activeModel != n.session.activeModel,
      builder: (context, state) {
        if (!state.connected || state.providers.isEmpty) {
          return const SizedBox.shrink();
        }
        final blocking = state.blockingUnconfiguredProvider;
        if (blocking == null) {
          return const SizedBox.shrink();
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            const baseLeft = 20.0;
            const baseRight = 20.0;
            final leftPad = floatingLeftRailPadding(
              availableWidth: constraints.maxWidth,
              baseLeft: baseLeft,
              baseRight: baseRight,
              floatingLeftRailInset: floatingLeftRailInset,
            );
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Container(
                  margin: EdgeInsets.fromLTRB(leftPad, 0, baseRight, 8),
              decoration: BoxDecoration(
                color: palette.warningBg,
                border: Border.all(
                  color: palette.warningBorder.withValues(alpha: 0.7),
                ),
                borderRadius: BorderRadius.circular(RuyiRadius.md),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  HugeIcon(icon: RuyiIcons.lock, size: 15, color: palette.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.missingAuthBanner(blocking.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.label.copyWith( color: palette.textPrimary),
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
      },
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({this.leftInset = 0});

  final double leftInset;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final wbError = context.select((WorkbenchBloc b) => b.state.errorMessage);
    final wbErrorCode = context.select((WorkbenchBloc b) => b.state.errorCode);
    final lastFailedPrompt = context.select((WorkbenchBloc b) => b.state.lastFailedPrompt);
    // Connection errors render inline at the end of the timeline.
    if (wbError == null || wbError.startsWith('SSE stream error:')) {
      return const SizedBox.shrink();
    }
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final message = humanizeError(wbError, zh: isZh);
    final hint = errorRecoveryHint(wbErrorCode, zh: isZh);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: palette.errorBg,
        border: Border(bottom: BorderSide(color: palette.errorBorder)),
      ),
      padding: EdgeInsets.fromLTRB(12 + leftInset, 6, 12, 6),
      child: Row(
        children: [
          HugeIcon(icon: RuyiIcons.error, size: 16, color: palette.error),
          const SizedBox(width: 8),
          if (wbErrorCode != null && wbErrorCode.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: palette.bgCanvas,
                borderRadius: BorderRadius.circular(RuyiRadius.xs),
                border: Border.all(color: palette.errorBorder),
              ),
              child: Text(
                wbErrorCode,
                style: RuyiTextStyles.micro.copyWith(
                  
                  fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                  color: palette.error,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: SelectableText(
              hint == null ? message : '$message · $hint',
              style: RuyiTextStyles.label.copyWith( color: palette.error),
            ),
          ),
          if (wbErrorCode == 'KERNEL_UNAVAILABLE' || wbErrorCode == 'HTTP_503')
            TextButton(
              onPressed: () =>
                  context.read<WorkbenchBloc>().add(const WorkbenchKernelHealthRequested()),
              style: TextButton.styleFrom(foregroundColor: palette.error),
              child: Text(context.l10n.retry),
            )
          else if (lastFailedPrompt != null)
            TextButton(
              onPressed: () =>
                  context.read<WorkbenchBloc>().add(WorkbenchRetryPrompt(lastFailedPrompt)),
              style: TextButton.styleFrom(foregroundColor: palette.error),
              child: Text(context.l10n.retry),
            ),
          IconButton(
            tooltip: context.l10n.close,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            padding: EdgeInsets.zero,
            icon: HugeIcon(icon: RuyiIcons.close, size: 14, color: palette.error),
            onPressed: () =>
                context.read<WorkbenchBloc>().add(const WorkbenchErrorCleared()),
          ),
        ],
      ),
    );
  }
}

class _ModeBanner extends StatelessWidget {
  const _ModeBanner({this.leftInset = 0});

  final double leftInset;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (prev, next) =>
          prev.connected != next.connected ||
          prev.activeSessionId != next.activeSessionId ||
          prev.sessions != next.sessions ||
          prev.session.preset != next.session.preset ||
          prev.session.approvalPolicy != next.session.approvalPolicy ||
          prev.thinkingLevel != next.thinkingLevel ||
          prev.kernelAvailable != next.kernelAvailable ||
          prev.summaryStreamConnected != next.summaryStreamConnected ||
          prev.showAuditCards != next.showAuditCards ||
          prev.session.turnRunning != next.session.turnRunning,
      builder: (context, state) {
        if (!state.connected) return const SizedBox.shrink();
        String mode = 'real';
        for (final s in state.sessions) {
          if (s.sessionId == state.activeSessionId) {
            mode = s.mode.isEmpty ? 'real' : s.mode;
            break;
          }
        }
        final modeLabel = switch (mode) {
          'dry-run' => tr(context, en: 'Dry-run', zh: '预演'),
          'replay' => tr(context, en: 'Replay', zh: '回放'),
          _ => tr(context, en: 'Real', zh: '真实执行'),
        };
        final modeIcon = switch (mode) {
          'dry-run' => RuyiIcons.test,
          'replay' => RuyiIcons.retry,
          _ => RuyiIcons.play,
        };
        final kernelMissing = !state.kernelAvailable;
        final streamReconnecting = !state.summaryStreamConnected;
        final showBanner =
            mode != 'real' || kernelMissing || streamReconnecting || state.showAuditCards;
        if (!showBanner) return const SizedBox.shrink();
        return Container(
          width: double.infinity,
          padding: EdgeInsets.fromLTRB(16 + leftInset, 4, 16, 4),
          decoration: BoxDecoration(
            color: palette.bgCanvas,
            border: Border(
              bottom: BorderSide(
                color: palette.borderHairline.withValues(alpha: 0.45),
              ),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Tooltip(
                        message: tr(
                          context,
                          en: 'Execution mode: real applies changes, dry-run simulates effects, replay reuses recorded outcomes.',
                          zh: '执行模式：真实执行会读写文件，预演模式仅模拟效应，回放模式复用已记录结果。',
                        ),
                        child: Container(
                          key: const ValueKey('mode_banner_badge'),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                          decoration: BoxDecoration(
                            color: palette.bgSubtle,
                            borderRadius: BorderRadius.circular(RuyiRadius.pill),
                            border: Border.all(color: palette.borderHairline),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              HugeIcon(
                                icon: modeIcon,
                                size: 12,
                                color: palette.textSecondary,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                modeLabel,
                                style: RuyiTextStyles.caption.copyWith(
                                  fontWeight: FontWeight.w500,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (kernelMissing)
                        _bannerChip(
                          palette,
                          RuyiIcons.warning,
                          context.l10n.kernelMissingTitle,
                          palette.error,
                        ),
                      if (!state.summaryStreamConnected)
                        _bannerChip(
                          palette,
                          RuyiIcons.swap,
                          tr(context, en: 'Reconnecting', zh: '重连中'),
                          palette.warning,
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: () => context
                    .read<WorkbenchBloc>()
                    .add(WorkbenchAuditVisibilityChanged(!state.showAuditCards)),
                borderRadius: BorderRadius.circular(RuyiRadius.pill),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: state.showAuditCards
                        ? palette.accent.withValues(alpha: 0.08)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(RuyiRadius.pill),
                  ),
                  child: Text(
                    state.showAuditCards
                        ? tr(context, en: 'Hide audit trail', zh: '隐藏审计轨迹')
                        : tr(context, en: 'Show audit trail', zh: '显示审计轨迹'),
                    style: RuyiTextStyles.caption.copyWith(
                      
                      fontWeight: state.showAuditCards ? FontWeight.w500 : FontWeight.w400,
                      color: state.showAuditCards ? palette.accent : palette.textMuted,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _bannerChip(RuyiPalette palette, List<List<dynamic>> icon, String label, Color color) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          HugeIcon(icon: icon, size: 11.5, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: RuyiTextStyles.caption.copyWith( color: color, fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback),
          ),
        ],
      ),
    );
  }
}

class _NewSessionRequest {
  const _NewSessionRequest({
    required this.workspaceRoot,
    required this.mode,
    this.model,
    this.preset,
    this.approval,
    this.thinking,
    this.initialPrompt,
    this.worktree = false,
  });

  final String workspaceRoot;
  final String mode;
  final String? model;
  final String? preset;
  final String? approval;
  final String? thinking;
  final String? initialPrompt;
  final bool worktree;
}

class _NewSessionDialog extends StatefulWidget {
  const _NewSessionDialog({
    required this.initialWorkspace,
    required this.initialPrompt,
    required this.initialMode,
    this.initialWorktree = false,
    required this.models,
    required this.activeModel,
    required this.thinkingLevel,
  });

  final String initialWorkspace;
  final String? initialPrompt;
  final String initialMode;
  final bool initialWorktree;
  final List<ModelEntity> models;
  final String activeModel;
  final String thinkingLevel;

  @override
  State<_NewSessionDialog> createState() => _NewSessionDialogState();
}

class _NewSessionDialogState extends State<_NewSessionDialog> {
  late final TextEditingController _workspaceCtrl;
  late final TextEditingController _promptCtrl;
  late String _mode;
  String _preset = 'build';
  String _approval = 'ask';
  String? _model;
  late String _thinking;
  late bool _worktree;
  bool _showMore = false;
  List<String> _recent = const <String>[];

  @override
  void initState() {
    super.initState();
    _workspaceCtrl = TextEditingController(text: widget.initialWorkspace);
    _promptCtrl = TextEditingController(text: widget.initialPrompt ?? '');
    _mode = const ['real', 'dry-run', 'replay'].contains(widget.initialMode)
        ? widget.initialMode
        : 'real';
    _worktree = widget.initialWorktree;
    _model = widget.models.any((m) => m.id == widget.activeModel)
        ? widget.activeModel
        : null;
    _thinking = widget.thinkingLevel;
    _showMore = (widget.initialPrompt?.trim().isNotEmpty ?? false) ||
        _mode != 'real';
    _loadRecent();
  }

  Future<void> _loadRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final items = prefs.getStringList('ruyi_recent_workspaces') ?? const <String>[];
      if (mounted && items.isNotEmpty) {
        setState(() => _recent = items.take(6).toList(growable: false));
      }
    } catch (_) {
      // Best-effort recent workspace load.
    }
  }

  Future<void> _rememberWorkspace(String path) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final items = prefs.getStringList('ruyi_recent_workspaces') ?? const <String>[];
      final next = [path, ...items.where((x) => x != path)].take(8).toList(growable: false);
      await prefs.setStringList('ruyi_recent_workspaces', next);
    } catch (_) {
      // Best-effort recent workspace persistence.
    }
  }

  @override
  void dispose() {
    _workspaceCtrl.dispose();
    _promptCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickWorkspace() async {
    final picked = await MacosBridge.pickDirectory(
      initialPath: _workspaceCtrl.text.trim(),
    );
    if (picked != null && picked.isNotEmpty && mounted) {
      setState(() => _workspaceCtrl.text = picked);
    }
  }

  void _submit() {
    final ws = _workspaceCtrl.text.trim();
    if (ws.isEmpty) {
      RuyiToast.show(
        context,
        tr(context, en: 'Workspace path is required', zh: '请填写工作区路径'),
        kind: RuyiToastKind.warning,
      );
      return;
    }
    _rememberWorkspace(ws);
    final prompt = _promptCtrl.text.trim();
    Navigator.of(context).pop(_NewSessionRequest(
      workspaceRoot: ws,
      mode: _mode,
      model: _model,
      preset: _preset,
      approval: _approval,
      thinking: _thinking,
      initialPrompt: prompt.isEmpty ? null : prompt,
      worktree: _worktree,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final selectedModel =
        _model ?? (widget.models.isNotEmpty ? widget.models.first.id : null);
    final currentWs = _workspaceCtrl.text.trim();
    final otherRecent = _recent.where((path) => path != currentWs).take(4).toList();
    return Dialog(
      elevation: 0,
      backgroundColor: palette.bgCanvas,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RuyiRadius.lg),
        side: BorderSide(color: palette.borderHairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RuyiDialogHeader(
              palette: palette,
              title: tr(context, en: 'New session', zh: '新建会话'),
              onClose: () => Navigator.of(context).pop(),
            ),
            Divider(height: 1, color: palette.borderHairline),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _workspaceCtrl,
                      textInputAction: TextInputAction.go,
                      onSubmitted: (_) => _submit(),
                      style: RuyiTextStyles.label.copyWith(color: palette.textPrimary),
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: tr(context, en: 'Workspace', zh: '工作区'),
                        hintText: '/path/to/project',
                        suffixIcon: IconButton(
                          tooltip: l10n.openWorkspace,
                          icon: HugeIcon(
                            icon: RuyiIcons.folderOpen,
                            size: 16,
                            color: palette.textSecondary,
                          ),
                          onPressed: _pickWorkspace,
                        ),
                      ),
                    ),
                    if (otherRecent.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final path in otherRecent)
                            Tooltip(
                              message: path,
                              waitDuration: const Duration(milliseconds: 450),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(RuyiRadius.sm),
                                onTap: () => setState(() => _workspaceCtrl.text = path),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: palette.bgSubtle,
                                    borderRadius: BorderRadius.circular(RuyiRadius.sm),
                                    border: Border.all(color: palette.borderHairline),
                                  ),
                                  child: Text(
                                    p.basename(path).isEmpty ? path : p.basename(path),
                                    style: RuyiTextStyles.caption.copyWith(
                                      color: palette.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 16),
                    RuyiSettingsCard(
                      palette: palette,
                      children: [
                        RuyiSettingsRow(
                          palette: palette,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          title: tr(context, en: 'Worktree isolation', zh: 'Worktree 隔离'),
                          subtitle: tr(
                            context,
                            en: 'Separate git branch & directory',
                            zh: '独立 Git 分支与目录',
                          ),
                          onTap: () => setState(() => _worktree = !_worktree),
                          trailing: Switch(
                            value: _worktree,
                            onChanged: (v) => setState(() => _worktree = v),
                          ),
                        ),
                        RuyiSettingsRow(
                          palette: palette,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          title: tr(context, en: 'Preset', zh: '预设'),
                          trailing: RuyiCompactSegments<String>(
                            palette: palette,
                            value: _preset,
                            items: [
                              ('build', null, tr(context, en: 'Build', zh: '构建')),
                              ('plan', null, tr(context, en: 'Plan', zh: '规划')),
                            ],
                            onChanged: (v) => setState(() => _preset = v),
                          ),
                        ),
                        RuyiSettingsRow(
                          palette: palette,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          title: tr(context, en: 'Approval', zh: '审批策略'),
                          subtitle: _approval == 'never'
                              ? tr(
                                  context,
                                  en: 'Approval-required actions are rejected without prompting.',
                                  zh: '需审批的操作会直接拒绝，不弹窗。',
                                )
                              : tr(
                                  context,
                                  en: 'Sensitive actions ask for confirmation.',
                                  zh: '敏感操作前会弹窗请求确认。',
                                ),
                          trailing: RuyiCompactSegments<String>(
                            palette: palette,
                            value: _approval,
                            items: [
                              ('ask', null, tr(context, en: 'Ask', zh: '询问')),
                              ('never', null, tr(context, en: 'Deny', zh: '不询问')),
                            ],
                            onChanged: (v) => setState(() => _approval = v),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    InkWell(
                      borderRadius: BorderRadius.circular(RuyiRadius.sm),
                      onTap: () => setState(() => _showMore = !_showMore),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                        child: Row(
                          children: [
                            HugeIcon(
                              icon: _showMore
                                  ? RuyiIcons.chevronDown
                                  : RuyiIcons.chevronRight,
                              size: 14,
                              color: palette.textMuted,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              tr(context, en: 'More options', zh: '更多选项'),
                              style: RuyiTextStyles.caption.copyWith(
                                fontWeight: FontWeight.w500,
                                color: palette.textSecondary,
                              ),
                            ),
                            if (!_showMore && selectedModel != null) ...[
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  selectedModel,
                                  textAlign: TextAlign.right,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.monoStyle.copyWith(
                                    color: palette.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (_showMore) ...[
                      const SizedBox(height: 8),
                      RuyiSettingsCard(
                        palette: palette,
                        children: [
                          RuyiSettingsRow(
                            palette: palette,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            title: tr(context, en: 'Execution mode', zh: '执行模式'),
                            subtitle: switch (_mode) {
                              'dry-run' => tr(context, en: 'Simulate without modifying files', zh: '仅预演，不改动工作区'),
                              'replay' => tr(context, en: 'Replay recorded fixtures', zh: '回放已记录结果'),
                              _ => null,
                            },
                            trailing: RuyiCompactSegments<String>(
                              palette: palette,
                              value: _mode,
                              items: [
                                ('real', null, l10n.modeReal),
                                ('dry-run', null, l10n.modeDryRun),
                                ('replay', null, l10n.modeReplay),
                              ],
                              onChanged: (v) => setState(() => _mode = v),
                            ),
                          ),
                          if (widget.models.isNotEmpty)
                            RuyiSettingsRow(
                              palette: palette,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              title: tr(context, en: 'Model', zh: '模型'),
                              trailing: SizedBox(
                                width: 220,
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    key: ValueKey('model-$selectedModel'),
                                    value: selectedModel,
                                    isExpanded: true,
                                    isDense: true,
                                    dropdownColor: palette.bgCanvas,
                                    items: [
                                      for (final m in widget.models)
                                        DropdownMenuItem(
                                          value: m.id,
                                          child: Text(
                                            m.id,
                                            overflow: TextOverflow.ellipsis,
                                            style: context.monoStyle.copyWith(
                                              color: palette.textPrimary,
                                            ),
                                          ),
                                        ),
                                    ],
                                    onChanged: (v) => setState(() => _model = v),
                                  ),
                                ),
                              ),
                            ),
                          RuyiSettingsRow(
                            palette: palette,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            title: tr(context, en: 'Reasoning', zh: '推理强度'),
                            trailing: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                key: ValueKey('thinking-$_thinking'),
                                value: _thinking,
                                isDense: true,
                                dropdownColor: palette.bgCanvas,
                                items: [
                                  for (final lvl in const ['auto', 'off', 'low', 'medium', 'high', 'max'])
                                    DropdownMenuItem(
                                      value: lvl,
                                      child: Text(
                                        lvl,
                                        style: RuyiTextStyles.label.copyWith(
                                          color: palette.textPrimary,
                                        ),
                                      ),
                                    ),
                                ],
                                onChanged: (v) {
                                  if (v != null) setState(() => _thinking = v);
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _promptCtrl,
                        minLines: 2,
                        maxLines: 3,
                        style: RuyiTextStyles.body.copyWith(color: palette.textPrimary),
                        decoration: InputDecoration(
                          isDense: true,
                          labelText: tr(context, en: 'Initial prompt (optional)', zh: '初始提示词（可选）'),
                          hintText: tr(
                            context,
                            en: 'Describe the task, or start with /skill-name…',
                            zh: '描述任务，或以 /技能名 开头…',
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: palette.borderHairline),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l10n.cancel),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _submit,
                    child: Text(l10n.createSession),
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

class _PaletteEntry {
  const _PaletteEntry({
    required this.section,
    required this.label,
    required this.hint,
    required this.icon,
    required this.run,
    this.accentSoftMatch = false,
  });

  final String section;
  final String label;
  final String hint;
  final List<List<dynamic>> icon;
  final FutureOr<void> Function() run;
  final bool accentSoftMatch;
}

String _formatPaletteTime(int updatedAt) {
  if (updatedAt <= 0) return '';
  final millis = updatedAt < 100000000000 ? updatedAt * 1000 : updatedAt;
  final dt = DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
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
    required this.onNewSession,
    required this.onExportMarkdown,
    required this.onInsertPrompt,
  });

  final WorkbenchBloc wbBloc;
  final HostBloc hostBloc;
  final VoidCallback onToggleSidebar;
  final ValueChanged<InspectorTabKind> onOpenInspectorTab;
  final VoidCallback onOpenAuth;
  final VoidCallback onOpenHost;
  final VoidCallback onOpenSettings;
  final Future<void> Function({String? initialPrompt, String? initialMode}) onNewSession;
  final Future<void> Function() onExportMarkdown;
  final ValueChanged<String> onInsertPrompt;

  @override
  State<_CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends State<_CommandPaletteDialog> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();
  final Map<int, GlobalKey> _rowKeys = <int, GlobalKey>{};
  String _query = '';
  int _active = 0;
  List<WorkspaceFileEntity> _files = const <WorkspaceFileEntity>[];
  Timer? _fileTimer;
  int _fileSeq = 0;
  List<SessionSearchHitEntity> _messageHits = const <SessionSearchHitEntity>[];
  Timer? _messageTimer;
  int _messageSeq = 0;
  String _messageFilter = 'all';
  bool _messageHasMore = false;
  int _messageNextOffset = 0;
  bool _messageLoadingMore = false;

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _fileTimer?.cancel();
    _messageTimer?.cancel();
    _scroll.dispose();
    _focus.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _rowKeys.clear();
    _fileTimer?.cancel();
    _messageTimer?.cancel();
    _fileSeq++;
    _messageSeq++;
    setState(() {
      _query = value;
      _active = 0;
      _files = const <WorkspaceFileEntity>[];
      _messageHits = const <SessionSearchHitEntity>[];
      _messageHasMore = false;
      _messageNextOffset = 0;
      _messageLoadingMore = false;
    });
    final q = value.trim();
    if (q.isEmpty || !sl.isRegistered<WorkbenchRepository>()) {
      return;
    }
    final repo = sl<WorkbenchRepository>();
    _fileTimer = Timer(const Duration(milliseconds: 120), () async {
      final seq = ++_fileSeq;
      try {
        final root = widget.wbBloc.state
            .activeWorkspaceRoot(widget.hostBloc.state.workspaceRoot);
        final res = await repo.listWorkspaceFiles(
          root: root.isEmpty ? null : root,
          query: q,
          limit: 8,
        );
        if (!mounted || seq != _fileSeq) return;
        setState(() => _files = res);
      } catch (e) {
        debugPrint('workspace file search failed: $e');
      }
    });
    if (q.length >= 2) {
      _scheduleMessageSearch(q, repo);
    }
  }

  void _scheduleMessageSearch(String q, WorkbenchRepository repo) {
    _messageTimer?.cancel();
    _messageTimer = Timer(const Duration(milliseconds: 120), () async {
      final seq = ++_messageSeq;
      try {
        final page = await repo.searchSessionMessagesPage(
          q,
          limit: 20,
          offset: 0,
          type: _messageFilter == 'all' ? null : _messageFilter,
        );
        if (!mounted || seq != _messageSeq) return;
        setState(() {
          _messageHits = page.hits;
          _messageHasMore = page.hasMore;
          _messageNextOffset = page.nextOffset;
          _messageLoadingMore = false;
        });
      } catch (_) {
        if (!mounted || seq != _messageSeq) return;
        setState(() {
          _messageHits = const <SessionSearchHitEntity>[];
          _messageHasMore = false;
          _messageNextOffset = 0;
          _messageLoadingMore = false;
        });
      }
    });
  }

  void _setMessageFilter(String filter) {
    if (_messageFilter == filter) return;
    _messageTimer?.cancel();
    _messageSeq++;
    _rowKeys.clear();
    setState(() {
      _messageFilter = filter;
      _active = 0;
      _messageHits = const <SessionSearchHitEntity>[];
      _messageHasMore = false;
      _messageNextOffset = 0;
      _messageLoadingMore = false;
    });
    final q = _query.trim();
    if (q.length >= 2 && sl.isRegistered<WorkbenchRepository>()) {
      _scheduleMessageSearch(q, sl<WorkbenchRepository>());
    }
  }

  Future<void> _loadMoreMessages() async {
    if (_messageLoadingMore || !_messageHasMore) return;
    final q = _query.trim();
    if (q.length < 2 || !sl.isRegistered<WorkbenchRepository>()) return;
    final seq = _messageSeq;
    setState(() => _messageLoadingMore = true);
    try {
      final page = await sl<WorkbenchRepository>().searchSessionMessagesPage(
            q,
            limit: 20,
            offset: _messageNextOffset,
            type: _messageFilter == 'all' ? null : _messageFilter,
          );
      if (!mounted || seq != _messageSeq) return;
      setState(() {
        final seen = <String>{
          for (final hit in _messageHits) '${hit.sessionId}\u0000${hit.seq}',
        };
        final merged = <SessionSearchHitEntity>[..._messageHits];
        for (final hit in page.hits) {
          if (seen.add('${hit.sessionId}\u0000${hit.seq}')) {
            merged.add(hit);
          }
        }
        _messageHits = merged;
        _messageHasMore = page.hasMore;
        _messageNextOffset = page.nextOffset;
        _messageLoadingMore = false;
      });
    } catch (_) {
      if (!mounted || seq != _messageSeq) return;
      setState(() => _messageLoadingMore = false);
    }
  }

  List<List<dynamic>> _messageHitIcon(String type) {
    switch (type) {
      case 'tool/result':
        return RuyiIcons.tool;
      case 'assistant/message':
        return RuyiIcons.sparkles;
      case 'user/message':
        return RuyiIcons.chat;
      default:
        return RuyiIcons.note;
    }
  }

  List<_PaletteEntry> _buildEntries(WorkbenchState wbState) {
    final l10n = context.l10n;
    final ws = widget.hostBloc.state.workspaceRoot;
    final activeRoot = wbState.activeWorkspaceRoot(ws);
    final wsName = p.basename(activeRoot).isEmpty ? activeRoot : p.basename(activeRoot);
    final entries = <_PaletteEntry>[
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.newRealSession,
        hint: '⌘N',
        icon: RuyiIcons.add,
        run: () => widget.onNewSession(),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.newDryRunSession,
        hint: '/dry-run',
        icon: RuyiIcons.test,
        run: () => widget.wbBloc.add(
          WorkbenchCreateSessionRequested(workspaceRoot: ws, mode: 'dry-run'),
        ),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: tr(context, en: 'New replay session', zh: '新建回放会话'),
        hint: '/replay',
        icon: RuyiIcons.retry,
        run: () => widget.wbBloc.add(
          WorkbenchCreateSessionRequested(workspaceRoot: ws, mode: 'replay'),
        ),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.openWorkspace,
        hint: '⌘O',
        icon: RuyiIcons.folderAdd,
        run: () async {
          final picked = await MacosBridge.pickDirectory(initialPath: ws);
          if (picked != null && picked.isNotEmpty) {
            widget.hostBloc.add(HostWorkspacePicked(picked));
          }
        },
      ),
      if (wbState.activeSessionId != null)
        _PaletteEntry(
          section: tr(context, en: 'Actions', zh: '操作'),
          label: l10n.compactContext,
          hint: '/compact',
          icon: RuyiIcons.collapseAlt,
          run: () => widget.wbBloc.add(const WorkbenchCompactRequested()),
        ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.openOverviewCmd,
        hint: '⌘1',
        icon: RuyiIcons.overview,
        run: () => widget.onOpenInspectorTab(InspectorTabKind.overview),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.openDiffCmd,
        hint: '⌘2',
        icon: RuyiIcons.fileDiff,
        run: () => widget.onOpenInspectorTab(InspectorTabKind.review),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.openJobsCmd,
        hint: '⌘3',
        icon: RuyiIcons.terminal,
        run: () => widget.onOpenInspectorTab(InspectorTabKind.terminal),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: tr(context, en: 'Open Files', zh: '打开文件'),
        hint: '⌘4',
        icon: RuyiIcons.file,
        run: () => widget.onOpenInspectorTab(InspectorTabKind.files),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: tr(context, en: 'Open Browser', zh: '打开浏览器'),
        hint: '⌘5',
        icon: RuyiIcons.browser,
        run: () => widget.onOpenInspectorTab(InspectorTabKind.browser),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.toggleSidebar,
        hint: '⌘\\',
        icon: RuyiIcons.sidebar,
        run: widget.onToggleSidebar,
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: tr(
          context,
          en: wbState.showAuditCards ? 'Hide audit trail' : 'Show audit trail',
          zh: wbState.showAuditCards ? '隐藏审计轨迹' : '显示审计轨迹',
        ),
        hint: '',
        icon: RuyiIcons.policy,
        run: () => widget.wbBloc
            .add(WorkbenchAuditVisibilityChanged(!wbState.showAuditCards)),
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.providerKeysMenu,
        hint: '⇧⌘K',
        icon: RuyiIcons.apiKey,
        run: widget.onOpenAuth,
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.preferencesMenu,
        hint: '⌘,',
        icon: RuyiIcons.filters,
        run: widget.onOpenSettings,
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.checkForUpdatesCmd,
        hint: l10n.updatesSection,
        icon: RuyiIcons.update,
        run: () {
          if (sl.isRegistered<UpdateCubit>()) {
            sl<UpdateCubit>().checkForUpdates();
          }
          widget.onOpenSettings();
        },
      ),
      _PaletteEntry(
        section: tr(context, en: 'Actions', zh: '操作'),
        label: l10n.hostConnection,
        hint: '${l10n.localLabel} / ${l10n.remoteLabel}',
        icon: RuyiIcons.host,
        run: widget.onOpenHost,
      ),
      if (wbState.activeSessionId != null)
        _PaletteEntry(
          section: tr(context, en: 'Actions', zh: '操作'),
          label: tr(context, en: 'Export session as Markdown report', zh: '导出会话为 Markdown 报告'),
          hint: '.md',
          icon: RuyiIcons.note,
          run: widget.onExportMarkdown,
        ),
      for (final s in wbState.sessions)
        _PaletteEntry(
          section: tr(context, en: 'Sessions', zh: '会话'),
          label: s.title.isNotEmpty
              ? s.title
              : tr(context, en: 'Untitled session', zh: '未命名会话'),
          hint: [
            if (wsName.isNotEmpty) wsName,
            if (_formatPaletteTime(s.updatedAt).isNotEmpty)
              _formatPaletteTime(s.updatedAt),
          ].join(' · '),
          icon: RuyiIcons.chat,
          run: () => widget.wbBloc.add(WorkbenchSelectSessionRequested(s.sessionId)),
        ),
      for (final sk in wbState.skills)
        if (sk.enabled)
          _PaletteEntry(
            section: tr(context, en: 'Skills', zh: '技能'),
            label: '/${sk.name}',
            hint: sk.description.isNotEmpty ? sk.description : sk.source,
            icon: RuyiIcons.sparkles,
            run: () => widget.onInsertPrompt('/${sk.name} '),
          ),
    ];
    final q = _query.trim().toLowerCase();
    final matched = q.isEmpty
        ? entries
        : entries
            .where((e) =>
                e.label.toLowerCase().contains(q) ||
                e.hint.toLowerCase().contains(q) ||
                e.section.toLowerCase().contains(q))
            .toList(growable: false);
    return <_PaletteEntry>[
      ...matched,
      for (final f in _files)
        _PaletteEntry(
          section: tr(context, en: 'Files', zh: '文件'),
          label: f.path,
          hint: p.extension(f.path).replaceFirst('.', ''),
          icon: RuyiIcons.file,
          run: () => widget.onInsertPrompt('@${f.path} '),
        ),
      for (final m in _messageHits)
        _PaletteEntry(
          section: tr(context, en: 'Messages', zh: '消息命中'),
          label: _messagePreviewLabel(context, m),
          hint: m.sessionTitle.isNotEmpty &&
                  m.sessionTitle != _messagePreviewLabel(context, m)
              ? m.sessionTitle
              : '',
          icon: _messageHitIcon(m.type),
          accentSoftMatch: true,
          run: () => widget.wbBloc.add(
            WorkbenchSelectSessionRequested(
              m.sessionId,
              focusSeq: m.seq >= 0 ? m.seq : null,
            ),
          ),
        ),
    ];
  }

  String _messagePreviewLabel(BuildContext context, SessionSearchHitEntity hit) {
    final preview = stripMarkdownForPreview(hit.snippet);
    if (preview.isNotEmpty) return preview;
    if (hit.sessionTitle.isNotEmpty) return hit.sessionTitle;
    return tr(context, en: 'Message result', zh: '消息命中');
  }

  KeyEventResult _handleKey(WorkbenchState wbState, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final entries = _buildEntries(wbState);
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && entries.isNotEmpty) {
      setState(() => _active = (_active + 1) % entries.length);
      _scrollActiveIntoView();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && entries.isNotEmpty) {
      setState(() => _active = (_active - 1 + entries.length) % entries.length);
      _scrollActiveIntoView();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter && entries.isNotEmpty) {
      _run(entries[_active.clamp(0, entries.length - 1)]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _run(_PaletteEntry entry) {
    Navigator.of(context).pop();
    entry.run();
  }

  List<InlineSpan> _highlightLabel(
    String text,
    TextStyle style,
    Color highlightColor, {
    Color? highlightBackground,
  }) {
    final q = _query.trim();
    if (q.isEmpty) return [TextSpan(text: text, style: style)];
    final lowerText = text.toLowerCase();
    final lowerQuery = q.toLowerCase();
    final spans = <InlineSpan>[];
    var start = 0;
    while (true) {
      final idx = lowerText.indexOf(lowerQuery, start);
      if (idx < 0) {
        if (start < text.length) {
          spans.add(TextSpan(text: text.substring(start), style: style));
        }
        break;
      }
      if (idx > start) {
        spans.add(TextSpan(text: text.substring(start, idx), style: style));
      }
      spans.add(TextSpan(
        text: text.substring(idx, idx + q.length),
        style: style.copyWith(
          color: highlightColor,
          backgroundColor: highlightBackground,
          fontWeight: FontWeight.w700,
        ),
      ));
      start = idx + q.length;
    }
    return spans;
  }

  void _scrollActiveIntoView() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _rowKeys[_active]?.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.5,
        duration: RuyiMotion.effective(ctx, RuyiMotion.micro),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final wbState = widget.wbBloc.state;
    final entries = _buildEntries(wbState);

    final rows = <Widget>[];
    String? lastSection;
    for (var i = 0; i < entries.length; i++) {
      final item = entries[i];
      if (item.section != lastSection) {
        lastSection = item.section;
        rows.add(Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Text(
            item.section.toUpperCase(),
            style: RuyiTextStyles.micro.copyWith(
              
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: palette.textMuted,
            ),
          ),
        ));
      }
      final selected = i == _active;
      rows.add(KeyedSubtree(
        key: _rowKeys.putIfAbsent(i, () => GlobalKey()),
        child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Material(
          color: selected ? palette.bgSubtle : Colors.transparent,
          borderRadius: BorderRadius.circular(RuyiRadius.md),
          child: InkWell(
            onTap: () => _run(item),
            onHover: (_) => setState(() => _active = i),
            borderRadius: BorderRadius.circular(RuyiRadius.md),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7.5),
              child: Row(
                children: [
                  HugeIcon(
                    icon: item.icon,
                    size: 16,
                    color: selected ? palette.accent : palette.textSecondary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: _highlightLabel(
                          item.label,
                          RuyiTextStyles.body.copyWith(
                            color: palette.textPrimary,
                            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                          ),
                          palette.accent,
                          highlightBackground:
                              item.accentSoftMatch ? palette.accentSoft : null,
                        ),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (item.hint.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 180),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: selected
                              ? palette.bgCanvas.withValues(alpha: 0.75)
                              : palette.bgSubtle.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(RuyiRadius.sm),
                          border: Border.all(
                            color: palette.borderHairline.withValues(alpha: 0.8),
                          ),
                        ),
                        child: Text(
                          item.hint,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.micro.copyWith(
                            
                            fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                            color: palette.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        ),
      ));
    }

    return Dialog(
      backgroundColor: palette.bgCanvas,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RuyiRadius.lg),
        side: BorderSide(color: palette.borderHairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Container(
        width: 580,
        height: 460,
        decoration: BoxDecoration(
          color: palette.bgCanvas,
          boxShadow: context.tokens.elevationHigh,
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Focus(
                onKeyEvent: (_, event) => _handleKey(wbState, event),
                child: TextField(
                  controller: _ctrl,
                  focusNode: _focus,
                  autofocus: true,
                  onChanged: _onQueryChanged,
                  style: RuyiTextStyles.body.copyWith( color: palette.textPrimary),
                  decoration: InputDecoration(
                    hintText: l10n.commandPaletteHint,
                    prefixIcon: Padding(
                      padding: const EdgeInsets.all(8),
                      child: HugeIcon(
                        icon: RuyiIcons.search,
                        size: 16,
                        color: palette.textMuted,
                      ),
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    isDense: true,
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            if (_query.trim().length >= 2)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                decoration: BoxDecoration(
                  color: palette.bgSubtle.withValues(alpha: 0.45),
                  border: Border(
                    bottom: BorderSide(color: palette.borderHairline),
                  ),
                ),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    _PaletteFilterChip(
                      label: tr(context, en: 'All', zh: '全部'),
                      selected: _messageFilter == 'all',
                      onTap: () => _setMessageFilter('all'),
                    ),
                    _PaletteFilterChip(
                      label: tr(context, en: 'User', zh: '用户'),
                      selected: _messageFilter == 'user',
                      onTap: () => _setMessageFilter('user'),
                    ),
                    _PaletteFilterChip(
                      label: tr(context, en: 'Assistant', zh: '助手'),
                      selected: _messageFilter == 'assistant',
                      onTap: () => _setMessageFilter('assistant'),
                    ),
                    _PaletteFilterChip(
                      label: tr(context, en: 'Tools', zh: '工具'),
                      selected: _messageFilter == 'tool',
                      onTap: () => _setMessageFilter('tool'),
                    ),
                    _PaletteFilterChip(
                      label: tr(context, en: 'Titles', zh: '标题'),
                      selected: _messageFilter == 'title',
                      onTap: () => _setMessageFilter('title'),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: rows.isEmpty
                  ? Center(
                      child: Text(
                        tr(context, en: 'No matching commands', zh: '没有匹配的命令'),
                        style: RuyiTextStyles.bodySmall.copyWith( color: palette.textMuted),
                      ),
                    )
                  : ListView(
                      controller: _scroll,
                      padding: const EdgeInsets.only(top: 4, bottom: 8),
                      children: rows,
                    ),
            ),
            if (_query.trim().length >= 2 &&
                (_messageHasMore || _messageLoadingMore)) ...[
              const Divider(height: 1),
              SizedBox(
                height: 38,
                child: TextButton.icon(
                  key: const ValueKey('load-more-message-hits'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: _messageLoadingMore ? null : _loadMoreMessages,
                  icon: _messageLoadingMore
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.6),
                        )
                      : HugeIcon(
                          icon: RuyiIcons.chevronDown,
                          size: 14,
                          color: palette.textSecondary,
                        ),
                  label: Text(
                    _messageLoadingMore
                        ? tr(context, en: 'Loading messages…', zh: '正在加载消息…')
                        : tr(context, en: 'Load more messages', zh: '加载更多消息'),
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ),
            ],
            const Divider(height: 1),
            Container(
              key: const ValueKey('command_palette_footer'),
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: palette.bgSidebar),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr(
                        context,
                        en: '↑↓ Select · ⏎ Open · esc Close',
                        zh: '↑↓ 选择 · ⏎ 打开 · esc 关闭',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.caption.copyWith(
                        color: palette.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    tr(
                      context,
                      en: '${entries.length} results',
                      zh: '${entries.length} 项结果',
                    ),
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textMuted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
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

class _PaletteFilterChip extends StatelessWidget {
  const _PaletteFilterChip({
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
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? palette.accent.withValues(alpha: 0.14)
            : palette.bgCanvas,
        borderRadius: BorderRadius.circular(RuyiRadius.sm),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(RuyiRadius.sm),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
              border: Border.all(
                color: selected
                    ? palette.accent.withValues(alpha: 0.55)
                    : palette.borderHairline,
              ),
            ),
            child: Text(
              label,
              style: RuyiTextStyles.micro.copyWith(
                color: selected ? palette.accent : palette.textSecondary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}


class _PanelResizeHandle extends StatefulWidget {
  const _PanelResizeHandle({
    required this.tooltip,
    required this.onDrag,
    this.onDragEnd,
    this.onDoubleTap,
  });

  final String tooltip;
  final ValueChanged<double> onDrag;
  final VoidCallback? onDragEnd;
  final VoidCallback? onDoubleTap;

  @override
  State<_PanelResizeHandle> createState() => _PanelResizeHandleState();
}

class _PanelResizeHandleState extends State<_PanelResizeHandle> {
  bool _hover = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final active = _hover || _dragging;
    return Semantics(
      label: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => setState(() => _dragging = true),
          onHorizontalDragUpdate: (details) => widget.onDrag(details.delta.dx),
          onHorizontalDragEnd: (_) {
            setState(() => _dragging = false);
            widget.onDragEnd?.call();
          },
          onDoubleTap: widget.onDoubleTap,
          child: Tooltip(
            message: widget.tooltip,
            waitDuration: const Duration(milliseconds: 600),
            child: SizedBox(
              width: 6,
              child: Center(
                child: AnimatedContainer(
                  duration: RuyiMotion.effective(context, RuyiMotion.instant),
                  width: active ? 2 : 1,
                  color: active ? palette.accent : Colors.transparent,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
