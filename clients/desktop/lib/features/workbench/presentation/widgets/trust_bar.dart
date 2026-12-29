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

/// Per-turn trust bar exposing model, cache, tokens, duration, snapshot and
/// recovery actions (fork / rollback / copy summary).
class TurnTrustBar extends StatelessWidget {
  const TurnTrustBar({
    super.key,
    required this.stats,
    this.onOpenDiffTab,
  });

  final TurnTrustStats? stats;
  final VoidCallback? onOpenDiffTab;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    if (s == null) return const SizedBox.shrink();
    final palette = context.palette;
    final chips = <Widget>[];

    if (s.cacheHitPercent != null) {
      final pct = s.cacheHitPercent!.clamp(0, 100);
      chips.add(_chip(
        context,
        icon: HugeIcons.strokeRoundedFlash,
        label: tr(
          context,
          en: 'Cache ${pct.toStringAsFixed(0)}%',
          zh: '缓存 ${pct.toStringAsFixed(0)}%',
        ),
        color: pct >= 50 ? palette.success : palette.textSecondary,
      ));
    }
    if (s.inputTokens != null || s.outputTokens != null) {
      chips.add(_chip(
        context,
        icon: HugeIcons.strokeRoundedArrowUpDown,
        label: '↑${compactTokens(s.inputTokens ?? 0)} ↓${compactTokens(s.outputTokens ?? 0)}',
        color: palette.textSecondary,
      ));
    }
    if (s.durationMs != null) {
      chips.add(_chip(
        context,
        icon: HugeIcons.strokeRoundedTimer01,
        label: '${(s.durationMs! / 1000).toStringAsFixed(1)}s',
        color: palette.textSecondary,
      ));
    }
    if (s.costUsd != null && s.costUsd! > 0) {
      chips.add(_chip(
        context,
        icon: HugeIcons.strokeRoundedFlash,
        label: '\$${s.costUsd!.toStringAsFixed(4)}',
        color: palette.textSecondary,
      ));
    }
    if (s.snapshotId != null && s.snapshotId!.isNotEmpty) {
      chips.add(_chip(
        context,
        icon: HugeIcons.strokeRoundedCamera01,
        label: _shortId(s.snapshotId!),
        color: palette.textMuted,
      ));
    }
    if (s.startsSeries && (s.seriesReason ?? '').isNotEmpty) {
      chips.add(_chip(
        context,
        icon: HugeIcons.strokeRoundedUndo,
        label: tr(
          context,
          en: 'New cache series: ${s.seriesReason}',
          zh: '新缓存系列：${s.seriesReason}',
        ),
        color: palette.warning,
      ));
    }
    if (s.observedFileCount > 0 || s.effectCount > 0) {
      chips.add(_chip(
        context,
        icon: HugeIcons.strokeRoundedCheckmarkCircle01,
        label: tr(
          context,
          en: 'Read ${s.observedFileCount} · Effects ${s.effectCount}',
          zh: '读取 ${s.observedFileCount} · 效应 ${s.effectCount}',
        ),
        color: palette.textSecondary,
      ));
    }

    final summary = _summaryText(context, s);

    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: palette.bgSidebar.withValues(alpha: 0.72),
          borderRadius: RuyiRadius.radiusMd,
          border: Border.all(color: palette.borderHairline.withValues(alpha: 0.85)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Wrap(
                spacing: 10,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: palette.bgCanvas,
                      borderRadius: RuyiRadius.radiusXs,
                      border: Border.all(color: palette.borderHairline),
                    ),
                    child: Text(
                      tr(context, en: 'Turn ${s.turnIndex}', zh: '第 ${s.turnIndex} 轮'),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                  ...chips,
                ],
              ),
            ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: tr(context, en: 'Copy turn summary', zh: '复制本轮摘要'),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              padding: EdgeInsets.zero,
              icon: HugeIcon(icon: HugeIcons.strokeRoundedFile01, size: 14, color: palette.textMuted),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: summary));
                RuyiToast.show(
                  context,
                  tr(context, en: 'Turn summary copied', zh: '已复制本轮摘要'),
                  kind: RuyiToastKind.success,
                );
              },
            ),
            if (s.snapshotId != null && s.snapshotId!.isNotEmpty)
              IconButton(
                tooltip: tr(context, en: 'Open turn diff', zh: '查看本轮 Diff'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(icon: HugeIcons.strokeRoundedGitCompare, size: 14, color: palette.textMuted),
                onPressed: onOpenDiffTab,
              ),
            if (s.endSeq != null && s.endSeq! >= 0)
              IconButton(
                tooltip: tr(context, en: 'Fork from here', zh: '从此处分叉'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(icon: HugeIcons.strokeRoundedGitBranch, size: 14, color: palette.textMuted),
                onPressed: () => context
                    .read<WorkbenchBloc>()
                    .add(WorkbenchForkAtSeq(s.endSeq!)),
              ),
            if (s.snapshotId != null && s.snapshotId!.isNotEmpty)
              IconButton(
                tooltip: tr(context, en: 'Rollback to before this turn', zh: '回滚到本轮之前'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(icon: HugeIcons.strokeRoundedUndo, size: 14, color: palette.warning),
                onPressed: () => _confirmRollback(context, s.snapshotId!),
              )
            else if (s.revertTargetSeq != null && s.revertTargetSeq! >= 0)
              IconButton(
                tooltip: tr(context, en: 'Rollback to before this turn', zh: '回滚到本轮之前'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(icon: HugeIcons.strokeRoundedUndo, size: 14, color: palette.warning),
                onPressed: () => _confirmRollbackSeq(context, s.revertTargetSeq!),
              ),
          ],
        ),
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

  String _summaryText(BuildContext context, TurnTrustStats s) {
    final parts = <String>[
      'Turn ${s.turnIndex}',
      if (s.model != null && s.model!.isNotEmpty) s.model!,
      if (s.cacheHitPercent != null) 'cache ${s.cacheHitPercent!.toStringAsFixed(0)}%',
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

  Widget _chip(
    BuildContext context, {
    required List<List<dynamic>> icon,
    required String label,
    required Color color,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        HugeIcon(icon: icon, size: 12, color: color),
        const SizedBox(width: 3),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontFamily: 'Menlo',
            color: color,
          ),
        ),
      ],
    );
  }

  static String _shortId(String id) {
    if (id.length <= 12) return id;
    return id.substring(0, 12);
  }
}
