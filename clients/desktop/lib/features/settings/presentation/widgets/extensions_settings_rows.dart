part of 'extensions_settings_pane.dart';

class _ExtensionFilterChip extends StatelessWidget {
  const _ExtensionFilterChip({
    super.key,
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
              style: RuyiTextStyles.caption.copyWith(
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

class _ExtensionRow extends StatelessWidget {
  const _ExtensionRow({
    required this.palette,
    required this.entry,
    required this.busy,
    required this.onEnabledChanged,
    required this.onEdit,
    required this.onDelete,
  });

  final RuyiPalette palette;
  final ExtensionConfigEntry entry;
  final bool busy;
  final ValueChanged<bool> onEnabledChanged;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final kindColor = switch (entry.kind) {
      'hook' => palette.warning,
      'skill' => palette.success,
      _ => palette.accent,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: kindColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
            ),
            child: HugeIcon(
              icon: switch (entry.kind) {
                'hook' => RuyiIcons.shell,
                'skill' => RuyiIcons.magic,
                'agent' => RuyiIcons.connected,
                _ => RuyiIcons.tool,
              },
              size: 16,
              color: kindColor,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        entry.name.isEmpty ? entry.id : entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.body.copyWith(
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _ExtensionPill(
                      palette: palette,
                      label: entry.kind,
                      color: kindColor,
                    ),
                    if (!entry.enabled) ...[
                      const SizedBox(width: 4),
                      _ExtensionPill(
                        palette: palette,
                        label: context.l10n.pluginsViewDisabled,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${entry.id} · v${entry.version}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textMuted,
                  ),
                ),
                if (entry.description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    entry.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
                if (entry.capabilities.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: [
                      for (final capability in entry.capabilities)
                        _ExtensionPill(palette: palette, label: capability),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 4),
          Switch(
            value: entry.enabled,
            onChanged: busy ? null : onEnabledChanged,
          ),
          IconButton(
            tooltip: context.l10n.extEditExtension,
            onPressed: busy ? null : onEdit,
            icon: HugeIcon(
              icon: RuyiIcons.edit,
              size: 15,
              color: palette.textSecondary,
            ),
          ),
          IconButton(
            tooltip: context.l10n.extDeleteExtension2,
            onPressed: busy ? null : onDelete,
            icon: HugeIcon(
              icon: RuyiIcons.delete,
              size: 15,
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ExtensionPill extends StatelessWidget {
  const _ExtensionPill({
    required this.palette,
    required this.label,
    this.color,
  });

  final RuyiPalette palette;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final foreground = color ?? palette.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color == null
            ? palette.bgSubtle
            : color!.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(RuyiRadius.sm),
        border: color == null
            ? Border.all(color: palette.borderHairline)
            : null,
      ),
      child: Text(
        label,
        style: RuyiTextStyles.caption.copyWith(color: foreground),
      ),
    );
  }
}

class _SubagentRow extends StatelessWidget {
  const _SubagentRow({
    required this.palette,
    required this.entry,
    required this.busy,
    required this.onEdit,
    required this.onDelete,
  });

  final RuyiPalette palette;
  final SubagentManifestEntry entry;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final modeColor = entry.readonly ? palette.success : palette.warning;
    final toolsLabel = entry.allowedTools.isEmpty
        ? context.l10n.extModeDefaultTools
        : entry.allowedTools.join(', ');
    final modelLabel = entry.model.isEmpty
        ? context.l10n.extDefaultModel
        : entry.model;
    final stepsLabel = entry.maxSteps > 0
        ? context.l10n.extSteps((entry.maxSteps).toString())
        : context.l10n.extDefaultStepLimit;
    return Padding(
      key: ValueKey('subagent-manifest-${entry.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: modeColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
            ),
            child: HugeIcon(
              icon: RuyiIcons.connected,
              size: 16,
              color: modeColor,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        entry.name.isEmpty ? entry.id : entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.body.copyWith(
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _ExtensionPill(
                      palette: palette,
                      label: entry.readonly
                          ? context.l10n.extReadOnly
                          : context.l10n.extReadWrite,
                      color: modeColor,
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${entry.id} · $modelLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textMuted,
                  ),
                ),
                if (entry.description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    entry.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  children: [
                    _ExtensionPill(palette: palette, label: stepsLabel),
                    _ExtensionPill(palette: palette, label: toolsLabel),
                    if (!entry.editable)
                      _ExtensionPill(
                        palette: palette,
                        label: context.l10n.subagentWorkspaceReadOnly,
                      ),
                  ],
                ),
                if (entry.systemPrompt.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    entry.systemPrompt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (entry.editable) ...[
            const SizedBox(width: 4),
            IconButton(
              key: ValueKey('subagent-edit-${entry.id}'),
              tooltip: context.l10n.subagentEditTitle,
              onPressed: busy ? null : onEdit,
              icon: HugeIcon(
                icon: RuyiIcons.edit,
                size: 15,
                color: palette.textSecondary,
              ),
            ),
            IconButton(
              key: ValueKey('subagent-delete-${entry.id}'),
              tooltip: context.l10n.subagentDeleteTitle,
              onPressed: busy ? null : onDelete,
              icon: HugeIcon(
                icon: RuyiIcons.delete,
                size: 15,
                color: palette.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

