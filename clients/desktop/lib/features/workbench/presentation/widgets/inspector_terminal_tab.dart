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
  int _mode = 0; // 0 = Shell (xterm), 1 = Jobs

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final jobsCount = context.select<WorkbenchBloc, int>((b) => b.state.jobs.length);
    final runningJobsCount = context.select<WorkbenchBloc, int>(
      (b) => b.state.jobs.where((j) => j.status == 'running').length,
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
                  icon: HugeIcons.strokeRoundedCommandLine,
                  label: tr(context, en: 'Shell', zh: '终端'),
                  selected: _mode == 0,
                  onTap: () => setState(() => _mode = 0),
                ),
                const SizedBox(width: 2),
                _SubTabButton(
                  icon: HugeIcons.strokeRoundedCpu,
                  label: tr(context, en: 'Jobs', zh: '任务'),
                  badgeCount: jobsCount,
                  badgeActive: runningJobsCount > 0,
                  selected: _mode == 1,
                  onTap: () => setState(() => _mode = 1),
                ),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.7)),
        Expanded(
          child: IndexedStack(
            index: _mode.clamp(0, 1),
            children: [
              const _InteractiveShellPane(),
              widget.jobsBuilder(context),
            ],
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
            padding: const EdgeInsets.symmetric(horizontal: RuyiSpace.sm, vertical: 5),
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
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: widget.badgeActive
                          ? palette.accentSoft
                          : palette.bgHover.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(99),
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
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(RuyiSpace.xl),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 260),
            padding: const EdgeInsets.all(RuyiSpace.lg),
            decoration: BoxDecoration(
              color: palette.bgSubtle.withValues(alpha: 0.45),
              borderRadius: RuyiRadius.radiusLg,
              border: Border.all(
                color: palette.borderHairline.withValues(alpha: 0.8),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: palette.bgCanvas,
                    borderRadius: RuyiRadius.radiusMd,
                    border: Border.all(color: palette.borderHairline),
                  ),
                  alignment: Alignment.center,
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedCommandLine,
                    size: 18,
                    color: palette.textMuted,
                  ),
                ),
                const SizedBox(height: RuyiSpace.md),
                Text(
                  tr(context, en: 'No active session', zh: '暂无活动会话'),
                  style: RuyiTextStyles.sectionHeader.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: RuyiSpace.xs),
                Text(
                  tr(context, en: 'Select a session to open an interactive shell.', zh: '请先选择会话以打开交互式终端。'),
                  textAlign: TextAlign.center,
                  style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                ),
              ],
            ),
          ),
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
          padding: const EdgeInsets.fromLTRB(RuyiSpace.md, 5, RuyiSpace.sm, 5),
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
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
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
                  icon: HugeIcons.strokeRoundedEraser01,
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
                  icon: HugeIcons.strokeRoundedRefresh,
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
                    icon: HugeIcons.strokeRoundedAlert02,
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
              textStyle: const TerminalStyle(
                fontFamily: 'Menlo',
                fontSize: 11,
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
