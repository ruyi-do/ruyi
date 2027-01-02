part of 'teams_view.dart';

typedef _NewTeamDraft = ({
  String name,
  String description,
  String ownerSessionId,
});
typedef _NewTaskDraft = ({
  String title,
  String description,
  String creatorSessionId,
});
typedef _NewMemberDraft = ({String sessionId, String role});

class _NewTeamDialog extends StatefulWidget {
  const _NewTeamDialog({
    required this.candidateSessions,
    required this.initialOwnerSessionId,
  });

  final List<String> candidateSessions;
  final String initialOwnerSessionId;

  @override
  State<_NewTeamDialog> createState() => _NewTeamDialogState();
}

class _NewTeamDialogState extends State<_NewTeamDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  late String _owner = widget.initialOwnerSessionId;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameCtrl.text.trim();
    final l10n = context.l10n;
    if (name.isEmpty) {
      setState(() => _error = l10n.teamsTeamNameRequired);
      return;
    }
    if (_owner.trim().isEmpty) {
      setState(() => _error = l10n.teamsSessionIdRequired);
      return;
    }
    Navigator.of(context).pop((
      name: name,
      description: _descCtrl.text,
      ownerSessionId: _owner.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.teamsNewTeam),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('teams_dialog_name_input'),
              controller: _nameCtrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: l10n.teamsTeamNameLabel,
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('teams_dialog_desc_input'),
              controller: _descCtrl,
              decoration: InputDecoration(
                labelText: l10n.teamsDescriptionLabel,
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            if (widget.candidateSessions.isNotEmpty) ...[
              Semantics(
                label: l10n.teamsOwnerSessionLabel,
                child: _LabeledDropdown(
                  key: const ValueKey('teams_dialog_owner_dropdown'),
                  value: widget.candidateSessions.contains(_owner)
                      ? _owner
                      : null,
                  items: [
                    for (final id in widget.candidateSessions)
                      DropdownMenuItem(
                        value: id,
                        child: Text(id, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _owner = v);
                  },
                ),
              ),
            ] else
              TextField(
                key: const ValueKey('teams_dialog_owner_input'),
                onChanged: (v) => _owner = v,
                decoration: InputDecoration(
                  labelText: l10n.teamsOwnerSessionLabel,
                  isDense: true,
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: RuyiTextStyles.caption.copyWith(
                  color: context.palette.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('teams_dialog_confirm_button'),
          onPressed: _submit,
          child: Text(l10n.teamsNewTeam),
        ),
      ],
    );
  }
}

class _NewTaskDialog extends StatefulWidget {
  const _NewTaskDialog({
    required this.memberIds,
    required this.initialCreatorSessionId,
  });

  final List<String> memberIds;
  final String initialCreatorSessionId;

  @override
  State<_NewTaskDialog> createState() => _NewTaskDialogState();
}

class _NewTaskDialogState extends State<_NewTaskDialog> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  late String _creator = widget.initialCreatorSessionId;
  String? _error;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _titleCtrl.text.trim();
    final l10n = context.l10n;
    if (title.isEmpty) {
      setState(() => _error = l10n.teamsTaskTitleRequired);
      return;
    }
    if (_creator.isEmpty) {
      setState(() => _error = l10n.teamsSessionIdRequired);
      return;
    }
    Navigator.of(context).pop((
      title: title,
      description: _descCtrl.text,
      creatorSessionId: _creator,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final creatorValue = widget.memberIds.contains(_creator)
        ? _creator
        : (widget.memberIds.isNotEmpty ? widget.memberIds.first : null);
    return AlertDialog(
      title: Text(l10n.teamsNewTask),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('teams_dialog_title_input'),
              controller: _titleCtrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: l10n.teamsTaskTitleLabel,
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('teams_dialog_desc_input'),
              controller: _descCtrl,
              decoration: InputDecoration(
                labelText: l10n.teamsDescriptionLabel,
                isDense: true,
              ),
            ),
            if (creatorValue != null) ...[
              const SizedBox(height: 12),
              Semantics(
                label: l10n.teamsCreatorLabel,
                child: _LabeledDropdown(
                  value: creatorValue,
                  items: [
                    for (final id in widget.memberIds)
                      DropdownMenuItem(
                        value: id,
                        child: Text(id, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _creator = v);
                  },
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: RuyiTextStyles.caption.copyWith(
                  color: context.palette.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('teams_dialog_confirm_button'),
          onPressed: _submit,
          child: Text(l10n.createAction),
        ),
      ],
    );
  }
}

class _TaskSummaryDialog extends StatefulWidget {
  const _TaskSummaryDialog({required this.complete});
  final bool complete;

  @override
  State<_TaskSummaryDialog> createState() => _TaskSummaryDialogState();
}

class _TaskSummaryDialogState extends State<_TaskSummaryDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(
        widget.complete ? l10n.teamsCompleteAction : l10n.teamsFailAction,
      ),
      content: SizedBox(
        width: 420,
        child: TextField(
          key: const ValueKey('teams_dialog_summary_input'),
          controller: _ctrl,
          minLines: 3,
          maxLines: 6,
          decoration: InputDecoration(
            labelText: widget.complete
                ? l10n.teamsSummaryLabel
                : l10n.teamsFailReasonLabel,
            isDense: true,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('teams_dialog_confirm_button'),
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

class _AddMemberDialog extends StatefulWidget {
  const _AddMemberDialog({
    required this.candidateSessions,
    required this.isAlreadyMember,
  });

  final List<String> candidateSessions;
  final bool Function(String sessionId) isAlreadyMember;

  @override
  State<_AddMemberDialog> createState() => _AddMemberDialogState();
}

class _AddMemberDialogState extends State<_AddMemberDialog> {
  late final TextEditingController _sessionCtrl = TextEditingController(
    text: widget.candidateSessions.isNotEmpty
        ? widget.candidateSessions.first
        : '',
  );
  final TextEditingController _roleCtrl = TextEditingController(text: 'member');
  String? _error;

  @override
  void dispose() {
    _sessionCtrl.dispose();
    _roleCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final sid = _sessionCtrl.text.trim();
    final l10n = context.l10n;
    if (sid.isEmpty) {
      setState(() => _error = l10n.teamsSessionIdRequired);
      return;
    }
    if (widget.isAlreadyMember(sid)) {
      setState(() => _error = l10n.teamsMemberAlreadyExists);
      return;
    }
    Navigator.of(context).pop((
      sessionId: sid,
      role: _roleCtrl.text.trim().isEmpty ? 'member' : _roleCtrl.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.teamsAddMember),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.candidateSessions.isNotEmpty) ...[
              _LabeledDropdown(
                value: widget.candidateSessions.contains(_sessionCtrl.text)
                    ? _sessionCtrl.text
                    : null,
                items: [
                  for (final id in widget.candidateSessions)
                    DropdownMenuItem(
                      value: id,
                      child: Text(id, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _sessionCtrl.text = v);
                },
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              key: const ValueKey('teams_dialog_session_input'),
              controller: _sessionCtrl,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: l10n.teamsSessionIdLabel,
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('teams_dialog_role_input'),
              controller: _roleCtrl,
              decoration: InputDecoration(
                labelText: l10n.teamsRoleLabel,
                isDense: true,
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: RuyiTextStyles.caption.copyWith(
                  color: context.palette.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('teams_dialog_confirm_button'),
          onPressed: _submit,
          child: Text(l10n.teamsAddMember),
        ),
      ],
    );
  }
}
