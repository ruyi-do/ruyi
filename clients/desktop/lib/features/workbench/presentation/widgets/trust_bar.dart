import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../domain/entities/workbench_entities.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';

/// Per-turn minimal inline footer shown directly below the assistant's final
/// response when a turn finishes. Keeps actions and token usage calm and
/// readable, with full turn metrics available in the tooltip.
class TurnTrustBar extends StatelessWidget {
  const TurnTrustBar({
    super.key,
    required this.stats,
    this.messageText,
    this.onOpenDiffTab,
  });

  final TurnTrustStats? stats;
  final String? messageText;
  final VoidCallback? onOpenDiffTab;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    if (s == null) return const SizedBox.shrink();
    final palette = context.palette;
    final summary = _summaryText(context, s);
    final tooltipDetails = _tooltipDetails(context, s);
    final hasMessage = (messageText ?? '').trim().isNotEmpty;
    final hasTokens = s.totalTokens > 0;
    final timeText = _formatTime(s.endedAtMs);

    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 16),
      child: Wrap(
        spacing: 2,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _FooterIconButton(
            icon: RuyiIcons.copy,
            confirmedIcon: RuyiIcons.check,
            tooltip: hasMessage
                ? tr(context, en: 'Copy response', zh: '复制回复')
                : tr(context, en: 'Copy turn summary', zh: '复制本轮摘要'),
            confirmedTooltip: tr(context, en: 'Copied', zh: '已复制'),
            onTap: () {
              Clipboard.setData(
                ClipboardData(text: hasMessage ? messageText! : summary),
              );
              RuyiToast.show(
                context,
                hasMessage
                    ? tr(context, en: 'Copied', zh: '已复制')
                    : tr(context, en: 'Turn summary copied', zh: '已复制本轮摘要'),
                kind: RuyiToastKind.success,
              );
            },
          ),
          if (hasMessage)
            _FooterIconButton(
              icon: RuyiIcons.fileAlt,
              confirmedIcon: RuyiIcons.check,
              tooltip: tr(context, en: 'Copy turn summary', zh: '复制本轮摘要'),
              confirmedTooltip: tr(context, en: 'Turn summary copied', zh: '已复制本轮摘要'),
              onTap: () {
                Clipboard.setData(ClipboardData(text: summary));
                RuyiToast.show(
                  context,
                  tr(context, en: 'Turn summary copied', zh: '已复制本轮摘要'),
                  kind: RuyiToastKind.success,
                );
              },
            ),
          if (s.snapshotId != null && s.snapshotId!.isNotEmpty)
            _FooterIconButton(
              icon: RuyiIcons.gitCompare,
              tooltip: tr(context, en: 'Open turn diff', zh: '查看本轮 Diff'),
              onTap: onOpenDiffTab,
            ),
          if (s.endSeq != null && s.endSeq! >= 0)
            _FooterIconButton(
              icon: RuyiIcons.gitBranch,
              tooltip: tr(context, en: 'Fork from here', zh: '从此处分叉'),
              onTap: () => context
                  .read<WorkbenchBloc>()
                  .add(WorkbenchForkAtSeq(s.endSeq!)),
            ),
          if (s.snapshotId != null && s.snapshotId!.isNotEmpty)
            _FooterIconButton(
              icon: RuyiIcons.undo,
              tooltip: tr(context, en: 'Rollback to before this turn', zh: '回滚到本轮之前'),
              hoverColor: palette.warning,
              onTap: () => _confirmRollback(context, s.snapshotId!),
            )
          else if (s.revertTargetSeq != null && s.revertTargetSeq! >= 0)
            _FooterIconButton(
              icon: RuyiIcons.undo,
              tooltip: tr(context, en: 'Rollback to before this turn', zh: '回滚到本轮之前'),
              hoverColor: palette.warning,
              onTap: () => _confirmRollbackSeq(context, s.revertTargetSeq!),
            ),
          if (hasTokens || timeText != null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Container(
                width: 1,
                height: 11,
                color: palette.borderHairline,
              ),
            ),
            Tooltip(
              message: tooltipDetails,
              waitDuration: const Duration(milliseconds: 250),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasTokens) ...[
                      HugeIcon(
                        icon: RuyiIcons.database,
                        size: 13,
                        color: palette.textMuted,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        tr(
                          context,
                          en: '${compactTokens(s.totalTokens)} tok',
                          zh: '用量 ${compactTokens(s.totalTokens)} tok',
                        ),
                        style: RuyiTextStyles.caption.copyWith(
                          
                          height: 1.2,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                    if (hasTokens && timeText != null)
                      const SizedBox(width: 10),
                    if (timeText != null)
                      Text(
                        timeText,
                        style: RuyiTextStyles.caption.copyWith(
                          
                          height: 1.2,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: palette.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (s.inputTokens != null && s.inputTokens! > 0) ...[
            const SizedBox(width: 8),
            Tooltip(
              message: tooltipDetails,
              waitDuration: const Duration(milliseconds: 250),
              child: Text(
                s.cacheHitPercent != null
                    ? tr(
                        context,
                        en: 'Cache ${s.cacheHitPercent!.round()}%',
                        zh: '缓存 ${s.cacheHitPercent!.round()}%',
                      )
                    : tr(context, en: 'Cache n/a', zh: '缓存未上报'),
                style: RuyiTextStyles.caption.copyWith(
                  
                  height: 1.2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: palette.textMuted,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _confirmRollback(BuildContext context, String snapshotId) async {
    final ok = await showRuyiConfirmDialog(
      context,
      title: tr(context, en: 'Rollback workspace?', zh: '回滚工作区？'),
      message: tr(
        context,
        en: 'This stages a revert of workspace files to snapshot ${_shortId(snapshotId)}. You can review and commit or cancel the revert before it finalizes.',
        zh: '这将把工作区文件暂存回滚到快照 ${_shortId(snapshotId)}。提交前你仍可检查并提交或取消回滚。',
      ),
      confirmLabel: tr(context, en: 'Stage rollback', zh: '暂存回滚'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    context.read<WorkbenchBloc>().add(WorkbenchRollbackToSnapshot(snapshotId));
  }

  Future<void> _confirmRollbackSeq(BuildContext context, int seq) async {
    final ok = await showRuyiConfirmDialog(
      context,
      title: tr(context, en: 'Rollback workspace?', zh: '回滚工作区？'),
      message: tr(
        context,
        en: 'This stages a revert to event #$seq. You can review and commit or cancel before it finalizes.',
        zh: '这将暂存回滚到事件 #$seq。提交前你仍可检查并提交或取消。',
      ),
      confirmLabel: tr(context, en: 'Stage rollback', zh: '暂存回滚'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    context.read<WorkbenchBloc>().add(WorkbenchRollbackToSeq(seq));
  }

  String _tooltipDetails(BuildContext context, TurnTrustStats s) {
    final lines = <String>[
      tr(context, en: 'Turn ${s.turnIndex}', zh: '第 ${s.turnIndex} 轮'),
      if (s.model != null && s.model!.isNotEmpty) s.model!,
      if (s.inputTokens != null || s.outputTokens != null)
        tr(
          context,
          en: 'Input ${compactTokens(s.inputTokens ?? 0)} · Output ${compactTokens(s.outputTokens ?? 0)}',
          zh: '输入 ${compactTokens(s.inputTokens ?? 0)} · 输出 ${compactTokens(s.outputTokens ?? 0)}',
        ),
      if (s.cacheHitPercent != null)
        tr(
          context,
          en: 'Cache ${s.cacheHitPercent!.clamp(0, 100).toStringAsFixed(0)}%',
          zh: '缓存命中 ${s.cacheHitPercent!.clamp(0, 100).toStringAsFixed(0)}%',
        )
      else if (s.inputTokens != null && s.inputTokens! > 0)
        tr(context, en: 'Cache not reported by provider', zh: '缓存命中未上报'),
      if (s.durationMs != null)
        tr(
          context,
          en: 'Duration ${(s.durationMs! / 1000).toStringAsFixed(1)}s',
          zh: '耗时 ${(s.durationMs! / 1000).toStringAsFixed(1)}s',
        ),
      if (s.costUsd != null && s.costUsd! > 0)
        '\$${s.costUsd!.toStringAsFixed(4)}',
      if (s.snapshotId != null && s.snapshotId!.isNotEmpty)
        tr(
          context,
          en: 'Snapshot ${_shortId(s.snapshotId!)}',
          zh: '快照 ${_shortId(s.snapshotId!)}',
        ),
    ];
    return lines.join('\n');
  }

  String _summaryText(BuildContext context, TurnTrustStats s) {
    final parts = <String>[
      'Turn ${s.turnIndex}',
      if (s.model != null && s.model!.isNotEmpty) s.model!,
      if (s.cacheHitPercent != null) 'cache ${s.cacheHitPercent!.toStringAsFixed(0)}%',
      if (s.cacheHitPercent == null &&
          s.inputTokens != null &&
          s.inputTokens! > 0)
        'cache n/a',
      if (s.inputTokens != null) 'in ${s.inputTokens}',
      if (s.outputTokens != null) 'out ${s.outputTokens}',
      if (s.durationMs != null) '${s.durationMs}ms',
      if (s.costUsd != null) '\$${s.costUsd!.toStringAsFixed(4)}',
      if (s.snapshotId != null) 'snapshot ${s.snapshotId}',
      if (s.startsSeries && (s.seriesReason ?? '').isNotEmpty)
        'series ${s.seriesReason}',
      'read ${s.observedFileCount}',
      'effects ${s.effectCount}',
    ];
    return parts.join(' · ');
  }

  static String? _formatTime(int? ms) {
    if (ms == null || ms <= 0) return null;
    final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  static String _shortId(String id) {
    if (id.length <= 12) return id;
    return id.substring(0, 12);
  }
}

class _FooterIconButton extends StatefulWidget {
  const _FooterIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.confirmedIcon,
    this.confirmedTooltip,
    this.hoverColor,
  });

  final List<List<dynamic>> icon;
  final List<List<dynamic>>? confirmedIcon;
  final String tooltip;
  final String? confirmedTooltip;
  final VoidCallback? onTap;
  final Color? hoverColor;

  @override
  State<_FooterIconButton> createState() => _FooterIconButtonState();
}

class _FooterIconButtonState extends State<_FooterIconButton> {
  bool _hovered = false;
  bool _focused = false;
  bool _confirmed = false;
  Timer? _confirmTimer;

  @override
  void dispose() {
    _confirmTimer?.cancel();
    super.dispose();
  }

  void _handleTap() {
    final cb = widget.onTap;
    if (cb == null) return;
    cb();
    if (widget.confirmedIcon != null) {
      setState(() => _confirmed = true);
      _confirmTimer?.cancel();
      _confirmTimer = Timer(const Duration(milliseconds: 1400), () {
        if (mounted) setState(() => _confirmed = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final activeIcon = _confirmed && widget.confirmedIcon != null
        ? widget.confirmedIcon!
        : widget.icon;
    final activeTooltip = _confirmed && widget.confirmedTooltip != null
        ? widget.confirmedTooltip!
        : widget.tooltip;
    final fg = _confirmed
        ? palette.success
        : _hovered
            ? (widget.hoverColor ?? palette.textPrimary)
            : palette.textMuted;
    return Semantics(
      button: true,
      enabled: widget.onTap != null,
      label: activeTooltip,
      child: Tooltip(
        message: activeTooltip,
        waitDuration: const Duration(milliseconds: 350),
        child: MouseRegion(
          cursor: widget.onTap != null
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: AnimatedContainer(
            duration: RuyiMotion.effective(context, RuyiMotion.instant),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: _hovered ? palette.bgHover : Colors.transparent,
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
              border: _focused
                  ? Border.all(color: palette.accent, width: 2)
                  : null,
            ),
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
              child: InkWell(
                onTap: widget.onTap == null ? null : _handleTap,
                onFocusChange: (value) {
                  if (value != _focused) setState(() => _focused = value);
                },
                focusColor: Colors.transparent,
                hoverColor: Colors.transparent,
                borderRadius: BorderRadius.circular(RuyiRadius.sm),
                child: Center(
                  child: AnimatedSwitcher(
                    duration: RuyiMotion.effective(context, RuyiMotion.instant),
                    child: HugeIcon(
                      key: ValueKey(_confirmed),
                      icon: activeIcon,
                      size: 14.5,
                      color: fg,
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
