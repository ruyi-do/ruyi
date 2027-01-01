import 'dart:async';
import 'dart:convert';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm_plus/xterm_plus.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../domain/entities/workbench_entities.dart';
import '../../domain/repositories/workbench_repository.dart';
import '../bloc/workbench_bloc.dart';
import 'inspector_empty_state.dart';

class InspectorTerminalTab extends StatefulWidget {
  const InspectorTerminalTab({
    super.key,
    required this.jobsBuilder,
  });

  final WidgetBuilder jobsBuilder;

  @override
  State<InspectorTerminalTab> createState() => _InspectorTerminalTabState();
}

class _InspectorTerminalTabState extends State<InspectorTerminalTab> {
  int _mode = 0; // 0 = Shell (xterm), 1 = Jobs, 2 = Agents

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final jobsCount = context.select<WorkbenchBloc, int>((b) => b.state.session.jobs.length);
    final runningJobsCount = context.select<WorkbenchBloc, int>(
      (b) => b.state.session.jobs.where((j) => j.status == 'running').length,
    );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            RuyiSpace.md,
            RuyiSpace.sm,
            RuyiSpace.md,
            RuyiSpace.sm,
          ),
          child: Container(
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              color: palette.bgSubtle,
              borderRadius: RuyiRadius.radiusMd,
              border: Border.all(
                color: palette.borderHairline.withValues(alpha: 0.7),
              ),
            ),
            child: Row(
              children: [
                _SubTabButton(
                  icon: RuyiIcons.shell,
                  label: tr(context, en: 'Shell', zh: '终端'),
                  selected: _mode == 0,
                  onTap: () => setState(() => _mode = 0),
                ),
                const SizedBox(width: 2),
                _SubTabButton(
                  icon: RuyiIcons.cpu,
                  label: tr(context, en: 'Jobs', zh: '任务'),
                  badgeCount: jobsCount,
                  badgeActive: runningJobsCount > 0,
                  selected: _mode == 1,
                  onTap: () => setState(() => _mode = 1),
                ),
                const SizedBox(width: 2),
                _SubTabButton(
                  icon: RuyiIcons.sparkles,
                  label: tr(context, en: 'Agents', zh: '子代理'),
                  selected: _mode == 2,
                  onTap: () => setState(() => _mode = 2),
                ),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.7)),
        Expanded(
          child: IndexedStack(
            index: _mode.clamp(0, 2),
            children: [
              const _InteractiveShellPane(),
              widget.jobsBuilder(context),
              _mode == 2 ? const _SessionSubagentsPane() : const SizedBox.shrink(),
            ],
          ),
        ),
      ],
    );
  }
}

class _SessionSubagentsPane extends StatefulWidget {
  const _SessionSubagentsPane();

  @override
  State<_SessionSubagentsPane> createState() => _SessionSubagentsPaneState();
}

class _SessionSubagentsPaneState extends State<_SessionSubagentsPane> {
  String? _loadedSessionId;
  bool _loading = false;
  String? _error;
  List<SubagentRunEntity> _runs = const <SubagentRunEntity>[];

  Future<void> _load(String sessionId) async {
    if (sessionId.isEmpty || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
      _loadedSessionId = sessionId;
    });
    try {
      final list = await sl<WorkbenchRepository>().listSessionSubagents(sessionId);
      if (!mounted || _loadedSessionId != sessionId) return;
      setState(() {
        _runs = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || _loadedSessionId != sessionId) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final sessionId = context.select<WorkbenchBloc, String?>((b) => b.state.activeSessionId);
    if (sessionId == null || sessionId.isEmpty) {
      return InspectorEmptyState(
        icon: RuyiIcons.sparkles,
        title: tr(context, en: 'No active session', zh: '暂无活跃会话'),
        description: tr(
          context,
          en: 'Select a session to view subagent runs.',
          zh: '选择会话后可查看子代理运行记录。',
        ),
      );
    }
    if (_loadedSessionId != sessionId && !_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load(sessionId);
      });
    }
    if (_loading && _runs.isEmpty) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error != null && _runs.isEmpty) {
      return InspectorEmptyState(
        icon: RuyiIcons.warning,
        title: tr(context, en: 'Failed to load subagents', zh: '加载子代理失败'),
        description: _error!,
        actions: [
          OutlinedButton(
            onPressed: () => _load(sessionId),
            child: Text(tr(context, en: 'Retry', zh: '重试')),
          ),
        ],
      );
    }
    if (_runs.isEmpty) {
      return InspectorEmptyState(
        icon: RuyiIcons.sparkles,
        title: tr(context, en: 'No subagent runs yet', zh: '暂无子代理运行记录'),
        description: tr(
          context,
          en: 'Parallel and delegated subagent runs for this session will appear here.',
          zh: '本会话触发的并行或委派子代理运行状态会显示在这里。',
        ),
        actions: [
          OutlinedButton(
            onPressed: () => _load(sessionId),
            child: Text(tr(context, en: 'Refresh', zh: '刷新')),
          ),
        ],
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            RuyiSpace.md,
            RuyiSpace.sm,
            RuyiSpace.sm,
            RuyiSpace.xs,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  tr(
                    context,
                    en: '${_runs.length} ${_runs.length == 1 ? 'run' : 'runs'}',
                    zh: '共 ${_runs.length} 次运行',
                  ),
                  style: RuyiTextStyles.caption.copyWith(color: palette.textSecondary),
                ),
              ),
              IconButton(
                tooltip: tr(context, en: 'Refresh', zh: '刷新'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: RuyiIcons.refresh,
                  size: 13.5,
                  color: palette.textSecondary,
                ),
                onPressed: _loading ? null : () => _load(sessionId),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(
              RuyiSpace.md,
              RuyiSpace.xs,
              RuyiSpace.md,
              RuyiSpace.md,
            ),
            itemCount: _runs.length,
            separatorBuilder: (_, _) => const SizedBox(height: RuyiSpace.xs),
            itemBuilder: (context, index) {
              final run = _runs[index];
              final statusColor = switch (run.status) {
                'completed' => palette.success,
                'failed' => palette.error,
                _ => palette.accent,
              };
              final title = run.agent.isNotEmpty ? run.agent : run.id;
              final metaParts = <String>[
                if (run.mode.isNotEmpty) run.mode,
                if (run.steps > 0) '${run.steps} steps',
                if (run.durationMs > 0) '${(run.durationMs / 1000).toStringAsFixed(1)}s',
                if (run.merged) 'merged',
              ];
              return Container(
                key: ValueKey('subagent_run_${run.id}'),
                padding: const EdgeInsets.all(RuyiSpace.sm),
                decoration: BoxDecoration(
                  color: palette.bgSubtle.withValues(alpha: 0.45),
                  borderRadius: RuyiRadius.radiusMd,
                  border: Border.all(
                    color: palette.borderHairline.withValues(alpha: 0.8),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RuyiTextStyles.caption.copyWith(
                              fontWeight: FontWeight.w600,
                              color: palette.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(RuyiRadius.pill),
                          ),
                          child: Text(
                            run.status,
                            style: RuyiTextStyles.micro.copyWith(
                              fontWeight: FontWeight.w600,
                              color: statusColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (metaParts.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        metaParts.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.mono.copyWith(
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                    if (run.summary.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        run.summary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.caption.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _SubTabButton extends StatefulWidget {
  const _SubTabButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badgeCount = 0,
    this.badgeActive = false,
  });

  final List<List<dynamic>> icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int badgeCount;
  final bool badgeActive;

  @override
  State<_SubTabButton> createState() => _SubTabButtonState();
}

class _SubTabButtonState extends State<_SubTabButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final tokens = context.tokens;
    final bg = widget.selected
        ? palette.bgCanvas
        : (_hovered ? palette.bgHover.withValues(alpha: 0.55) : Colors.transparent);
    final fg = widget.selected ? palette.textPrimary : palette.textSecondary;

    return Expanded(
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: RuyiMotion.effective(context, RuyiMotion.micro),
            curve: RuyiMotion.curve,
            padding: const EdgeInsets.symmetric(horizontal: RuyiSpace.sm, vertical: 4),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: RuyiRadius.radiusSm,
              boxShadow: widget.selected ? tokens.elevationLow : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                HugeIcon(
                  icon: widget.icon,
                  size: 13,
                  color: widget.selected ? palette.accent : palette.textMuted,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.caption.copyWith(
                      fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ),
                if (widget.badgeCount > 0) ...[
                  const SizedBox(width: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(
                      color: widget.badgeActive
                          ? palette.accentSoft
                          : palette.bgHover.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(RuyiRadius.pill),
                    ),
                    child: Text(
                      '${widget.badgeCount}',
                      style: RuyiTextStyles.caption.copyWith(
                        fontWeight: FontWeight.w600,
                        color: widget.badgeActive ? palette.accent : palette.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InteractiveShellPane extends StatefulWidget {
  const _InteractiveShellPane();

  @override
  State<_InteractiveShellPane> createState() => _InteractiveShellPaneState();
}

class _InteractiveShellPaneState extends State<_InteractiveShellPane> {
  final Terminal _terminal = Terminal(maxLines: 10000);
  final TerminalController _controller = TerminalController();
  StreamSubscription<({String event, Map<String, dynamic> data})>? _streamSub;
  TerminalSessionEntity? _activeTerm;
  String? _connectedSessionId;
  int _connectGen = 0;
  bool _connecting = false;
  String? _error;
  Timer? _resizeDebounce;
  int _lastSentCols = 0;
  int _lastSentRows = 0;

  @override
  void initState() {
    super.initState();
    _terminal.onOutput = (data) {
      final sid = _connectedSessionId;
      final tid = _activeTerm?.terminalId;
      if (sid == null || tid == null || tid.isEmpty) return;
      unawaited(
        sl<WorkbenchRepository>()
            .sendTerminalInput(sid, tid, data)
            .catchError((_) {}),
      );
    };
    _terminal.onResize = (width, height, pixelWidth, pixelHeight) {
      if (width < 20 || height < 4) return;
      if (width == _lastSentCols && height == _lastSentRows) return;
      _resizeDebounce?.cancel();
      _resizeDebounce = Timer(const Duration(milliseconds: 120), () {
        if (!mounted) return;
        final sid = _connectedSessionId;
        final tid = _activeTerm?.terminalId;
        if (sid == null || tid == null || tid.isEmpty) return;
        if (width == _lastSentCols && height == _lastSentRows) return;
        _lastSentCols = width;
        _lastSentRows = height;
        unawaited(
          sl<WorkbenchRepository>()
              .resizeTerminal(sid, tid, cols: width, rows: height)
              .catchError((_) {}),
        );
      });
    };
  }

  @override
  void dispose() {
    _resizeDebounce?.cancel();
    _streamSub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _connect(
    String sessionId, {
    required String cwd,
    bool forceNew = false,
  }) async {
    final gen = ++_connectGen;
    final switchingSession = _connectedSessionId != sessionId;
    _streamSub?.cancel();
    _streamSub = null;
    setState(() {
      _connecting = true;
      _error = null;
      _connectedSessionId = sessionId;
      if (switchingSession || forceNew) {
        _activeTerm = null;
      }
    });
    if (switchingSession || forceNew) {
      _terminal.buffer.clear();
      _terminal.buffer.setCursor(0, 0);
    }
    try {
      final repo = sl<WorkbenchRepository>();
      final initCols = _terminal.viewWidth >= 20 ? _terminal.viewWidth : 44;
      final initRows = _terminal.viewHeight >= 4 ? _terminal.viewHeight : 24;
      _lastSentCols = initCols;
      _lastSentRows = initRows;
      final term = await repo.createOrReuseTerminal(
        sessionId,
        cwd: cwd.isEmpty ? null : cwd,
        cols: initCols,
        rows: initRows,
        forceNew: forceNew,
      );
      if (!mounted || gen != _connectGen) return;
      setState(() {
        _activeTerm = term;
        _connecting = false;
      });
      _streamSub = repo
          .subscribeTerminalStream(sessionId, term.terminalId)
          .listen(
            (frame) {
              if (!mounted || gen != _connectGen) return;
              if (frame.event == 'output') {
                final b64 = '${frame.data['dataBase64'] ?? ''}';
                if (b64.isNotEmpty) {
                  try {
                    final bytes = base64Decode(b64);
                    if (frame.data['replay'] == true) {
                      _terminal.buffer.clear();
                      _terminal.buffer.setCursor(0, 0);
                    }
                    _terminal.write(utf8.decode(bytes, allowMalformed: true));
                  } catch (err) {
                    if (mounted) {
                      setState(() => _error = 'Terminal decode error: $err');
                    }
                  }
                }
              } else if (frame.event == 'exit') {
                final code = (frame.data['exitCode'] as num?)?.toInt() ?? 0;
                _terminal.write('\r\n\x1b[90m[process exited with code $code]\x1b[0m\r\n');
                setState(() {
                  _activeTerm = TerminalSessionEntity(
                    terminalId: term.terminalId,
                    sessionId: term.sessionId,
                    shell: term.shell,
                    cwd: term.cwd,
                    cols: term.cols,
                    rows: term.rows,
                    running: false,
                    exitCode: code,
                    startedAt: term.startedAt,
                  );
                });
              }
            },
            onError: (Object err) {
              if (!mounted || gen != _connectGen) return;
              setState(() => _error = err.toString());
            },
          );
    } catch (e) {
      if (!mounted || gen != _connectGen) return;
      setState(() {
        _connecting = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _restartShell(String sessionId, String cwd) async {
    final prev = _activeTerm;
    if (prev != null && prev.running) {
      try {
        await sl<WorkbenchRepository>().killTerminal(sessionId, prev.terminalId);
      } catch (e) {
        if (mounted) setState(() => _error = '$e');
      }
    }
    if (!mounted) return;
    await _connect(sessionId, cwd: cwd, forceNew: true);
    if (!mounted) return;
    if (_error == null) {
      RuyiToast.show(
        context,
        tr(context, en: 'Started new shell session', zh: '已启动新的终端会话'),
        kind: RuyiToastKind.success,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final sessionId = context.select<WorkbenchBloc, String?>((b) => b.state.activeSessionId);
    final activeSession = context.select<WorkbenchBloc, SessionEntity?>((b) {
      final id = b.state.activeSessionId;
      if (id == null) return null;
      for (final s in b.state.sessions) {
        if (s.sessionId == id) return s;
      }
      return null;
    });
    final hostRoot = context.select<HostBloc, String>((b) => b.state.workspaceRoot);
    final cwd = activeSession != null && activeSession.workspaceRoots.isNotEmpty
        ? activeSession.workspaceRoots.first
        : hostRoot;

    if (sessionId == null) {
      return InspectorEmptyState(
        icon: RuyiIcons.shell,
        title: tr(context, en: 'No active session', zh: '暂无活动会话'),
        description: tr(
          context,
          en: 'Select a session to open an interactive shell.',
          zh: '请先选择会话以打开交互式终端。',
        ),
      );
    }

    if (_connectedSessionId != sessionId && !_connecting) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _connectedSessionId != sessionId) {
          _connect(sessionId, cwd: cwd);
        }
      });
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = isDark ? TerminalThemes.defaultTheme : _lightTerminalTheme(palette);
    final isRunning = _activeTerm?.running == true;
    final statusColor = isRunning
        ? palette.success
        : (_connecting ? palette.warning : palette.textMuted);

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(RuyiSpace.md, 4, RuyiSpace.sm, 4),
          color: palette.bgSidebar.withValues(alpha: 0.75),
          child: Row(
            children: [
              Container(
                width: 12,
                height: 12,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: statusColor.withValues(alpha: 0.16),
                ),
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: statusColor,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Tooltip(
                  message: _activeTerm?.cwd ?? cwd,
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          _activeTerm != null
                              ? '${_activeTerm!.shell.split('/').last} · ${_activeTerm!.cwd.split('/').last}'
                              : (_connecting
                                  ? tr(context, en: 'Connecting shell…', zh: '正在连接终端…')
                                  : tr(context, en: 'Shell', zh: '终端')),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.mono.copyWith(
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                      if (_activeTerm != null && !_activeTerm!.running) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: palette.bgSubtle,
                            borderRadius: RuyiRadius.radiusXs,
                          ),
                          child: Text(
                            tr(context, en: 'exited', zh: '已退出'),
                            style: RuyiTextStyles.caption.copyWith(
                              color: palette.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: tr(context, en: 'Clear terminal', zh: '清空终端'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: RuyiIcons.clear,
                  size: 13.5,
                  color: palette.textSecondary,
                ),
                onPressed: () {
                  _terminal.buffer.clear();
                  _terminal.buffer.setCursor(0, 0);
                },
              ),
              IconButton(
                tooltip: tr(context, en: 'New / restart shell', zh: '新建 / 重启终端'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: RuyiIcons.refresh,
                  size: 13.5,
                  color: palette.textSecondary,
                ),
                onPressed: () => unawaited(_restartShell(sessionId, cwd)),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.7)),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(RuyiSpace.sm, RuyiSpace.sm, RuyiSpace.sm, 0),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: RuyiSpace.sm, vertical: 6),
              decoration: BoxDecoration(
                color: palette.errorBg,
                borderRadius: RuyiRadius.radiusMd,
                border: Border.all(
                  color: palette.errorBorder.withValues(alpha: 0.65),
                ),
              ),
              child: Row(
                children: [
                  HugeIcon(
                    icon: RuyiIcons.warning,
                    size: 14,
                    color: palette.error,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _error!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.caption.copyWith(color: palette.error),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => _connect(sessionId, cwd: cwd, forceNew: true),
                    child: Text(
                      tr(context, en: 'Retry', zh: '重试'),
                      style: RuyiTextStyles.caption.copyWith(
                        fontWeight: FontWeight.w600,
                        color: palette.error,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: Container(
            color: theme.background,
            child: TerminalView(
              _terminal,
              controller: _controller,
              theme: theme,
              autofocus: true,
              padding: const EdgeInsets.all(6),
              textStyle: TerminalStyle(
                fontFamily: context.monoStyle.fontFamily ?? RuyiTextStyles.monoFamily,
                fontFamilyFallback: context.monoStyle.fontFamilyFallback ?? RuyiTextStyles.monoFallback,
                fontSize: (context.monoStyle.fontSize ?? 12.0).clamp(10.5, 16.0),
                height: 1.35,
              ),
            ),
          ),
        ),
      ],
    );
  }

  TerminalTheme _lightTerminalTheme(RuyiPalette palette) {
    return TerminalTheme(
      cursor: palette.accent,
      selection: palette.accent.withValues(alpha: 0.22),
      selectionCursor: palette.accent,
      foreground: palette.textPrimary,
      background: palette.bgCode,
      black: palette.textPrimary,
      red: palette.error,
      green: palette.success,
      yellow: palette.warning,
      blue: palette.blue,
      magenta: palette.accent,
      cyan: palette.diffHunkText,
      white: palette.textMuted,
      brightBlack: palette.textSecondary,
      brightRed: palette.diffRemovedText,
      brightGreen: palette.diffAddedText,
      brightYellow: palette.warning,
      brightBlue: palette.blue,
      brightMagenta: palette.accent,
      brightCyan: palette.diffHunkText,
      brightWhite: palette.textMuted,
      searchHitBackground: palette.warningBg,
      searchHitBackgroundCurrent: palette.warningBorder,
      searchHitForeground: palette.textPrimary,
    );
  }
}
