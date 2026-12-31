import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../domain/entities/workbench_entities.dart';

/// Compact branch + dirty badge for a session-scoped git worktree.
class WorktreeBranchBadge extends StatelessWidget {
  const WorktreeBranchBadge({super.key, required this.worktree, this.dense = false});

  final WorktreeStatusEntity worktree;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = worktree.dirty ? palette.warning : palette.textMuted;
    final label = worktree.dirty
        ? tr(
            context,
            en: '${worktree.branch} · ${worktree.changedCount} dirty',
            zh: '${worktree.branch} · ${worktree.changedCount} 处未提交',
          )
        : worktree.branch;
    return Tooltip(
      message: worktree.dirty
          ? tr(
              context,
              en: 'Worktree branch: ${worktree.branch} (uncommitted changes)',
              zh: '工作树分支：${worktree.branch}（有未提交改动）',
            )
          : tr(
              context,
              en: 'Worktree branch: ${worktree.branch}',
              zh: '工作树分支：${worktree.branch}',
            ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          HugeIcon(
            icon: RuyiIcons.gitBranch,
            size: dense ? 10.5 : 12,
            color: color,
          ),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: (dense ? RuyiTextStyles.micro : RuyiTextStyles.caption)
                  .copyWith(
                fontFamily: RuyiTextStyles.monoFamily,
                fontFamilyFallback: RuyiTextStyles.monoFallback,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
