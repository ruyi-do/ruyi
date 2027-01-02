part of 'composer_bar.dart';

class _ComposerSendButton extends StatefulWidget {
  const _ComposerSendButton({
    required this.enabled,
    required this.tooltip,
    required this.onPressed,
  });

  final bool enabled;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  State<_ComposerSendButton> createState() => _ComposerSendButtonState();
}

class _ComposerSendButtonState extends State<_ComposerSendButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hoverColor =
        Color.lerp(palette.accent, palette.textPrimary, 0.08) ?? palette.accent;
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip,
        child: _FocusRing(
          key: const ValueKey('composer_send_focus_ring'),
          borderRadius: BorderRadius.circular(RuyiRadius.md),
          child: MouseRegion(
            onEnter: (_) {
              if (widget.enabled && !_hovered) setState(() => _hovered = true);
            },
            onExit: (_) {
              if (_hovered) setState(() => _hovered = false);
            },
            child: InkWell(
              onTap: widget.enabled ? widget.onPressed : null,
              borderRadius: BorderRadius.circular(RuyiRadius.md),
              child: AnimatedContainer(
                key: const ValueKey('composer_send_button'),
                duration: RuyiMotion.effective(context, RuyiMotion.instant),
                curve: RuyiMotion.curve,
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: widget.enabled
                      ? (_hovered ? hoverColor : palette.accent)
                      : palette.bgSubtle,
                  borderRadius: BorderRadius.circular(RuyiRadius.md),
                  border: widget.enabled
                      ? null
                      : Border.all(color: palette.borderHairline),
                  boxShadow: widget.enabled ? context.tokens.elevationLow : null,
                ),
                child: Center(
                  child: HugeIcon(
                    icon: RuyiIcons.arrowUp,
                    size: 17,
                    color: widget.enabled
                        ? Theme.of(context).colorScheme.onPrimary
                        : palette.textMuted,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ConnectionStatusButton extends StatefulWidget {
  const _ConnectionStatusButton({
    required this.hostState,
    required this.sseError,
    required this.onOpenHost,
    required this.onErrorStatusTap,
  });

  final HostState hostState;
  final String? sseError;
  final VoidCallback onOpenHost;
  final VoidCallback? onErrorStatusTap;

  @override
  State<_ConnectionStatusButton> createState() =>
      _ConnectionStatusButtonState();
}

class _ConnectionStatusButtonState extends State<_ConnectionStatusButton> {
  bool _focused = false;

  String _authority(String? baseUrl) {
    if (baseUrl == null || baseUrl.isEmpty) return '';
    final uri = Uri.tryParse(baseUrl);
    return uri == null || uri.authority.isEmpty ? baseUrl : uri.authority;
  }

  @override
  Widget build(BuildContext context) {
    final hostState = widget.hostState;
    final sseError = widget.sseError;
    final palette = context.palette;
    final isTimeout =
        sseError != null && sseError.toLowerCase().contains('timeout');
    final hasError = sseError != null || hostState.errorMessage != null;
    final isRemote = hostState.endpoint?.managed == false;
    final endpointLabel = isRemote
        ? context.l10n.remoteLabel
        : context.l10n.localLabel;
    final isConnecting = hostState.isConnecting && !hostState.isConnected;

    late final String label;
    late final Color color;
    late final Color textColor;
    late final String tooltip;
    VoidCallback? onTap;

    if (isConnecting) {
      label = context.l10n.cmpctrlStartingHost;
      color = palette.warning;
      textColor = palette.textSecondary;
      tooltip = context.l10n.cmpctrlStartingLocalHost;
    } else if (hasError) {
      label = isTimeout
          ? context.l10n.cmpctrlResponseTimeout((endpointLabel).toString())
          : context.l10n.cmpctrlConnectionIssue((endpointLabel).toString());
      color = isTimeout ? palette.warning : palette.error;
      textColor = isTimeout ? palette.warning : palette.error;
      tooltip = label;
      onTap = widget.onErrorStatusTap;
    } else if (hostState.isConnected) {
      if (isRemote) {
        final authority = _authority(hostState.endpoint?.baseUrl);
        label = context.l10n.cmpctrlRemoteAuthority(
          authority.isEmpty ? 'host' : authority,
        );
      } else {
        label = context.l10n.cmpctrlLocalConnected;
      }
      color = palette.success;
      textColor = palette.textSecondary;
      tooltip = context.l10n.cmpctrlHostConnection;
      onTap = widget.onOpenHost;
    } else {
      label = context.l10n.cmpctrlHostOffline;
      color = palette.error;
      textColor = palette.error;
      tooltip = context.l10n.cmpctrlHostConnection;
      onTap = widget.onOpenHost;
    }

    return Tooltip(
      message: tooltip,
      child: AnimatedContainer(
        key: const ValueKey('status_connection_focus_ring'),
        duration: RuyiMotion.effective(context, RuyiMotion.instant),
        curve: RuyiMotion.curve,
        decoration: BoxDecoration(
          borderRadius: RuyiRadius.radiusXs,
          border: _focused ? Border.all(color: palette.accent, width: 2) : null,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: RuyiRadius.radiusXs,
          child: InkWell(
            key: const ValueKey('status_connection_button'),
            onTap: onTap,
            onFocusChange: (value) {
              if (value != _focused) setState(() => _focused = value);
            },
            focusColor: Colors.transparent,
            borderRadius: RuyiRadius.radiusXs,
            hoverColor: palette.bgHover,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 28),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.caption.copyWith(color: textColor),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SuggestionItem {
  const _SuggestionItem({
    required this.insert,
    required this.label,
    required this.description,
    required this.icon,
    required this.submitNow,
  });

  final String insert;
  final String label;
  final String description;
  final List<List<dynamic>> icon;
  final bool submitNow;
}

class _SuggestionPanel extends StatelessWidget {
  const _SuggestionPanel({
    required this.items,
    required this.selectedIndex,
    required this.onTap,
    this.onHover,
    this.loading = false,
    this.emptyLabel,
  });

  final List<({List<List<dynamic>> icon, String label, String description})> items;
  final int selectedIndex;
  final ValueChanged<int> onTap;
  final ValueChanged<int>? onHover;
  final bool loading;
  final String? emptyLabel;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 6),
      constraints: const BoxConstraints(maxHeight: 220),
      decoration: BoxDecoration(
        color: palette.bgCanvas,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        border: Border.all(color: palette.borderHairline),
        boxShadow: context.tokens.elevationMid,
      ),
      clipBehavior: Clip.antiAlias,
      child: loading && items.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(8),
              child: SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 1.8),
              ),
            )
          : items.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    emptyLabel ?? '',
                    style: RuyiTextStyles.label.copyWith( color: palette.textMuted),
                  ),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    final selected = index == selectedIndex;
                    return InkWell(
                      onTap: () => onTap(index),
                      onHover: (_) => onHover?.call(index),
                      borderRadius: BorderRadius.circular(RuyiRadius.sm),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: selected ? palette.bgSubtle : Colors.transparent,
                          borderRadius: BorderRadius.circular(RuyiRadius.sm),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        child: Row(
                          children: [
                            HugeIcon(icon: item.icon, size: 14, color: palette.textSecondary),
                            const SizedBox(width: 8),
                            Text(
                              item.label,
                              style: RuyiTextStyles.mono.copyWith(
                                
                                fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                                color: palette.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                item.description,
                                overflow: TextOverflow.ellipsis,
                                style: RuyiTextStyles.caption.copyWith( color: palette.textMuted),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}

class _FocusRing extends StatefulWidget {
  const _FocusRing({
    super.key,
    required this.borderRadius,
    required this.child,
  });

  final BorderRadius borderRadius;
  final Widget child;

  @override
  State<_FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<_FocusRing> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (value) {
        if (value != _focused) setState(() => _focused = value);
      },
      child: AnimatedContainer(
        duration: RuyiMotion.effective(context, RuyiMotion.instant),
        curve: RuyiMotion.curve,
        decoration: BoxDecoration(
          borderRadius: widget.borderRadius,
          border: _focused ? Border.all(color: palette.accent, width: 2) : null,
        ),
        child: widget.child,
      ),
    );
  }
}

sealed class _PopoverEntry {
  const _PopoverEntry();
}

class _PopoverHeader extends _PopoverEntry {
  const _PopoverHeader(this.label);

  final String label;
}

class _PopoverDivider extends _PopoverEntry {
  const _PopoverDivider();
}

class _PopoverItem extends _PopoverEntry {
  const _PopoverItem({
    required this.value,
    required this.label,
    this.subtitle,
    this.icon,
    this.selected = false,
  });

  final String value;
  final String label;
  final String? subtitle;
  final List<List<dynamic>>? icon;
  final bool selected;
}

class _ComposerChipShell extends StatelessWidget {
  const _ComposerChipShell({
    super.key,
    required this.children,
    this.maxWidth = 200,
  });

  final List<Widget> children;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Container(
        constraints: const BoxConstraints(minHeight: 28),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    );
  }
}

class _ComposerPopoverMenu extends StatefulWidget {
  const _ComposerPopoverMenu({
    required this.tooltip,
    required this.items,
    required this.onSelected,
    required this.triggerBuilder,
    this.width = 220,
    this.alignRight = false,
    this.enabled = true,
    this.isIconTrigger = false,
  });

  final String tooltip;
  final List<_PopoverEntry> items;
  final ValueChanged<String> onSelected;
  final Widget Function(bool open) triggerBuilder;
  final double width;
  final bool alignRight;
  final bool enabled;
  final bool isIconTrigger;

  @override
  State<_ComposerPopoverMenu> createState() => _ComposerPopoverMenuState();
}

class _ComposerPopoverMenuState extends State<_ComposerPopoverMenu> {
  final LayerLink _link = LayerLink();
  final OverlayPortalController _portal = OverlayPortalController();
  bool _open = false;

  void _toggle() {
    if (!widget.enabled) return;
    if (_open) {
      _close();
    } else {
      setState(() => _open = true);
      _portal.show();
    }
  }

  void _close() {
    if (!_open) return;
    setState(() => _open = false);
    _portal.hide();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final radius = BorderRadius.circular(RuyiRadius.md);
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (_) => Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _close,
              ),
            ),
            CompositedTransformFollower(
              link: _link,
              showWhenUnlinked: false,
              targetAnchor: widget.alignRight
                  ? Alignment.topRight
                  : Alignment.topLeft,
              followerAnchor: widget.alignRight
                  ? Alignment.bottomRight
                  : Alignment.bottomLeft,
              offset: const Offset(0, -8),
              child: Material(
                color: palette.bgCanvas,
                elevation: 0,
                borderRadius: BorderRadius.circular(RuyiRadius.lg),
                child: Container(
                  width: widget.width,
                  decoration: BoxDecoration(
                    color: palette.bgCanvas,
                    borderRadius: BorderRadius.circular(RuyiRadius.lg),
                    border: Border.all(color: palette.borderHairline),
                    boxShadow: context.tokens.elevationHigh,
                  ),
                  clipBehavior: Clip.antiAlias,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final entry in widget.items)
                        switch (entry) {
                          _PopoverHeader(:final label) => Padding(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                              child: Text(
                                label,
                                style: RuyiTextStyles.micro.copyWith(
                                  
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.3,
                                  color: palette.textMuted,
                                ),
                              ),
                            ),
                          _PopoverDivider() => Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              child: Divider(
                                height: 1,
                                color: palette.borderHairline.withValues(alpha: 0.7),
                              ),
                            ),
                          final _PopoverItem item => _PopoverMenuRow(
                              item: item,
                              onTap: () {
                                _close();
                                widget.onSelected(item.value);
                              },
                            ),
                        },
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        child: Tooltip(
          message: widget.tooltip,
          child: Semantics(
            button: true,
            enabled: widget.enabled,
            expanded: _open,
            label: widget.tooltip,
            child: Opacity(
              opacity: widget.enabled ? 1.0 : 0.5,
              child: _FocusRing(
                borderRadius: radius,
                child: Material(
                  color: _open ? palette.bgHover : Colors.transparent,
                  borderRadius: radius,
                  child: InkWell(
                    onTap: widget.enabled ? _toggle : null,
                    borderRadius: radius,
                    hoverColor: palette.bgHover,
                    child: widget.triggerBuilder(_open),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PopoverMenuRow extends StatelessWidget {
  const _PopoverMenuRow({required this.item, required this.onTap});

  final _PopoverItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: Semantics(
        button: true,
        selected: item.selected,
        label: item.label,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(RuyiRadius.md),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(RuyiRadius.md),
            hoverColor: palette.bgHover.withValues(alpha: 0.8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6.5),
            child: Row(
              children: [
                if (item.icon != null) ...[
                  HugeIcon(
                    icon: item.icon!,
                    size: 14.5,
                    color: item.selected
                        ? palette.accent
                        : palette.textSecondary,
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.bodySmall.copyWith(
                          
                          fontWeight:
                              item.selected ? FontWeight.w600 : FontWeight.w500,
                          color: palette.textPrimary,
                        ),
                      ),
                      if (item.subtitle != null) ...[
                        const SizedBox(height: 1),
                        Text(
                          item.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.caption.copyWith(
                            
                            color: palette.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 15,
                  child: item.selected
                      ? HugeIcon(
                          icon: RuyiIcons.check,
                          size: 14.5,
                          color: palette.accent,
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
        ),
      ),
    );
  }
}

