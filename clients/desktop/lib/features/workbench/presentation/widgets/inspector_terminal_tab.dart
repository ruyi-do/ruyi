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
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: palette.bgSubtle,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                _SubTabButton(
                  label: tr(context, en: 'Shell', zh: '终端'),
                  selected: _mode == 0,
                  onTap: () => setState(() => _mode = 0),
                ),
                _SubTabButton(
                  label: jobsCount > 0
                      ? tr(context, en: 'Jobs ($jobsCount)', zh: '任务 ($jobsCount)')
                      : tr(context, en: 'Jobs', zh: '任务'),
                  selected: _mode == 1,
                  onTap: () => setState(() => _mode = 1),
                ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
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

class _SubTabButton extends StatelessWidget {
  const _SubTabButton({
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
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 4),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? palette.bgCanvas : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            boxShadow: selected ? context.tokens.elevationLow : null,
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: RuyiTextStyles.caption.copyWith(
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? palette.textPrimary : palette.textSecondary,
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
      final sid = _connectedSessionId;
      final tid = _activeTerm?.terminalId;
      if (sid == null || tid == null || tid.isEmpty) return;
      unawaited(
        sl<WorkbenchRepository>()
            .resizeTerminal(sid, tid, cols: width, rows: height)
            .catchError((_) {}),
      );
    };
  }

  @override
  void dispose() {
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
      final term = await repo.createOrReuseTerminal(
        sessionId,
        cwd: cwd.isEmpty ? null : cwd,
        cols: _terminal.viewWidth > 0 ? _terminal.viewWidth : 80,
        rows: _terminal.viewHeight > 0 ? _terminal.viewHeight : 24,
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
        child: Text(
          tr(context, en: 'Select a session to open a terminal', zh: '请先选择会话以打开终端'),
          style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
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

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
          color: palette.bgSidebar,
          child: Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _activeTerm?.running == true
                      ? palette.success
                      : (_connecting ? palette.warning : palette.textMuted),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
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
              IconButton(
                tooltip: tr(context, en: 'Clear terminal', zh: '清空终端'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedEraser01,
                  size: 13.5,
                  color: palette.textMuted,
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
                  color: palette.textMuted,
                ),
                onPressed: () => unawaited(_restartShell(sessionId, cwd)),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        if (_error != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            color: palette.warningBg,
            child: Row(
              children: [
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
                  ),
                  onPressed: () => _connect(sessionId, cwd: cwd, forceNew: true),
                  child: Text(tr(context, en: 'Retry', zh: '重试'), style: RuyiTextStyles.caption),
                ),
              ],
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
                fontSize: 12,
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
