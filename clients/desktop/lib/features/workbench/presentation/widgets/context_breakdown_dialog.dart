import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/token_format.dart';
import '../../domain/entities/workbench_entities.dart';

Future<void> showContextBreakdownDialog(
  BuildContext context, {
  required int contextLimit,
  required int contextTokens,
  required MetricsEntity? metrics,
  int enabledSkillsCount = 0,
  bool canCompact = false,
  VoidCallback? onCompact,
}) {
  final limit = contextLimit <= 0 ? 1 : contextLimit;
  final remaining = (limit - contextTokens).clamp(0, limit);
  final cacheRead = metrics?.cacheReadTokens ?? 0;
  final cacheWrite = metrics?.cacheWriteTokens ?? 0;
  final output = metrics?.outputTokens ?? 0;
  final inputOnly = ((metrics?.inputTokens ?? 0) - cacheRead - cacheWrite)
      .clamp(0, 1 << 30);
  final cumulativeTotal = cacheRead + cacheWrite + inputOnly + output;

  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final palette = dialogContext.palette;
      final windowDenom = limit;
      final cumDenom = cumulativeTotal <= 0 ? 1 : cumulativeTotal;

      Widget row(
        Color color,
        String label,
        int tokens, {
        required int denom,
      }) {
        final share = (tokens / denom * 100).clamp(0.0, 100.0);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: RuyiTextStyles.bodySmall.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
              ),
              Text(
                formatCompactTokens(tokens),
                style: RuyiTextStyles.mono.copyWith(
                  color: palette.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 44,
                child: Text(
                  '${share.toStringAsFixed(1)}%',
                  textAlign: TextAlign.right,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        );
      }

      Widget stat(String value, String label) {
        return Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '$value ',
                style: RuyiTextStyles.caption.copyWith(
                  fontWeight: FontWeight.w600,
                  color: palette.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              TextSpan(
                text: label,
                style: RuyiTextStyles.caption.copyWith(
                  color: palette.textMuted,
                ),
              ),
            ],
          ),
        );
      }

      final canCompactNow = canCompact && onCompact != null;
      return AlertDialog(
        key: const ValueKey('context_breakdown_dialog'),
        title: Text(
          dialogContext.l10n.contextBreakdownDlgContextBreakdown,
        ),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  dialogContext.l10n.contextBreakdownDlgCurrentWindow,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${formatCompactTokens(contextTokens)} / ${formatCompactTokens(limit)} tokens',
                  style: RuyiTextStyles.mono.copyWith(
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 6),
                row(
                  palette.accent,
                  dialogContext.l10n.contextBreakdownDlgUsedInWindow,
                  contextTokens,
                  denom: windowDenom,
                ),
                row(
                  palette.bgHover,
                  dialogContext.l10n.contextBreakdownDlgRemainingWindow,
                  remaining,
                  denom: windowDenom,
                ),
                const SizedBox(height: 10),
                Divider(height: 1, color: palette.borderHairline),
                const SizedBox(height: 10),
                Text(
                  dialogContext.l10n.contextBreakdownDlgSessionCumulative,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                row(
                  palette.accent,
                  dialogContext.l10n.contextBreakdownDlgCacheRead,
                  cacheRead,
                  denom: cumDenom,
                ),
                row(
                  palette.warning,
                  dialogContext.l10n.contextBreakdownDlgCacheWrite,
                  cacheWrite,
                  denom: cumDenom,
                ),
                row(
                  palette.blue,
                  dialogContext.l10n.contextBreakdownDlgFreshInput,
                  inputOnly,
                  denom: cumDenom,
                ),
                row(
                  palette.success,
                  dialogContext.l10n.contextBreakdownDlgModelOutput,
                  output,
                  denom: cumDenom,
                ),
                if (metrics != null) ...[
                  const SizedBox(height: 8),
                  Divider(height: 1, color: palette.borderHairline),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    children: [
                      stat(
                        '\$${metrics.totalCostUsd.toStringAsFixed(4)}',
                        dialogContext.l10n.contextBreakdownDlgCost,
                      ),
                      stat(
                        metrics.cacheReported
                            ? '${(metrics.cacheHitRate * 100).toStringAsFixed(0)}%'
                            : 'n/a',
                        dialogContext.l10n.contextBreakdownDlgCacheHit,
                      ),
                      stat(
                        '${metrics.compactions}',
                        dialogContext.l10n.contextBreakdownDlgCompactions,
                      ),
                      stat(
                        '${metrics.seriesStartsTotal}',
                        dialogContext.l10n.contextBreakdownDlgSeriesStarts,
                      ),
                      stat(
                        '${metrics.toolResults}',
                        dialogContext.l10n.contextBreakdownDlgToolCalls,
                      ),
                      if (enabledSkillsCount > 0)
                        stat(
                          '$enabledSkillsCount',
                          dialogContext.l10n.contextBreakdownDlgEnabledSkills,
                        ),
                    ],
                  ),
                ],
                if (canCompactNow) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      key: const ValueKey('context_breakdown_compact'),
                      style: ruyiTonalButtonStyle(palette).copyWith(
                        minimumSize: const WidgetStatePropertyAll(
                          Size(double.infinity, 34),
                        ),
                      ),
                      onPressed: () {
                        Navigator.of(dialogContext).pop();
                        onCompact();
                      },
                      icon: const HugeIcon(
                        icon: RuyiIcons.collapse,
                        size: 15,
                      ),
                      label: Text(dialogContext.l10n.compactContext),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(MaterialLocalizations.of(dialogContext).closeButtonLabel),
          ),
        ],
      );
    },
  );
}
