part of 'composer_bar.dart';

class _ModelPickerButton extends StatefulWidget {
  const _ModelPickerButton({
    super.key,
    required this.models,
    this.providers = const [],
    required this.activeModelId,
    required this.tooltip,
    required this.onSelected,
  });

  final List<ModelEntity> models;
  final List<ProviderEntity> providers;
  final String activeModelId;
  final String tooltip;
  final ValueChanged<String> onSelected;

  @override
  State<_ModelPickerButton> createState() => _ModelPickerButtonState();
}

class _ModelPickerButtonState extends State<_ModelPickerButton> {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  bool _open = false;

  void open() {
    if (!_open) _toggle();
  }

  void _toggle() {
    setState(() => _open = !_open);
    if (_open) {
      _portal.show();
    } else {
      _portal.hide();
    }
  }

  void _close() {
    if (!_open) return;
    setState(() => _open = false);
    _portal.hide();
  }

  ModelEntity? get _activeModel {
    for (final m in widget.models) {
      if (m.id == widget.activeModelId) return m;
    }
    return null;
  }

  String _providerLabel(String providerId) {
    for (final p in widget.providers) {
      if (p.id == providerId && p.name.trim().isNotEmpty) {
        return p.name.trim();
      }
    }
    return switch (providerId) {
      'deepseek' => 'DeepSeek',
      'magpie' => 'Magpie',
      'anthropic' => 'Anthropic',
      _ => providerId.toUpperCase(),
    };
  }

  static String _formatCtx(int limit) {
    if (limit <= 0) return '';
    if (limit >= 1000000) {
      return '${(limit / 1000000).toStringAsFixed(limit % 1000000 == 0 ? 0 : 1)}M';
    }
    if (limit >= 1000) {
      return '${(limit / 1000).round()}K';
    }
    return '$limit';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final active = _activeModel;
    final activeLabel = active != null
        ? (active.id.contains('/') ? active.id.split('/').last : active.id)
        : (widget.activeModelId.contains('/')
            ? widget.activeModelId.split('/').last
            : widget.activeModelId);

    // Only expose models whose provider is configured in the picker list.
    final configuredModels = widget.models.where((m) => m.configured).toList(growable: false);
    final grouped = <String, List<ModelEntity>>{};
    for (final m in configuredModels) {
      final key = m.providerId.isEmpty ? 'other' : m.providerId;
      grouped.putIfAbsent(key, () => <ModelEntity>[]).add(m);
    }

    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (overlayCtx) {
          return Stack(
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
                targetAnchor: Alignment.topRight,
                followerAnchor: Alignment.bottomRight,
                offset: const Offset(0, -8),
                child: Material(
                  color: palette.bgCanvas,
                  elevation: 0,
                  borderRadius: BorderRadius.circular(RuyiRadius.lg),
                  child: Container(
                    width: 300,
                    constraints: const BoxConstraints(maxHeight: 340),
                    decoration: BoxDecoration(
                      color: palette.bgCanvas,
                      borderRadius: BorderRadius.circular(RuyiRadius.lg),
                      border: Border.all(color: palette.borderHairline),
                      boxShadow: context.tokens.elevationHigh,
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: grouped.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
                              child: Text(
                                tr(
                                  context,
                                  en: 'No configured models. Add a provider key in Settings.',
                                  zh: '暂无已配置密钥的模型，请先在设置中配置模型密钥。',
                                ),
                                textAlign: TextAlign.center,
                                style: RuyiTextStyles.label.copyWith(
                                  
                                  height: 1.4,
                                  color: palette.textMuted,
                                ),
                              ),
                            )
                          : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final entry in grouped.entries) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                              child: Row(
                                children: [
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: entry.value.any((m) => m.configured)
                                          ? palette.success
                                          : palette.warning,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    _providerLabel(entry.key),
                                    style: RuyiTextStyles.micro.copyWith(
                                      
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.3,
                                      color: palette.textMuted,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '${entry.value.length}',
                                    style: RuyiTextStyles.micro.copyWith(
                                      fontFamily: RuyiTextStyles.monoFamily,
                                      fontFamilyFallback: RuyiTextStyles.monoFallback,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                      color: palette.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            for (final m in entry.value)
                              _ModelOptionRow(
                                model: m,
                                selected: m.id == widget.activeModelId,
                                ctxLabel: _formatCtx(m.contextLimit),
                                onTap: () {
                                  _close();
                                  widget.onSelected(m.id);
                                },
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
        child: Tooltip(
          message: widget.tooltip,
          child: _FocusRing(
            key: const ValueKey('composer_model_focus_ring'),
            borderRadius: BorderRadius.circular(RuyiRadius.md),
            child: ConstrainedBox(
              key: const ValueKey('composer_model_chip'),
              constraints: const BoxConstraints(maxWidth: 180),
              child: Material(
                color: _open ? palette.bgHover : Colors.transparent,
                borderRadius: BorderRadius.circular(RuyiRadius.md),
                child: InkWell(
                  onTap: _toggle,
                  borderRadius: BorderRadius.circular(RuyiRadius.md),
                  hoverColor: palette.bgHover,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 28),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                      Container(
                        key: const ValueKey('composer_model_status_dot'),
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: configuredModels.isNotEmpty
                              ? palette.success
                              : palette.textMuted,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          activeLabel,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                          style: RuyiTextStyles.label.copyWith(
                            
                            color: _open ? palette.textPrimary : palette.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      HugeIcon(
                        icon: _open
                            ? RuyiIcons.chevronUp
                            : RuyiIcons.chevronDown,
                        size: 13,
                        color: palette.textMuted,
                      ),
                      ],
                    ),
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

class _ModelOptionRow extends StatelessWidget {
  const _ModelOptionRow({
    required this.model,
    required this.selected,
    required this.ctxLabel,
    required this.onTap,
  });

  final ModelEntity model;
  final bool selected;
  final String ctxLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final primaryLabel = model.name.isNotEmpty ? model.name : model.modelId;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: Material(
        color: selected ? palette.bgSubtle : Colors.transparent,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(RuyiRadius.md),
          hoverColor: palette.bgHover,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        primaryLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.bodySmall.copyWith(
                          
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              model.modelId,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: RuyiTextStyles.micro.copyWith(
                                
                                fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                                color: palette.textMuted,
                              ),
                            ),
                          ),
                          if (ctxLabel.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 0.5,
                              ),
                              decoration: BoxDecoration(
                                color: palette.bgHover,
                                borderRadius: BorderRadius.circular(RuyiRadius.xs),
                                border: Border.all(
                                  color: palette.borderHairline,
                                ),
                              ),
                              child: Text(
                                ctxLabel,
                                style: RuyiTextStyles.micro.copyWith(
                                  fontFamily: RuyiTextStyles.monoFamily,
                                  fontFamilyFallback: RuyiTextStyles.monoFallback,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                  color: palette.textSecondary,
                                ),
                              ),
                            ),
                          ],
                          if (model.reasoning) ...[
                            const SizedBox(width: 4),
                            HugeIcon(
                              icon: RuyiIcons.reasoning,
                              size: 12.5,
                              color: palette.textMuted,
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 16,
                  child: selected
                      ? HugeIcon(icon: RuyiIcons.check, size: 15, color: palette.accent)
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ContextWindowButton extends StatefulWidget {
  const _ContextWindowButton({
    required this.contextTokens,
    required this.contextLimit,
    required this.metrics,
    required this.enabledSkillsCount,
    required this.canCompact,
    required this.onCompact,
  });

  final int contextTokens;
  final int contextLimit;
  final MetricsEntity? metrics;
  final int enabledSkillsCount;
  final bool canCompact;
  final VoidCallback onCompact;

  @override
  State<_ContextWindowButton> createState() => _ContextWindowButtonState();
}

class _ContextWindowButtonState extends State<_ContextWindowButton> {
  void _toggle() {
    showContextBreakdownDialog(
      context,
      contextLimit: widget.contextLimit,
      contextTokens: widget.contextTokens,
      metrics: widget.metrics,
      enabledSkillsCount: widget.enabledSkillsCount,
      canCompact: widget.canCompact,
      onCompact: widget.onCompact,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final limit = widget.contextLimit <= 0 ? 1 : widget.contextLimit;
    final usageRatio = (widget.contextTokens / limit).clamp(0.0, 1.0);
    final usagePct = (usageRatio * 100).round();
    return Tooltip(
      message: tr(context, en: 'Context details', zh: '上下文详情'),
      child: _FocusRing(
        borderRadius: BorderRadius.circular(RuyiRadius.sm),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(RuyiRadius.sm),
          child: InkWell(
            key: const ValueKey('composer_context_button'),
            onTap: _toggle,
            borderRadius: BorderRadius.circular(RuyiRadius.sm),
            hoverColor: palette.bgHover,
            child: Container(
              constraints: const BoxConstraints(minHeight: 28),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 11,
                    height: 11,
                    child: CircularProgressIndicator(
                      value: usageRatio,
                      strokeWidth: 2,
                      backgroundColor: palette.bgSubtle,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        usageRatio > 0.75
                            ? palette.warning
                            : palette.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    tr(
                      context,
                      en: 'Context $usagePct%',
                      zh: '上下文 $usagePct%',
                    ),
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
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
