part of 'teams_view.dart';

class _MembersPanel extends StatelessWidget {
  const _MembersPanel({
    required this.detail,
    required this.onAddMember,
    required this.onRefresh,
  });

  final TeamDetail detail;
  final VoidCallback onAddMember;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              FilledButton.tonalIcon(
                key: const ValueKey('teams_add_member_button'),
                onPressed: onAddMember,
                icon: const HugeIcon(icon: RuyiIcons.add, size: 14),
                label: Text(l10n.teamsAddMember),
              ),
              const Spacer(),
              IconButton(
                tooltip: l10n.refreshAction,
                onPressed: onRefresh,
                icon: HugeIcon(
                  icon: RuyiIcons.refresh,
                  size: 16,
                  color: palette.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: detail.members.isEmpty
              ? Center(
                  child: Text(
                    l10n.teamsEmptyMembers,
                    style: RuyiTextStyles.bodySmall.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  itemCount: detail.members.length,
                  itemBuilder: (context, i) {
                    final m = detail.members[i];
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: palette.bgSidebar,
                        borderRadius: RuyiRadius.radiusMd,
                        border: Border.all(color: palette.borderHairline),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m.sessionId,
                                  style: RuyiTextStyles.bodySmall.copyWith(
                                    color: palette.textPrimary,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _formatTeamsTime(m.joinedAt),
                                  style: RuyiTextStyles.caption.copyWith(
                                    color: palette.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          _Badge(
                            text: m.role,
                            color: m.role == 'owner'
                                ? palette.accent
                                : palette.textSecondary,
                            background: m.role == 'owner'
                                ? palette.accentSoft
                                : palette.bgSubtle,
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
