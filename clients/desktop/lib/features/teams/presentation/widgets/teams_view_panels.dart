part of 'teams_view.dart';

extension on _TeamsViewState {
  Widget _buildLoadedDetail(
    BuildContext context,
    WorkbenchState? wb,
    TeamDetail detail,
  ) {
    final palette = context.palette;
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      detail.team.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.section.copyWith(
                        color: palette.textPrimary,
                      ),
                    ),
                    if (detail.team.description.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        detail.team.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.caption.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _Badge(
                text: l10n.teamsMemberCount(detail.members.length),
                color: palette.accent,
                background: palette.accentSoft,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              _TabButton(
                key: const ValueKey('teams_tab_tasks'),
                label: l10n.teamsTabTasks,
                selected: _tab == _TeamsTab.tasks,
                onTap: () => _refreshState(() => _tab = _TeamsTab.tasks),
              ),
              const SizedBox(width: 8),
              _TabButton(
                key: const ValueKey('teams_tab_messages'),
                label: l10n.teamsTabMessages,
                selected: _tab == _TeamsTab.messages,
                onTap: () => _refreshState(() => _tab = _TeamsTab.messages),
              ),
              const SizedBox(width: 8),
              _TabButton(
                key: const ValueKey('teams_tab_members'),
                label: l10n.teamsTabMembers,
                selected: _tab == _TeamsTab.members,
                onTap: () => _refreshState(() => _tab = _TeamsTab.members),
              ),
            ],
          ),
        ),
        Divider(height: 20, color: palette.borderHairline),
        Expanded(
          child: switch (_tab) {
            _TeamsTab.tasks => _TasksPanel(
              detail: detail,
              filter: _taskFilter,
              onFilterChanged: (f) => _refreshState(() => _taskFilter = f),
              claimSelections: _claimSelections,
              defaultClaimSession: _preferredMemberSession(detail, wb),
              onClaimSessionChanged: (taskId, sid) =>
                  _refreshState(() => _claimSelections[taskId] = sid),
              onNewTask: () => _openCreateTaskDialog(detail),
              onClaim: (task, sid) => _claimTask(detail, task, sid),
              onComplete: (task) =>
                  _finishTaskDialog(detail, task, complete: true),
              onFail: (task) =>
                  _finishTaskDialog(detail, task, complete: false),
              onRefresh: () => _loadDetail(),
              busy: _actionBusy,
            ),
            _TeamsTab.messages => _MessagesPanel(
              detail: detail,
              controller: _messageCtrl,
              messageFrom: _messageFrom,
              defaultFrom: _preferredMemberSession(detail, wb),
              messageTo: _messageTo,
              onFromChanged: (v) => _refreshState(() => _messageFrom = v),
              onToChanged: (v) => _refreshState(() => _messageTo = v ?? '*'),
              onInputChanged: (_) => _refreshState(() {}),
              onSend: () => _sendMessage(detail),
              sending: _sendingMessage,
            ),
            _TeamsTab.members => _MembersPanel(
              detail: detail,
              onAddMember: () => _openAddMemberDialog(detail),
              onRefresh: () => _loadDetail(),
            ),
          },
        ),
      ],
    );
  }
}

String _formatTeamsTime(int ms) {
  if (ms <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}

Color _taskStatusColor(RuyiPalette p, String status) => switch (status) {
  'open' => p.blue,
  'claimed' => p.warning,
  'completed' => p.success,
  'failed' => p.error,
  _ => p.textSecondary,
};

String _taskStatusLabel(AppLocalizations l10n, String status) =>
    switch (status) {
      'open' => l10n.teamsStatusOpen,
      'claimed' => l10n.teamsStatusClaimed,
      'completed' => l10n.teamsStatusCompleted,
      'failed' => l10n.teamsStatusFailed,
      _ => status,
    };

class _Badge extends StatelessWidget {
  const _Badge({
    required this.text,
    required this.color,
    required this.background,
  });
  final String text;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: RuyiRadius.radiusSm,
      ),
      child: Text(
        text,
        style: RuyiTextStyles.caption.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: selected ? palette.accentSoft : Colors.transparent,
        borderRadius: RuyiRadius.radiusMd,
        child: InkWell(
          onTap: onTap,
          borderRadius: RuyiRadius.radiusMd,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            child: Text(
              label,
              style: RuyiTextStyles.bodySmall.copyWith(
                color: selected ? palette.accent : palette.textSecondary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TasksPanel extends StatelessWidget {
  const _TasksPanel({
    required this.detail,
    required this.filter,
    required this.onFilterChanged,
    required this.claimSelections,
    required this.defaultClaimSession,
    required this.onClaimSessionChanged,
    required this.onNewTask,
    required this.onClaim,
    required this.onComplete,
    required this.onFail,
    required this.onRefresh,
    required this.busy,
  });

  final TeamDetail detail;
  final String filter;
  final ValueChanged<String> onFilterChanged;
  final Map<String, String> claimSelections;
  final String? defaultClaimSession;
  final void Function(String taskId, String sessionId) onClaimSessionChanged;
  final VoidCallback onNewTask;
  final void Function(TeamTask task, String sessionId) onClaim;
  final ValueChanged<TeamTask> onComplete;
  final ValueChanged<TeamTask> onFail;
  final VoidCallback onRefresh;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final statuses = <String>['all', 'open', 'claimed', 'completed', 'failed'];
    final filtered = [
      for (final t in detail.tasks)
        if (filter == 'all' || t.status == filter) t,
    ];
    final memberIds = [for (final m in detail.members) m.sessionId];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final s in statuses)
                ChoiceChip(
                  key: ValueKey('teams_filter_$s'),
                  label: Text(
                    s == 'all'
                        ? l10n.teamsFilterAll
                        : _taskStatusLabel(l10n, s),
                  ),
                  selected: filter == s,
                  onSelected: (_) => onFilterChanged(s),
                ),
              const SizedBox(width: 8),
              Tooltip(
                message: l10n.teamsNewTask,
                child: FilledButton.tonalIcon(
                  key: const ValueKey('teams_new_task_button'),
                  onPressed: busy ? null : onNewTask,
                  icon: const HugeIcon(icon: RuyiIcons.add, size: 14),
                  label: Text(l10n.teamsNewTask),
                ),
              ),
              IconButton(
                tooltip: l10n.refreshAction,
                onPressed: busy ? null : onRefresh,
                icon: HugeIcon(
                  icon: RuyiIcons.refresh,
                  size: 16,
                  color: palette.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    l10n.teamsEmptyTasks,
                    style: RuyiTextStyles.bodySmall.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  itemCount: filtered.length,
                  itemBuilder: (context, i) {
                    final task = filtered[i];
                    final ids = memberIds;
                    final defaultClaim =
                        defaultClaimSession != null &&
                            ids.contains(defaultClaimSession)
                        ? defaultClaimSession!
                        : (ids.isNotEmpty ? ids.first : '');
                    final selectedClaim = claimSelections[task.taskId];
                    final claimSid =
                        selectedClaim != null && ids.contains(selectedClaim)
                        ? selectedClaim
                        : defaultClaim;
                    return _TaskCard(
                      task: task,
                      memberIds: ids,
                      claimSessionId: claimSid,
                      onClaimSessionChanged: (v) =>
                          onClaimSessionChanged(task.taskId, v),
                      onClaim: claimSid.isEmpty
                          ? null
                          : () => onClaim(task, claimSid),
                      onComplete: busy ? null : () => onComplete(task),
                      onFail: busy ? null : () => onFail(task),
                      busy: busy,
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({
    required this.task,
    required this.memberIds,
    required this.claimSessionId,
    required this.onClaimSessionChanged,
    required this.onClaim,
    required this.onComplete,
    required this.onFail,
    required this.busy,
  });

  final TeamTask task;
  final List<String> memberIds;
  final String claimSessionId;
  final ValueChanged<String> onClaimSessionChanged;
  final VoidCallback? onClaim;
  final VoidCallback? onComplete;
  final VoidCallback? onFail;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final statusColor = _taskStatusColor(palette, task.status);
    return Container(
      key: ValueKey('teams_task_card_${task.taskId}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.bgSidebar,
        borderRadius: RuyiRadius.radiusMd,
        border: Border.all(color: palette.borderHairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  task.title,
                  style: RuyiTextStyles.title.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _Badge(
                text: _taskStatusLabel(l10n, task.status),
                color: statusColor,
                background: statusColor.withValues(alpha: 0.12),
              ),
            ],
          ),
          if (task.description.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              task.description,
              style: RuyiTextStyles.bodySmall.copyWith(
                color: palette.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            task.ownerSessionId.isNotEmpty
                ? l10n.teamsOwnerLabel(task.ownerSessionId)
                : task.creatorSessionId,
            style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
          ),
          if (task.summary.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              task.summary,
              style: RuyiTextStyles.bodySmall.copyWith(
                color: palette.textSecondary,
              ),
            ),
          ],
          if (task.status == 'open') ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Tooltip(
                  message: l10n.teamsClaimSessionLabel,
                  child: Semantics(
                    label: l10n.teamsClaimSessionLabel,
                    child: SizedBox(
                      width: 220,
                      child: _LabeledDropdown(
                        key: ValueKey('teams_claim_dropdown_${task.taskId}'),
                        value: claimSessionId.isEmpty ? null : claimSessionId,
                        items: [
                          for (final id in memberIds)
                            DropdownMenuItem(
                              value: id,
                              child: Text(id, overflow: TextOverflow.ellipsis),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) onClaimSessionChanged(v);
                        },
                      ),
                    ),
                  ),
                ),
                Tooltip(
                  message: l10n.teamsClaimAction,
                  child: FilledButton.tonal(
                    key: ValueKey('teams_claim_button_${task.taskId}'),
                    onPressed: busy ? null : onClaim,
                    child: Text(l10n.teamsClaimAction),
                  ),
                ),
              ],
            ),
          ],
          if (task.status == 'claimed') ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                Tooltip(
                  message: l10n.teamsCompleteAction,
                  child: FilledButton.tonal(
                    key: ValueKey('teams_complete_button_${task.taskId}'),
                    onPressed: busy ? null : onComplete,
                    child: Text(l10n.teamsCompleteAction),
                  ),
                ),
                Tooltip(
                  message: l10n.teamsFailAction,
                  child: OutlinedButton(
                    key: ValueKey('teams_fail_button_${task.taskId}'),
                    onPressed: busy ? null : onFail,
                    child: Text(l10n.teamsFailAction),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _LabeledDropdown extends StatelessWidget {
  const _LabeledDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String? value;
  final List<DropdownMenuItem<String>> items;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: palette.bgCanvas,
        borderRadius: RuyiRadius.radiusMd,
        border: Border.all(color: palette.borderHairline),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          items: items,
          onChanged: onChanged,
          style: RuyiTextStyles.bodySmall.copyWith(color: palette.textPrimary),
        ),
      ),
    );
  }
}

class _MessagesPanel extends StatelessWidget {
  const _MessagesPanel({
    required this.detail,
    required this.controller,
    required this.messageFrom,
    required this.defaultFrom,
    required this.messageTo,
    required this.onFromChanged,
    required this.onToChanged,
    required this.onInputChanged,
    required this.onSend,
    required this.sending,
  });

  final TeamDetail detail;
  final TextEditingController controller;
  final String? messageFrom;
  final String? defaultFrom;
  final String messageTo;
  final ValueChanged<String?> onFromChanged;
  final ValueChanged<String?> onToChanged;
  final ValueChanged<String> onInputChanged;
  final VoidCallback onSend;
  final bool sending;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final ids = [for (final m in detail.members) m.sessionId];
    final effectiveFrom = messageFrom != null && ids.contains(messageFrom)
        ? messageFrom
        : (defaultFrom ?? (ids.isNotEmpty ? ids.first : null));
    final effectiveTo = messageTo == '*' || ids.contains(messageTo)
        ? messageTo
        : '*';
    final canSend =
        controller.text.trim().isNotEmpty && effectiveFrom != null && !sending;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: detail.messages.isEmpty
              ? Center(
                  child: Text(
                    l10n.teamsEmptyMessages,
                    style: RuyiTextStyles.bodySmall.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  itemCount: detail.messages.length,
                  itemBuilder: (context, i) {
                    final m = detail.messages[i];
                    final toLabel = m.toSessionId == '*'
                        ? l10n.teamsBroadcast
                        : m.toSessionId;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: palette.bgSidebar,
                        borderRadius: RuyiRadius.radiusMd,
                        border: Border.all(color: palette.borderHairline),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${m.fromSessionId} → $toLabel',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: RuyiTextStyles.caption.copyWith(
                                    color: palette.accent,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Text(
                                _formatTeamsTime(m.createdAt),
                                style: RuyiTextStyles.micro.copyWith(
                                  color: palette.textMuted,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            m.body,
                            style: RuyiTextStyles.bodySmall.copyWith(
                              color: palette.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        Divider(height: 1, color: palette.borderHairline),
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  SizedBox(
                    width: 210,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.teamsFromLabel,
                          style: RuyiTextStyles.micro.copyWith(
                            color: palette.textMuted,
                          ),
                        ),
                        const SizedBox(height: 4),
                        _LabeledDropdown(
                          key: const ValueKey('teams_message_from_dropdown'),
                          value: effectiveFrom,
                          items: [
                            for (final id in ids)
                              DropdownMenuItem(
                                value: id,
                                child: Text(
                                  id,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: onFromChanged,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 210,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.teamsToLabel,
                          style: RuyiTextStyles.micro.copyWith(
                            color: palette.textMuted,
                          ),
                        ),
                        const SizedBox(height: 4),
                        _LabeledDropdown(
                          key: const ValueKey('teams_message_to_dropdown'),
                          value: effectiveTo,
                          items: [
                            DropdownMenuItem(
                              value: '*',
                              child: Text(l10n.teamsBroadcast),
                            ),
                            for (final id in ids)
                              DropdownMenuItem(
                                value: id,
                                child: Text(
                                  id,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: onToChanged,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('teams_message_input'),
                      controller: controller,
                      onChanged: onInputChanged,
                      minLines: 1,
                      maxLines: 4,
                      decoration: InputDecoration(
                        hintText: l10n.teamsMessageHint,
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: l10n.teamsSendAction,
                    child: FilledButton(
                      key: const ValueKey('teams_send_message_button'),
                      onPressed: canSend ? onSend : null,
                      child: Text(l10n.teamsSendAction),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
