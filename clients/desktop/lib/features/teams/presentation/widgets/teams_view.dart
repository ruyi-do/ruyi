import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../workbench/domain/entities/workbench_entities.dart';
import '../../../workbench/presentation/bloc/workbench_bloc.dart';
import '../../../workbench/presentation/bloc/workbench_state.dart';
import '../../data/teams_repository.dart';

part 'teams_view_dialogs.dart';
part 'teams_view_members.dart';
part 'teams_view_panels.dart';

enum _TeamsTab { tasks, messages, members }

class TeamsView extends StatefulWidget {
  const TeamsView({
    super.key,
    this.client,
    this.repository,
    this.sessions,
    this.activeSessionId,
    this.active = true,
    this.pollingInterval = const Duration(seconds: 6),
    this.onClose,
  });

  final RuyiApiClient? client;
  final TeamsRepository? repository;
  final List<SessionEntity>? sessions;
  final String? activeSessionId;

  /// Whether the Teams panel is currently visible in the workbench.
  final bool active;

  /// Automatic detail polling interval; Duration.zero disables polling.
  final Duration pollingInterval;
  final VoidCallback? onClose;

  @override
  State<TeamsView> createState() => _TeamsViewState();
}

class _TeamsViewState extends State<TeamsView> {
  TeamsRepository? _repo;
  Timer? _pollTimer;
  bool _autoRefresh = true;

  List<TeamSummary> _teams = const <TeamSummary>[];
  bool _loadingTeams = true;
  String? _teamsError;
  String? _selectedTeamId;

  TeamDetail? _detail;
  bool _loadingDetail = false;
  bool _silentLoadingDetail = false;
  int _detailSeq = 0;
  String? _detailError;

  _TeamsTab _tab = _TeamsTab.tasks;
  String _taskFilter = 'all';
  final Map<String, String> _claimSelections = <String, String>{};

  final TextEditingController _messageCtrl = TextEditingController();
  String? _messageFrom;
  String _messageTo = '*';
  bool _sendingMessage = false;
  bool _actionBusy = false;

  @override
  void initState() {
    super.initState();
    _repo = _resolveRepository();
    _syncPolling();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadTeams());
    });
  }

  TeamsRepository? _resolveRepository() {
    if (widget.repository != null) return widget.repository;
    if (widget.client != null) return TeamsRepository(client: widget.client!);
    try {
      return TeamsRepository(
        client: sl<RuyiApiClientManager>().requireClient(),
      );
    } on Object {
      return null;
    }
  }

  @override
  void didUpdateWidget(covariant TeamsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository ||
        oldWidget.client != widget.client) {
      _repo = _resolveRepository();
    }
    if (oldWidget.active != widget.active ||
        oldWidget.pollingInterval != widget.pollingInterval) {
      _syncPolling();
      if (widget.active) {
        unawaited(_loadTeams());
      }
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _messageCtrl.dispose();
    super.dispose();
  }

  void _syncPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (!widget.active || !_autoRefresh) return;
    if (widget.pollingInterval <= Duration.zero) return;
    _pollTimer = Timer.periodic(widget.pollingInterval, (_) {
      if (!mounted || !widget.active || !_autoRefresh) return;
      if (_selectedTeamId != null &&
          !_loadingDetail &&
          !_silentLoadingDetail &&
          !_actionBusy) {
        unawaited(_loadDetail(silent: true));
      }
    });
  }

  WorkbenchState? _watchWorkbench() {
    try {
      return context.watch<WorkbenchBloc>().state;
    } on Object {
      return null;
    }
  }

  WorkbenchState? _readWorkbench() {
    try {
      return context.read<WorkbenchBloc>().state;
    } on Object {
      return null;
    }
  }

  String? _currentSessionId(WorkbenchState? wb) =>
      widget.activeSessionId ?? wb?.activeSessionId;

  List<String> _candidateSessions(WorkbenchState? wb) {
    final out = <String>[];
    final seen = <String>{};
    void add(String? raw) {
      final id = (raw ?? '').trim();
      if (id.isEmpty || id.startsWith(kTeamSessionPrefix)) return;
      if (seen.add(id)) out.add(id);
    }

    final list = widget.sessions ?? wb?.sessions ?? const <SessionEntity>[];
    for (final s in list) {
      add(s.sessionId);
    }
    add(_currentSessionId(wb));
    return out;
  }

  List<String> _memberIds(TeamDetail? d) {
    if (d == null) return const <String>[];
    return [
      for (final m in d.members)
        if (m.sessionId.isNotEmpty) m.sessionId,
    ];
  }

  String? _preferredMemberSession(TeamDetail d, WorkbenchState? wb) {
    final ids = _memberIds(d);
    final cur = _currentSessionId(wb);
    if (cur != null && ids.contains(cur)) return cur;
    if (ids.contains(d.team.ownerSessionId)) return d.team.ownerSessionId;
    return ids.isEmpty ? null : ids.first;
  }

  Future<void> _loadTeams() async {
    final repo = _repo ?? _resolveRepository();
    if (repo == null) {
      if (!mounted) return;
      setState(() {
        _loadingTeams = false;
        _teamsError = context.l10n.teamsLoadFailed;
      });
      return;
    }
    _repo = repo;
    if (!mounted) return;
    setState(() {
      _loadingTeams = true;
      if (_teams.isEmpty) _teamsError = null;
    });
    try {
      final teams = await repo.listTeams();
      if (!mounted) return;
      String? nextSelected = _selectedTeamId;
      if (nextSelected != null && !teams.any((t) => t.teamId == nextSelected)) {
        nextSelected = null;
      }
      if (nextSelected == null && teams.isNotEmpty) {
        nextSelected = teams.first.teamId;
      }
      final prevSelected = _selectedTeamId;
      setState(() {
        _teams = teams;
        _teamsError = null;
        _loadingTeams = false;
        _selectedTeamId = nextSelected;
        if (nextSelected != prevSelected) {
          _detail = null;
          _detailError = null;
        }
      });
      if (nextSelected != null) {
        await _loadDetail();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingTeams = false;
        _teamsError = '${context.l10n.teamsLoadFailed}: $e';
      });
    }
  }

  Future<void> _selectTeam(String teamId) async {
    if (_selectedTeamId == teamId && _detail != null) return;
    setState(() {
      _selectedTeamId = teamId;
      _detail = null;
      _detailError = null;
    });
    await _loadDetail();
  }

  Future<void> _loadDetail({bool silent = false}) async {
    final id = _selectedTeamId;
    final repo = _repo;
    if (id == null || repo == null) return;
    final seq = ++_detailSeq;
    if (silent) {
      _silentLoadingDetail = true;
    } else {
      setState(() {
        _loadingDetail = true;
        if (_detail == null) _detailError = null;
      });
    }
    try {
      final d = await repo.getTeam(id);
      if (!mounted || _selectedTeamId != id || seq != _detailSeq) return;
      setState(() {
        _detail = d;
        _detailError = null;
        _loadingDetail = false;
      });
    } catch (e) {
      if (!mounted || _selectedTeamId != id || seq != _detailSeq) return;
      setState(() {
        _loadingDetail = false;
        if (_detail == null || !silent) {
          _detailError = '${context.l10n.teamsDetailLoadFailed}: $e';
        }
      });
    } finally {
      if (seq == _detailSeq) {
        _silentLoadingDetail = false;
      }
    }
  }

  void _refreshState(VoidCallback fn) => setState(fn);

  void _showError(Object e) {
    if (!mounted) return;
    RuyiToast.show(
      context,
      context.l10n.teamsActionFailed('$e'),
      kind: RuyiToastKind.error,
    );
  }

  Future<void> _runAction(Future<void> Function() action) async {
    if (_actionBusy) return;
    setState(() => _actionBusy = true);
    try {
      await action();
      await _loadDetail(silent: true);
    } catch (e) {
      _showError(e);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _openCreateTeamDialog() async {
    final wb = _readWorkbench();
    final candidates = _candidateSessions(wb);
    final ownerDefault = candidates.contains(_currentSessionId(wb))
        ? _currentSessionId(wb)!
        : (candidates.isNotEmpty ? candidates.first : '');
    final result = await showDialog<_NewTeamDraft>(
      context: context,
      builder: (_) => _NewTeamDialog(
        candidateSessions: candidates,
        initialOwnerSessionId: ownerDefault,
      ),
    );
    if (result == null || !mounted) return;
    final repo = _repo;
    if (repo == null) {
      _showError(StateError(context.l10n.teamsLoadFailed));
      return;
    }
    setState(() => _actionBusy = true);
    try {
      final created = await repo.createTeam(
        name: result.name,
        description: result.description,
        ownerSessionId: result.ownerSessionId,
      );
      if (!mounted) return;
      setState(() {
        _selectedTeamId = created.team.teamId;
        _detail = null;
        _detailError = null;
      });
      await _loadTeams();
    } catch (e) {
      _showError(e);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _openCreateTaskDialog(TeamDetail detail) async {
    final wb = _readWorkbench();
    final memberIds = _memberIds(detail);
    final defaultCreator = _preferredMemberSession(detail, wb) ?? '';
    final result = await showDialog<_NewTaskDraft>(
      context: context,
      builder: (_) => _NewTaskDialog(
        memberIds: memberIds,
        initialCreatorSessionId: defaultCreator,
      ),
    );
    if (result == null || !mounted) return;
    final repo = _repo;
    if (repo == null) return;
    await _runAction(
      () => repo.createTask(
        teamId: detail.team.teamId,
        creatorSessionId: result.creatorSessionId,
        title: result.title,
        description: result.description,
      ),
    );
  }

  Future<void> _claimTask(
    TeamDetail detail,
    TeamTask task,
    String sessionId,
  ) async {
    if (sessionId.trim().isEmpty) return;
    final repo = _repo;
    if (repo == null) return;
    await _runAction(
      () => repo.claimTask(
        teamId: detail.team.teamId,
        taskId: task.taskId,
        sessionId: sessionId,
      ),
    );
  }

  Future<void> _finishTaskDialog(
    TeamDetail detail,
    TeamTask task, {
    required bool complete,
  }) async {
    final summary = await showDialog<String>(
      context: context,
      builder: (_) => _TaskSummaryDialog(complete: complete),
    );
    if (summary == null || !mounted) return;
    final repo = _repo;
    if (repo == null) return;
    // Host FinishTask requires sessionId to match the current task owner.
    final owner = task.ownerSessionId;
    if (complete) {
      await _runAction(
        () => repo.completeTask(
          teamId: detail.team.teamId,
          taskId: task.taskId,
          sessionId: owner,
          summary: summary,
        ),
      );
    } else {
      await _runAction(
        () => repo.failTask(
          teamId: detail.team.teamId,
          taskId: task.taskId,
          sessionId: owner,
          summary: summary,
        ),
      );
    }
  }

  Future<void> _openAddMemberDialog(TeamDetail detail) async {
    final wb = _readWorkbench();
    final candidates = _candidateSessions(wb);
    final existing = _memberIds(detail).toSet();
    final nonMemberCandidates = [
      for (final id in candidates)
        if (!existing.contains(id)) id,
    ];
    final result = await showDialog<_NewMemberDraft>(
      context: context,
      builder: (_) => _AddMemberDialog(
        candidateSessions: nonMemberCandidates,
        isAlreadyMember: existing.contains,
      ),
    );
    if (result == null || !mounted) return;
    final repo = _repo;
    if (repo == null) return;
    await _runAction(
      () => repo.addMember(
        teamId: detail.team.teamId,
        sessionId: result.sessionId,
        role: result.role,
      ),
    );
  }

  Future<void> _sendMessage(TeamDetail detail) async {
    final body = _messageCtrl.text.trim();
    final ids = _memberIds(detail);
    final from = (_messageFrom != null && ids.contains(_messageFrom))
        ? _messageFrom!
        : (_preferredMemberSession(detail, _readWorkbench()) ?? '');
    final to = (_messageTo == '*' || ids.contains(_messageTo))
        ? _messageTo
        : '*';
    if (body.isEmpty || from.isEmpty || _sendingMessage) return;
    final repo = _repo;
    if (repo == null) return;
    setState(() => _sendingMessage = true);
    try {
      await repo.sendMessage(
        teamId: detail.team.teamId,
        fromSessionId: from,
        toSessionId: to,
        body: body,
      );
      if (!mounted) return;
      if (_selectedTeamId == detail.team.teamId) {
        _messageCtrl.clear();
        setState(() {});
      }
      await _loadDetail(silent: true);
    } catch (e) {
      _showError(e);
    } finally {
      if (mounted) setState(() => _sendingMessage = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final wb = _watchWorkbench();
    return Material(
      color: palette.bgCanvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTopBar(context, palette, l10n),
          Divider(height: 1, color: palette.borderHairline),
          Expanded(
            child: _teamsError != null && _teams.isEmpty && !_loadingTeams
                ? _TeamsErrorState(
                    message: _teamsError!,
                    buttonKey: const ValueKey('teams_retry_list_button'),
                    onRetry: () => _loadTeams(),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final leftWidth = constraints.maxWidth < 720
                          ? 200.0
                          : 240.0;
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: leftWidth,
                            child: _buildTeamList(context),
                          ),
                          VerticalDivider(
                            width: 1,
                            color: palette.borderHairline,
                          ),
                          Expanded(child: _buildDetailArea(context, wb)),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    RuyiPalette palette,
    AppLocalizations l10n,
  ) {
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      color: palette.bgSidebar,
      child: Row(
        children: [
          HugeIcon(icon: RuyiIcons.checklist, size: 18, color: palette.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.teamsTitle,
              overflow: TextOverflow.ellipsis,
              style: RuyiTextStyles.section.copyWith(
                color: palette.textPrimary,
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('teams_refresh_button'),
            tooltip: l10n.refreshAction,
            onPressed: () => _loadTeams(),
            icon: HugeIcon(
              icon: RuyiIcons.refresh,
              size: 17,
              color: palette.textSecondary,
            ),
          ),
          Tooltip(
            message: l10n.teamsToggleAutoRefresh,
            child: Semantics(
              button: true,
              toggled: _autoRefresh,
              label: l10n.teamsToggleAutoRefresh,
              child: InkWell(
                key: const ValueKey('teams_auto_refresh_button'),
                onTap: () {
                  setState(() => _autoRefresh = !_autoRefresh);
                  _syncPolling();
                },
                borderRadius: RuyiRadius.radiusMd,
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: _autoRefresh
                        ? palette.accentSoft
                        : Colors.transparent,
                    borderRadius: RuyiRadius.radiusMd,
                  ),
                  child: Center(
                    child: HugeIcon(
                      icon: RuyiIcons.timer,
                      size: 17,
                      color: _autoRefresh ? palette.accent : palette.textMuted,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            key: const ValueKey('teams_new_team_button'),
            onPressed: _actionBusy ? null : _openCreateTeamDialog,
            icon: const HugeIcon(icon: RuyiIcons.add, size: 15),
            label: Text(l10n.teamsNewTeam),
          ),
          if (widget.onClose != null) ...[
            const SizedBox(width: 8),
            IconButton(
              tooltip: l10n.close,
              onPressed: widget.onClose,
              icon: HugeIcon(
                icon: RuyiIcons.close,
                size: 17,
                color: palette.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTeamList(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    if (_loadingTeams && _teams.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_teams.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              HugeIcon(
                icon: RuyiIcons.checklist,
                size: 28,
                color: palette.textMuted,
              ),
              const SizedBox(height: 12),
              Text(
                l10n.teamsEmptyTitle,
                textAlign: TextAlign.center,
                style: RuyiTextStyles.title.copyWith(
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.teamsEmptyHint,
                textAlign: TextAlign.center,
                style: RuyiTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                key: const ValueKey('teams_empty_new_team_button'),
                onPressed: _openCreateTeamDialog,
                icon: const HugeIcon(icon: RuyiIcons.add, size: 14),
                label: Text(l10n.teamsNewTeam),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(8),
      itemCount: _teams.length,
      itemBuilder: (context, index) {
        final t = _teams[index];
        final selected = t.teamId == _selectedTeamId;
        return Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Material(
            color: selected ? palette.accentSoft : Colors.transparent,
            borderRadius: RuyiRadius.radiusMd,
            child: InkWell(
              key: ValueKey('teams_list_item_${t.teamId}'),
              onTap: () => _selectTeam(t.teamId),
              borderRadius: RuyiRadius.radiusMd,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.name.isEmpty ? t.teamId : t.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.bodySmall.copyWith(
                        fontWeight: FontWeight.w600,
                        color: selected ? palette.accent : palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      t.teamId,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.caption.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDetailArea(BuildContext context, WorkbenchState? wb) {
    final l10n = context.l10n;
    final id = _selectedTeamId;
    if (id == null) {
      return _TeamsPlaceholder(message: l10n.teamsSelectHint);
    }
    final detail = _detail;
    if (detail == null && _loadingDetail) {
      return const Center(child: CircularProgressIndicator());
    }
    if (detail == null && _detailError != null) {
      return _TeamsErrorState(
        message: _detailError!,
        buttonKey: const ValueKey('teams_retry_detail_button'),
        onRetry: () => _loadDetail(),
      );
    }
    if (detail == null) {
      return _TeamsPlaceholder(message: l10n.teamsSelectHint);
    }
    return _buildLoadedDetail(context, wb, detail);
  }
}

class _TeamsPlaceholder extends StatelessWidget {
  const _TeamsPlaceholder({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: RuyiTextStyles.bodySmall.copyWith(
            color: palette.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _TeamsErrorState extends StatelessWidget {
  const _TeamsErrorState({
    required this.message,
    required this.buttonKey,
    required this.onRetry,
  });

  final String message;
  final Key buttonKey;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(icon: RuyiIcons.warning, size: 28, color: palette.error),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: RuyiTextStyles.bodySmall.copyWith(
                  color: palette.textPrimary,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Tooltip(
              message: context.l10n.retry,
              child: OutlinedButton(
                key: buttonKey,
                onPressed: onRetry,
                child: Text(context.l10n.retry),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
