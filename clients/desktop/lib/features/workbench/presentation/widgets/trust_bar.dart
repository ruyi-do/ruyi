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
                ? context.l10n.trustBarCopyResponse
                : context.l10n.trustBarCopyTurnSummary,
            confirmedTooltip: context.l10n.interactionDockCardsCopied,
            onTap: () {
              Clipboard.setData(
                ClipboardData(text: hasMessage ? messageText! : summary),
              );
              RuyiToast.show(
                context,
                hasMessage
                    ? context.l10n.interactionDockCardsCopied
                    : context.l10n.trustBarTurnSummaryCopied,
                kind: RuyiToastKind.success,
              );
            },
          ),
          if (hasMessage)
            _FooterIconButton(
              icon: RuyiIcons.fileAlt,
              confirmedIcon: RuyiIcons.check,
              tooltip: context.l10n.trustBarCopyTurnSummary,
              confirmedTooltip: context.l10n.trustBarTurnSummaryCopied,
              onTap: () {
                Clipboard.setData(ClipboardData(text: summary));
                RuyiToast.show(
                  context,
                  context.l10n.trustBarTurnSummaryCopied,
                  kind: RuyiToastKind.success,
                );
              },
            ),
          if (s.snapshotId != null && s.snapshotId!.isNotEmpty)
            _FooterIconButton(
              icon: RuyiIcons.gitCompare,
              tooltip: context.l10n.trustBarOpenTurnDiff,
              onTap: onOpenDiffTab,
            ),
          if (s.endSeq != null && s.endSeq! >= 0)
            _FooterIconButton(
              icon: RuyiIcons.gitBranch,
              tooltip: context.l10n.forkAtMessage,
              onTap: () => context
                  .read<WorkbenchBloc>()
                  .add(WorkbenchForkAtSeq(s.endSeq!)),
            ),
          if (s.snapshotId != null && s.snapshotId!.isNotEmpty)
            _FooterIconButton(
              icon: RuyiIcons.undo,
              tooltip: context.l10n.trustBarRollbackToBeforeThisTurn,
              hoverColor: palette.warning,
              onTap: () => _confirmRollback(context, s.snapshotId!),
            )
          else if (s.revertTargetSeq != null && s.revertTargetSeq! >= 0)
            _FooterIconButton(
              icon: RuyiIcons.undo,
              tooltip: context.l10n.trustBarRollbackToBeforeThisTurn,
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
                        context.l10n.trustBarTok((compactTokens(s.totalTokens)).toString()),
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
                    ? context.l10n.trustBarCache((s.cacheHitPercent!.round()).toString())
                    : context.l10n.trustBarCacheNA,
                style: RuyiTextStyles.caption.copyWith(
                  
                  height: 1.2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: palette.textMuted,
                ),
              ),
            ),
          ],
          if (s.verifyStatus != null) ...[
            const SizedBox(width: 8),
            _VerifyStatusBadge(status: s.verifyStatus!),
          ],
        ],
      ),
    );
  }

  Future<void> _confirmRollback(BuildContext context, String snapshotId) async {
    final ok = await showRuyiConfirmDialog(
      context,
      title: context.l10n.trustBarRollbackWorkspace,
      message: context.l10n.trustBarThisStagesARevertOf((_shortId(snapshotId)).toString()),
      confirmLabel: context.l10n.trustBarStageRollback,
      danger: true,
    );
    if (!ok || !context.mounted) return;
    context.read<WorkbenchBloc>().add(WorkbenchRollbackToSnapshot(snapshotId));
  }

  Future<void> _confirmRollbackSeq(BuildContext context, int seq) async {
    final ok = await showRuyiConfirmDialog(
      context,
      title: context.l10n.trustBarRollbackWorkspace,
      message: context.l10n.trustBarThisStagesARevertTo((seq).toString()),
      confirmLabel: context.l10n.trustBarStageRollback,
      danger: true,
    );
    if (!ok || !context.mounted) return;
    context.read<WorkbenchBloc>().add(WorkbenchRollbackToSeq(seq));
  }

  String _tooltipDetails(BuildContext context, TurnTrustStats s) {
    final lines = <String>[
      context.l10n.trustBarTurn((s.turnIndex).toString()),
      if (s.model != null && s.model!.isNotEmpty) s.model!,
      if (s.inputTokens != null || s.outputTokens != null)
        context.l10n.trustBarInputOutput((compactTokens(s.inputTokens ?? 0)).toString(), (compactTokens(s.outputTokens ?? 0)).toString()),
      if (s.cacheHitPercent != null)
        context.l10n.trustBarCache2((s.cacheHitPercent!.clamp(0, 100).toStringAsFixed(0)).toString())
      else if (s.inputTokens != null && s.inputTokens! > 0)
        context.l10n.trustBarCacheNotReportedByProvider,
      if (s.durationMs != null)
        context.l10n.trustBarDurationS(((s.durationMs! / 1000).toStringAsFixed(1)).toString()),
      if (s.costUsd != null && s.costUsd! > 0)
        '\$${s.costUsd!.toStringAsFixed(4)}',
      if (s.snapshotId != null && s.snapshotId!.isNotEmpty)
        context.l10n.trustBarSnapshot((_shortId(s.snapshotId!)).toString()),
      if (s.verifyStatus != null)
        'verify: ${s.verifyStatus}',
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
      if (s.verifyStatus != null) 'verify ${s.verifyStatus}',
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

class _VerifyStatusBadge extends StatelessWidget {
  const _VerifyStatusBadge({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (icon, label, color) = switch (status) {
      'passed' => (
          RuyiIcons.verified,
          context.l10n.trustBarVerifyPassed,
          palette.success,
        ),
      'failed' => (
          RuyiIcons.error,
          context.l10n.trustBarVerifyFailed,
          palette.error,
        ),
      _ => (
          RuyiIcons.warning,
          context.l10n.trustBarVerifyStale,
          palette.warning,
        ),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        HugeIcon(icon: icon, size: 12, color: color),
        const SizedBox(width: 3),
        Text(
          label,
          style: RuyiTextStyles.caption.copyWith(
            height: 1.2,
            color: color,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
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
