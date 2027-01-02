part of 'timeline_pane.dart';

class _GoalBanner extends StatelessWidget {
  const _GoalBanner({required this.goal, this.pendingAction});

  final GoalEntity goal;
  final String? pendingAction;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final active = goal.active;
    final paused = active && goal.paused;
    final rounds = goal.maxRounds > 0
        ? '${goal.rounds}/${goal.maxRounds}'
        : '${goal.rounds}';
    final label = !active
        ? tr(context, en: 'Goal completed', zh: '目标已完成')
        : paused
            ? tr(context, en: 'Goal paused', zh: '目标已暂停')
            : tr(context, en: 'Goal in progress', zh: '目标进行中');
    final accent = !active
        ? palette.success
        : paused
            ? palette.warning
            : palette.accent;
    final background = !active
        ? palette.bgSidebar
        : paused
            ? palette.warningBg
            : palette.accentSoft;
    final busy = pendingAction != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: background,
        border: Border(
          bottom: BorderSide(color: palette.borderHairline),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: RuyiLayout.timelineMaxWidth,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: HugeIcon(
                  icon: !active
                      ? RuyiIcons.statusSuccess
                      : paused
                          ? RuyiIcons.pause
                          : RuyiIcons.speed,
                  size: 15,
                  color: accent,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          label,
                          style: RuyiTextStyles.caption.copyWith(
                            fontWeight: FontWeight.w600,
                            color: accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: palette.bgCanvas.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(RuyiRadius.xs),
                            border: Border.all(color: palette.borderHairline),
                          ),
                          child: Text(
                            tr(
                              context,
                              en: 'rounds $rounds',
                              zh: '续跑 $rounds 轮',
                            ),
                            style: RuyiTextStyles.micro.copyWith(
                              color: palette.textMuted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (goal.text.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Tooltip(
                        message: goal.text,
                        child: Text(
                          goal.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.label.copyWith(
                            height: 1.4,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (active) ...[
                const SizedBox(width: 8),
                if (paused)
                  _actionButton(
                    context,
                    key: const ValueKey('goal_resume_btn'),
                    icon: RuyiIcons.play,
                    label: pendingAction == 'resume'
                        ? tr(context, en: 'Resuming…', zh: '正在恢复…')
                        : tr(context, en: 'Resume goal', zh: '恢复目标'),
                    busy: busy,
                    color: palette.textSecondary,
                    onPressed: () => context
                        .read<WorkbenchBloc>()
                        .add(const WorkbenchGoalResumed()),
                  )
                else
                  _actionButton(
                    context,
                    key: const ValueKey('goal_pause_btn'),
                    icon: RuyiIcons.pause,
                    label: pendingAction == 'pause'
                        ? tr(context, en: 'Pausing…', zh: '正在暂停…')
                        : tr(context, en: 'Pause goal', zh: '暂停目标'),
                    busy: busy,
                    color: palette.textSecondary,
                    onPressed: () => context
                        .read<WorkbenchBloc>()
                        .add(const WorkbenchGoalPaused()),
                  ),
                const SizedBox(width: 4),
                _actionButton(
                  context,
                  key: const ValueKey('goal_stop_btn'),
                  icon: RuyiIcons.stop,
                  label: pendingAction == 'clear'
                      ? tr(context, en: 'Stopping…', zh: '正在停止…')
                      : tr(context, en: 'Stop goal', zh: '停止目标'),
                  busy: busy,
                  color: palette.textSecondary,
                  onPressed: () => context
                      .read<WorkbenchBloc>()
                      .add(const WorkbenchGoalCleared()),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _actionButton(
    BuildContext context, {
    required Key key,
    required List<List<dynamic>> icon,
    required String label,
    required bool busy,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return TextButton.icon(
      key: key,
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),
      onPressed: busy ? null : onPressed,
      icon: busy
          ? const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.6),
            )
          : HugeIcon(icon: icon, size: 13, color: color),
      label: Text(
        label,
        style: RuyiTextStyles.caption.copyWith(
          color: color,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _LoadEarlierEventsButton extends StatelessWidget {
  const _LoadEarlierEventsButton({required this.loading, required this.onLoad});

  final bool loading;
  final VoidCallback onLoad;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: TextButton.icon(
          key: const ValueKey('load-earlier-events'),
          onPressed: loading ? null : onLoad,
          icon: loading
              ? const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.6),
                )
              : HugeIcon(
                  icon: RuyiIcons.arrowUp,
                  size: 13,
                  color: palette.textSecondary,
                ),
          label: Text(
            loading
                ? tr(context, en: 'Loading earlier events…', zh: '正在加载更早消息…')
                : tr(context, en: 'Load earlier events', zh: '加载更早消息'),
            style: RuyiTextStyles.caption.copyWith(
              color: palette.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _AnchorProbe extends StatefulWidget {
  const _AnchorProbe({
    required this.anchorId,
    required this.registry,
    required this.child,
  });

  final String? anchorId;
  final Map<String, BuildContext> registry;
  final Widget child;

  @override
  State<_AnchorProbe> createState() => _AnchorProbeState();
}

class _AnchorProbeState extends State<_AnchorProbe> {
  String? _registered;

  @override
  void initState() {
    super.initState();
    _register();
  }

  @override
  void didUpdateWidget(covariant _AnchorProbe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_registered == widget.anchorId) return;
    if (_registered != null && widget.registry[_registered] == context) {
      widget.registry.remove(_registered);
    }
    _registered = null;
    _register();
  }

  void _register() {
    final id = widget.anchorId;
    if (id == null) return;
    widget.registry[id] = context;
    _registered = id;
  }

  @override
  void dispose() {
    if (_registered != null && widget.registry[_registered] == context) {
      widget.registry.remove(_registered);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

bool _isSeriesDividerCard(TimelineCard card) {
  if (card.kind != TimelineCardKind.system &&
      card.kind != TimelineCardKind.audit) {
    return false;
  }
  final raw = (card.body.isNotEmpty ? card.body : card.title).toLowerCase();
  return raw.contains('cache series reset') || raw.startsWith('cache series ');
}

enum _ToolApprovalKind { allowed, denied, pending, cancelled }

class _ToolApprovalBadge extends StatelessWidget {
  const _ToolApprovalBadge({required this.label, required this.kind});

  final String label;
  final _ToolApprovalKind kind;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (Color foreground, Color background, Color border) = switch (kind) {
      _ToolApprovalKind.allowed => (
          palette.diffAddedText,
          palette.bgDiffAdded,
          palette.success.withValues(alpha: 0.35),
        ),
      _ToolApprovalKind.denied => (
          palette.diffRemovedText,
          palette.bgDiffRemoved,
          palette.diffRemovedText.withValues(alpha: 0.25),
        ),
      _ToolApprovalKind.pending => (
          palette.warning,
          palette.warningBg,
          palette.warningBorder,
        ),
      _ToolApprovalKind.cancelled => (
          palette.textSecondary,
          palette.bgSubtle,
          palette.borderHairline,
        ),
    };
    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(RuyiRadius.sm),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: RuyiTextStyles.caption.copyWith(
          height: 1,
          fontWeight: FontWeight.w600,
          color: foreground,
        ),
      ),
    );
  }
}

class _ToolIconButton extends StatefulWidget {
  const _ToolIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final List<List<dynamic>> icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  State<_ToolIconButton> createState() => _ToolIconButtonState();
}

class _ToolIconButtonState extends State<_ToolIconButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: widget.tooltip,
      child: SizedBox(
        width: 28,
        height: 28,
        child: AnimatedContainer(
          duration: RuyiMotion.effective(context, RuyiMotion.instant),
          curve: RuyiMotion.curve,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(RuyiRadius.sm),
            border: _focused
                ? Border.all(color: palette.accent, width: 2)
                : null,
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(RuyiRadius.sm),
            child: InkWell(
              onTap: widget.onPressed,
              onFocusChange: (value) {
                if (value != _focused) setState(() => _focused = value);
              },
              focusColor: Colors.transparent,
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
              hoverColor: palette.bgHover,
              child: Center(
                child: HugeIcon(
                  icon: widget.icon,
                  size: 13,
                  color: palette.textMuted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

