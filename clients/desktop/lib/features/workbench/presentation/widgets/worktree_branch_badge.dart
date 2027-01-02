import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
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
        ? context.l10n.worktreeBranchBadgeDirty((worktree.branch).toString(), (worktree.changedCount).toString())
        : worktree.branch;
    return Tooltip(
      message: worktree.dirty
          ? context.l10n.worktreeBranchBadgeWorktreeBranchUncommittedChan((worktree.branch).toString())
          : context.l10n.worktreeBranchBadgeWorktreeBranch((worktree.branch).toString()),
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
