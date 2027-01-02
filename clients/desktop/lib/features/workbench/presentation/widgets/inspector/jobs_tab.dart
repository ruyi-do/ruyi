part of '../inspector_shell.dart';

class _JobsInspector extends StatefulWidget {
  const _JobsInspector();

  @override
  State<_JobsInspector> createState() => _JobsInspectorState();
}

class _JobsInspectorState extends State<_JobsInspector> {
  final TextEditingController _stdinCtrl = TextEditingController();
  final ScrollController _outputScroll = ScrollController();
  bool _appendNewline = true;
  bool _outputCopied = false;
  Timer? _copyTimer;
  int _lastOutputLength = -1;

  @override
  void dispose() {
    _copyTimer?.cancel();
    _stdinCtrl.dispose();
    _outputScroll.dispose();
    super.dispose();
  }

  void _copyOutput(String text) {
    Clipboard.setData(ClipboardData(text: text));
    RuyiToast.show(context, context.l10n.copied, kind: RuyiToastKind.success);
    setState(() => _outputCopied = true);
    _copyTimer?.cancel();
    _copyTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _outputCopied = false);
    });
  }

  void _sendCustom(String jobId) {
    final raw = _stdinCtrl.text;
    if (raw.isEmpty) return;
    _stdinCtrl.clear();
    context.read<WorkbenchBloc>().add(
          WorkbenchJobInputSent(
            jobId: jobId,
            data: _appendNewline ? '$raw\n' : raw,
          ),
        );
  }

  void _sendRaw(String jobId, String data) {
    context.read<WorkbenchBloc>().add(
          WorkbenchJobInputSent(jobId: jobId, data: data),
        );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (pState, nState) =>
          pState.session.jobs != nState.session.jobs ||
          pState.session.activeJobId != nState.session.activeJobId ||
          pState.session.activeJobOutput != nState.session.activeJobOutput,
      builder: (context, state) {
        final activeId = state.session.activeJobId;
        return Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(RuyiSpace.md),
                children: [
                  if (state.session.jobs.isEmpty)
                    InspectorEmptyState(
                      icon: RuyiIcons.cpu,
                      title: l10n.noBackgroundJobs,
                      description: context.l10n.jobsTabBackgroundJobsAndTheirOutput,
                    ),
                  for (final job in state.session.jobs)
                    Builder(
                      builder: (context) {
                        final isSelected = job.jobId == activeId;
                        final statusColor = job.status == 'running'
                            ? palette.warning
                            : (job.status == 'exited' ? palette.success : palette.textMuted);
                        final statusLabel = switch (job.status) {
                          'running' => context.l10n.jobsTabRunning,
                          'exited' => context.l10n.jobsTabExited,
                          'killed' => context.l10n.jobsTabKilled,
                          _ => job.status,
                        };
                        return AnimatedContainer(
                          key: ValueKey(job.jobId),
                          duration: RuyiMotion.effective(context, RuyiMotion.instant),
                          margin: const EdgeInsets.only(bottom: RuyiSpace.sm),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? palette.bgSubtle.withValues(alpha: 0.75)
                                : palette.bgSubtle.withValues(alpha: 0.35),
                            borderRadius: RuyiRadius.radiusMd,
                            border: Border.all(
                              color: isSelected
                                  ? palette.accent.withValues(alpha: 0.45)
                                  : palette.borderHairline.withValues(alpha: 0.8),
                            ),
                            boxShadow: isSelected ? context.tokens.elevationLow : null,
                          ),
                          child: Semantics(
                            button: true,
                            selected: isSelected,
                            child: InkWell(
                              borderRadius: RuyiRadius.radiusMd,
                              hoverColor: palette.bgHover.withValues(alpha: 0.45),
                              onTap: () => context
                                  .read<WorkbenchBloc>()
                                  .add(WorkbenchJobOutputRequested(job.jobId)),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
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
                                              color: statusColor,
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            job.jobId,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: RuyiTextStyles.mono.copyWith(
                                              fontWeight: FontWeight.w600,
                                              color: palette.textPrimary,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: statusColor.withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(RuyiRadius.pill),
                                            border: Border.all(
                                              color: statusColor.withValues(alpha: 0.28),
                                            ),
                                          ),
                                          child: Text(
                                            statusLabel,
                                            style: RuyiTextStyles.micro.copyWith(
                                              fontWeight: FontWeight.w600,
                                              color: statusColor,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 5),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            job.command,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: RuyiTextStyles.mono.copyWith(
                                              color: palette.textSecondary,
                                            ),
                                          ),
                                        ),
                                        TextButton(
                                          style: TextButton.styleFrom(
                                            minimumSize: Size.zero,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                          ),
                                          onPressed: () => context
                                              .read<WorkbenchBloc>()
                                              .add(WorkbenchJobOutputRequested(job.jobId)),
                                          child: Text(
                                            l10n.outputAction,
                                            style: RuyiTextStyles.caption.copyWith(
                                              color: palette.accent,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        if (job.status == 'running')
                                          TextButton(
                                            style: TextButton.styleFrom(
                                              minimumSize: Size.zero,
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              foregroundColor: palette.error,
                                            ),
                                            onPressed: () => context
                                                .read<WorkbenchBloc>()
                                                .add(WorkbenchJobKilled(job.jobId)),
                                            child: Text(
                                              l10n.killAction,
                                              style: RuyiTextStyles.caption.copyWith(
                                                color: palette.error,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  if (state.session.activeJobOutput != null) ...[
                    const SizedBox(height: RuyiSpace.xs),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${l10n.outputAction} (${activeId ?? ''})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RuyiTextStyles.caption.copyWith(
                              fontWeight: FontWeight.w600,
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: _outputCopied ? l10n.copied : l10n.copy,
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                          padding: EdgeInsets.zero,
                          icon: AnimatedSwitcher(
                            duration: RuyiMotion.effective(context, RuyiMotion.instant),
                            child: HugeIcon(
                              key: ValueKey(_outputCopied),
                              icon: _outputCopied ? RuyiIcons.check : RuyiIcons.copy,
                              size: 13.5,
                              color: _outputCopied
                                  ? palette.success
                                  : palette.textSecondary,
                            ),
                          ),
                          onPressed: () =>
                              _copyOutput(state.session.activeJobOutput!.content),
                        ),
                        if (activeId != null)
                          IconButton(
                            tooltip: l10n.refreshOutput,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                            padding: EdgeInsets.zero,
                            icon: HugeIcon(
                              icon: RuyiIcons.refresh,
                              size: 13.5,
                              color: palette.textSecondary,
                            ),
                            onPressed: () => context
                                .read<WorkbenchBloc>()
                                .add(WorkbenchJobOutputRequested(activeId)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Builder(builder: (context) {
                      final content = state.session.activeJobOutput!.content.isEmpty
                          ? l10n.emptyOutput
                          : state.session.activeJobOutput!.content;
                      if (content.length != _lastOutputLength) {
                        _lastOutputLength = content.length;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (_outputScroll.hasClients) {
                            _outputScroll.jumpTo(
                              _outputScroll.position.maxScrollExtent,
                            );
                          }
                        });
                      }
                      return Container(
                        constraints: const BoxConstraints(maxHeight: 280),
                        width: double.infinity,
                        padding: const EdgeInsets.all(RuyiSpace.sm),
                        decoration: BoxDecoration(
                          color: palette.bgCode,
                          border: Border.all(
                            color: palette.borderHairline.withValues(alpha: 0.9),
                          ),
                          borderRadius: RuyiRadius.radiusMd,
                        ),
                        child: SingleChildScrollView(
                          controller: _outputScroll,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SelectableText.rich(
                              AnsiParser.toTextSpan(
                                content,
                                baseStyle: RuyiTextStyles.mono.copyWith(
                                  color: palette.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
            if (activeId != null) ...[
              Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.75)),
              Container(
                color: palette.bgSidebar.withValues(alpha: 0.6),
                padding: const EdgeInsets.fromLTRB(
                  RuyiSpace.sm,
                  RuyiSpace.sm,
                  RuyiSpace.sm,
                  RuyiSpace.sm,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _TermKey(
                          label: 'Ctrl+C',
                          onTap: () => _sendRaw(activeId, '\x03'),
                        ),
                        _TermKey(
                          label: 'Tab',
                          onTap: () => _sendRaw(activeId, '\t'),
                        ),
                        _TermKey(
                          label: '↑',
                          onTap: () => _sendRaw(activeId, '\x1b[A'),
                        ),
                        _TermKey(
                          label: '↓',
                          onTap: () => _sendRaw(activeId, '\x1b[B'),
                        ),
                        _TermKey(
                          label: 'Esc',
                          onTap: () => _sendRaw(activeId, '\x1b'),
                        ),
                        _TermKey(
                          label: context.l10n.jobsTabNewline,
                          selected: _appendNewline,
                          onTap: () => setState(() => _appendNewline = !_appendNewline),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 30,
                            child: TextField(
                              controller: _stdinCtrl,
                              onSubmitted: (_) => _sendCustom(activeId),
                              style: RuyiTextStyles.mono.copyWith(color: palette.textPrimary),
                              decoration: InputDecoration(
                                hintText: l10n.sendStdinHint,
                                hintStyle: RuyiTextStyles.caption.copyWith(
                                  color: palette.textMuted,
                                ),
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 8,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 30),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            textStyle: RuyiTextStyles.caption.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: () => _sendCustom(activeId),
                          child: Text(l10n.sendAction),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _TermKey extends StatefulWidget {
  const _TermKey({
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  State<_TermKey> createState() => _TermKeyState();
}

class _TermKeyState extends State<_TermKey> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final bg = widget.selected
        ? palette.accentSoft
        : (_hovered ? palette.bgHover : palette.bgCanvas);
    final border = widget.selected
        ? palette.accent.withValues(alpha: 0.45)
        : palette.borderHairline;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: RuyiMotion.effective(context, RuyiMotion.instant),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: RuyiRadius.radiusXs,
            border: Border.all(color: border),
          ),
          child: Text(
            widget.label,
            style: RuyiTextStyles.mono.copyWith(
              color: widget.selected ? palette.accent : palette.textSecondary,
              fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}
