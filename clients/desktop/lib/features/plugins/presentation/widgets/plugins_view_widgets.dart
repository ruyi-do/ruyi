part of 'plugins_view.dart';

class _SkillListRow extends StatefulWidget {
  const _SkillListRow({
    required this.skill,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final SkillEntry skill;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_SkillListRow> createState() => _SkillListRowState();
}

class _SkillListRowState extends State<_SkillListRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final s = widget.skill;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(RuyiRadius.md),
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(RuyiRadius.md),
            hoverColor: Colors.transparent,
            child: AnimatedContainer(
              duration: RuyiMotion.effective(context, RuyiMotion.instant),
              curve: RuyiMotion.curve,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              decoration: BoxDecoration(
                color: widget.selected
                    ? palette.bgSubtle
                    : (_hovered
                        ? palette.bgHover.withValues(alpha: 0.65)
                        : Colors.transparent),
                borderRadius: BorderRadius.circular(RuyiRadius.md),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (!widget.enabled)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: palette.textMuted.withValues(alpha: 0.6),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      Expanded(
                        child: Text(
                          s.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.bodySmall.copyWith(
                            
                            fontWeight: widget.selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: widget.enabled
                                ? (widget.selected
                                    ? palette.textPrimary
                                    : palette.textSecondary)
                                : palette.textMuted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        s.sourceLabel,
                        style: RuyiTextStyles.micro.copyWith(
                          color: palette.textMuted.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                  ),
                  if (s.description.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      s.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.caption.copyWith(
                        
                        height: 1.3,
                        color: palette.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SourceFilterChip extends StatelessWidget {
  const _SourceFilterChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(RuyiRadius.pill),
      child: AnimatedContainer(
        duration: RuyiMotion.effective(context, RuyiMotion.instant),
        curve: RuyiMotion.curve,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? palette.textPrimary : palette.bgSubtle,
          borderRadius: BorderRadius.circular(RuyiRadius.pill),
          border: Border.all(
            color: selected ? palette.textPrimary : palette.borderHairline,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: RuyiTextStyles.micro.copyWith(
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? palette.bgCanvas : palette.textSecondary,
              ),
            ),
            const SizedBox(width: 4),
            Text(
              '$count',
              style: RuyiTextStyles.micro.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
                color: selected
                    ? palette.bgCanvas.withValues(alpha: 0.78)
                    : palette.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PillSegment<T> extends StatelessWidget {
  const _PillSegment({
    required this.value,
    required this.options,
    required this.onChanged,
    this.compact = false,
  });

  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: palette.bgSubtle,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
      ),
      child: Row(
        children: [
          for (final opt in options)
            Expanded(
              child: InkWell(
                onTap: () => onChanged(opt.$1),
                borderRadius: BorderRadius.circular(RuyiRadius.sm),
                child: AnimatedContainer(
                  duration: RuyiMotion.effective(context, RuyiMotion.instant),
                  padding: EdgeInsets.symmetric(vertical: compact ? 4 : 4),
                  decoration: BoxDecoration(
                    color: value == opt.$1
                        ? palette.bgCanvas
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(RuyiRadius.sm),
                    border: value == opt.$1
                        ? Border.all(color: palette.borderHairline)
                        : null,
                    boxShadow:
                        value == opt.$1 ? context.tokens.elevationLow : null,
                  ),
                  child: Text(
                    opt.$2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: (compact ? RuyiTextStyles.micro : RuyiTextStyles.caption)
                        .copyWith(
                      fontWeight:
                          value == opt.$1 ? FontWeight.w600 : FontWeight.w500,
                      color: value == opt.$1
                          ? palette.textPrimary
                          : palette.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CompactIconBtn extends StatelessWidget {
  const _CompactIconBtn({
    required this.tooltip,
    required this.onPressed,
    required this.child,
  });

  final String tooltip;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(RuyiRadius.sm),
          hoverColor: palette.bgHover,
          child: SizedBox(
            width: 28,
            height: 28,
            child: Center(child: child),
          ),
        ),
      ),
    );
  }
}

class _PluginNavItem extends StatelessWidget {
  const _PluginNavItem({
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final List<List<dynamic>> icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: selected ? palette.bgSubtle : Colors.transparent,
      borderRadius: BorderRadius.circular(RuyiRadius.md),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        hoverColor: palette.bgHover.withValues(alpha: 0.65),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7.5),
          child: Row(
            children: [
              HugeIcon(
                icon: icon,
                size: 15.5,
                color: selected ? palette.textPrimary : palette.textSecondary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.bodySmall.copyWith(
                    
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? palette.textPrimary : palette.textSecondary,
                  ),
                ),
              ),
              Text(
                '$count',
                style: RuyiTextStyles.caption.copyWith(
                  
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: palette.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
