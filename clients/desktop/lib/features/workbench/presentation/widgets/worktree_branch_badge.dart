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
        ? '${worktree.branch} · ${worktree.changedCount} dirty'
        : worktree.branch;
    return Tooltip(
      message: worktree.dirty
          ? 'Worktree branch: ${worktree.branch} (uncommitted changes)'
          : 'Worktree branch: ${worktree.branch}',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          HugeIcon(
            icon: HugeIcons.strokeRoundedGitBranch,
            size: dense ? 10.5 : 12,
            color: color,
          ),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: TextStyle(
                fontSize: dense ? 10 : 11,
                fontFamily: 'Menlo',
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
