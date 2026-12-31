import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../domain/entities/workbench_entities.dart';
import '../../domain/repositories/workbench_repository.dart';
import '../models/workbench_dtos.dart';

class WorkbenchRepositoryImpl implements WorkbenchRepository {
  WorkbenchRepositoryImpl({required this._apiManager});

  final RuyiApiClientManager _apiManager;

  @override
  Future<({String defaultModel, List<ProviderEntity> providers})> listProviders() async {
    final data = await _apiManager.requireClient().requestJson('GET', '/providers');
    final raw = data['providers'] as List<dynamic>? ?? const [];
    return (
      defaultModel: (data['defaultModel'] as String?) ?? '',
      providers: raw
          .whereType<Map>()
          .map((e) => WorkbenchDtos.providerFromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false),
    );
  }

  @override
  Future<({String defaultModel, List<ModelEntity> models})> listModels({String? provider}) async {
    final q = (provider != null && provider.isNotEmpty)
        ? '?provider=${Uri.encodeQueryComponent(provider)}'
        : '';
    final data = await _apiManager.requireClient().requestJson('GET', '/models$q');
    final raw = data['models'] as List<dynamic>? ?? const [];
    return (
      defaultModel: (data['defaultModel'] as String?) ?? '',
      models: raw
          .whereType<Map>()
          .map((e) => WorkbenchDtos.modelFromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false),
    );
  }

  @override
  Future<List<SessionEntity>> listSessions() async {
    final data = await _apiManager
        .requireClient()
        .requestJson('GET', '/sessions?includeArchived=true');
    final raw = data['sessions'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map>()
        .map((e) => WorkbenchDtos.sessionFromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
  }

  @override
  Future<({String sessionId, String mode})> createSession({
    String? sessionId,
    List<String>? workspaceRoots,
    String mode = 'real',
    bool worktree = false,
    String? worktreeBase,
  }) async {
    final data = await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions',
      body: <String, dynamic>{
        if (sessionId != null && sessionId.isNotEmpty) 'sessionId': sessionId,
        if (workspaceRoots != null && workspaceRoots.isNotEmpty)
          'workspaceRoots': workspaceRoots,
        'mode': mode,
        if (worktree) 'worktree': true,
        if (worktree && worktreeBase != null && worktreeBase.isNotEmpty)
          'worktreeBase': worktreeBase,
      },
    );
    return (
      sessionId: (data['sessionId'] as String?) ?? '',
      mode: (data['mode'] as String?) ?? mode,
    );
  }

  @override
  Future<WorktreeStatusEntity> getWorktreeStatus(String sessionId) async {
    final data = await _apiManager.requireClient().requestJson(
      'GET',
      '/sessions/${Uri.encodeComponent(sessionId)}/worktree',
    );
    return WorkbenchDtos.worktreeStatusFromJson(data);
  }

  @override
  Future<List<WorktreeStatusEntity>> listWorktrees() async {
    final data = await _apiManager.requireClient().requestJson('GET', '/worktrees');
    final raw = data['worktrees'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map>()
        .map((e) => WorkbenchDtos.worktreeStatusFromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
  }

  @override
  Future<void> removeWorktree(String sessionId, {bool force = false}) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/worktree/remove',
      body: <String, dynamic>{'force': force},
    );
  }

  @override
  Future<({String commit, String branch})> commitWorkspace(
    String sessionId, {
    required String message,
    List<String>? paths,
  }) async {
    final data = await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/git/commit',
      body: <String, dynamic>{
        'message': message,
        if (paths != null && paths.isNotEmpty) 'paths': paths,
      },
      timeout: const Duration(seconds: 60),
    );
    return (
      commit: (data['commit'] as String?) ?? '',
      branch: (data['branch'] as String?) ?? '',
    );
  }

  @override
  Future<({String commit, String baseBranch})> mergeWorktree(
    String sessionId, {
    String? message,
  }) async {
    final data = await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/worktree/merge',
      body: <String, dynamic>{
        if (message != null && message.trim().isNotEmpty) 'message': message.trim(),
      },
      timeout: const Duration(seconds: 60),
    );
    return (
      commit: (data['commit'] as String?) ?? '',
      baseBranch: (data['baseBranch'] as String?) ?? '',
    );
  }

  @override
  Future<void> resumeSession(String sessionId) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/resume',
    );
  }

  @override
  Future<({String childId, int copiedEvents})> forkSession(
    String sessionId, {
    int? upToSeq,
  }) async {
    final data = await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/fork',
      body: <String, dynamic>{'upToSeq': ?upToSeq},
    );
    return (
      childId: (data['childId'] as String?) ?? '',
      copiedEvents: (data['copiedEvents'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<void> archiveSession(
    String sessionId, {
    bool archived = true,
    bool cleanupWorktree = false,
  }) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/archive',
      body: <String, dynamic>{
        'archived': archived,
        if (cleanupWorktree) 'cleanupWorktree': true,
      },
    );
  }

  @override
  Future<void> deleteSession(String sessionId, {bool cleanupWorktree = false}) async {
    final suffix = cleanupWorktree ? '?cleanupWorktree=true' : '';
    await _apiManager.requireClient().requestJson(
      'DELETE',
      '/sessions/${Uri.encodeComponent(sessionId)}$suffix',
    );
  }

  @override
  Future<void> interruptSession(String sessionId) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/interrupt',
    );
  }

  @override
  Future<void> compactSession(String sessionId) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/control',
      body: const <String, dynamic>{'control': 'compact'},
    );
  }

  @override
  Future<void> prompt(
    String sessionId, {
    required String text,
    String delivery = 'steer',
    List<WorkbenchAttachment> attachments = const <WorkbenchAttachment>[],
  }) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/prompt',
      body: <String, dynamic>{
        'text': text,
        'delivery': delivery,
        if (attachments.isNotEmpty)
          'attachments': attachments.map((a) => a.toJson()).toList(growable: false),
      },
    );
  }

  @override
  Future<void> setMode(
    String sessionId, {
    String? preset,
    String? approval,
    String? route,
    String? thinking,
  }) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/mode',
      body: <String, dynamic>{
        'preset': ?preset,
        'approval': ?approval,
        'route': ?route,
        'thinking': ?thinking,
      },
    );
  }

  @override
  Future<void> renameSession(String sessionId, String title) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/rename',
      body: <String, dynamic>{'title': title},
    );
  }

  @override
  Future<PolicyEntity> getPolicy(String sessionId) async {
    final data = await _apiManager.requireClient().requestJson(
      'GET',
      '/sessions/${Uri.encodeComponent(sessionId)}/policy',
    );
    return WorkbenchDtos.policyFromJson(data);
  }

  @override
  Future<void> removeRule(String sessionId, String ruleId) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/rules/${Uri.encodeComponent(ruleId)}/remove',
    );
  }

  @override
  Future<List<ApprovalEntity>> listApprovals(String sessionId) async {
    final data = await _apiManager.requireClient().requestJson(
      'GET',
      '/sessions/${Uri.encodeComponent(sessionId)}/approvals',
    );
    final raw = data['approvals'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map>()
        .map((e) => WorkbenchDtos.approvalFromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
  }

  @override
  Future<void> respondApproval(
    String sessionId,
    String approvalId, {
    required String decision,
    RuleEntity? savedRule,
  }) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/approvals/${Uri.encodeComponent(approvalId)}/respond',
      body: <String, dynamic>{
        'decision': decision,
        if (savedRule != null) 'savedRule': WorkbenchDtos.ruleToJson(savedRule),
      },
    );
  }

  @override
  Future<List<QuestionEntity>> listQuestions(String sessionId) async {
    final data = await _apiManager.requireClient().requestJson(
      'GET',
      '/sessions/${Uri.encodeComponent(sessionId)}/questions',
    );
    final raw = data['questions'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map>()
        .map((e) => WorkbenchDtos.questionFromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
  }

  @override
  Future<void> answerQuestion(String sessionId, String questionId, Object answer) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/questions/${Uri.encodeComponent(questionId)}/answer',
      body: <String, dynamic>{'answer': answer},
    );
  }

  @override
  Future<List<SnapshotEntity>> listSnapshots(String sessionId) async {
    final data = await _apiManager.requireClient().requestJson(
      'GET',
      '/sessions/${Uri.encodeComponent(sessionId)}/snapshots',
    );
    final raw = data['snapshots'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map>()
        .map((e) => WorkbenchDtos.snapshotFromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
  }

  @override
  Future<SnapshotDiffEntity> getSnapshotDiff(
    String sessionId, {
    String? fromSnapshotId,
    String? toSnapshotId,
    String? scope,
  }) async {
    final query = Uri(
      queryParameters: <String, String>{
        if (fromSnapshotId != null && fromSnapshotId.isNotEmpty) 'from': fromSnapshotId,
        if (toSnapshotId != null && toSnapshotId.isNotEmpty) 'to': toSnapshotId,
        if (scope != null && scope.isNotEmpty) 'scope': scope,
      },
    ).query;
    final data = await _apiManager.requireClient().requestJson(
      'GET',
      '/sessions/${Uri.encodeComponent(sessionId)}/snapshots/diff?$query',
      timeout: const Duration(seconds: 60),
    );
    return WorkbenchDtos.snapshotDiffFromJson(data);
  }

  @override
  Future<List<RevertEntity>> listReverts(String sessionId) async {
    final data = await _apiManager.requireClient().requestJson(
      'GET',
      '/sessions/${Uri.encodeComponent(sessionId)}/reverts',
    );
    final raw = data['reverts'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map>()
        .map((e) => WorkbenchDtos.revertFromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
  }

  @override
  Future<void> stageRevert(
    String sessionId, {
    int? targetSeq,
    String? snapshotId,
    List<String>? paths,
  }) async {
    if (targetSeq == null && (snapshotId == null || snapshotId.isEmpty)) {
      throw ArgumentError('stageRevert requires either targetSeq or snapshotId');
    }
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/revert/stage',
      body: <String, dynamic>{
        'targetSeq': ?targetSeq,
        if (snapshotId != null && snapshotId.isNotEmpty) 'snapshotId': snapshotId,
        if (paths != null && paths.isNotEmpty) 'paths': paths,
      },
      timeout: const Duration(seconds: 60),
    );
  }

  @override
  Future<void> commitRevert(String sessionId, {int? targetSeq}) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/revert/commit',
      body: <String, dynamic>{'targetSeq': ?targetSeq},
    );
  }

  @override
  Future<void> cancelRevert(String sessionId, {int? targetSeq}) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/revert/cancel',
      body: <String, dynamic>{'targetSeq': ?targetSeq},
    );
  }

  @override
  Future<void> revertHunk(
    String sessionId, {
    required String path,
    required String patch,
  }) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/diff/revert-hunk',
      body: <String, dynamic>{'path': path, 'patch': patch},
      timeout: const Duration(seconds: 60),
    );
  }

  @override
  Future<List<JobEntity>> listJobs(String sessionId) async {
    final data = await _apiManager.requireClient().requestJson(
      'GET',
      '/sessions/${Uri.encodeComponent(sessionId)}/jobs',
    );
    final raw = data['jobs'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map>()
        .map((e) => WorkbenchDtos.jobFromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
  }

  @override
  Future<JobOutputEntity> getJobOutput(
    String sessionId,
    String jobId, {
    int offset = 0,
    int limit = 65536,
  }) async {
    final data = await _apiManager.requireClient().requestJson(
      'GET',
      '/sessions/${Uri.encodeComponent(sessionId)}/jobs/${Uri.encodeComponent(jobId)}/output?offset=$offset&limit=$limit',
    );
    return WorkbenchDtos.jobOutputFromJson(data);
  }

  @override
  Stream<({String event, Map<String, dynamic> data})> subscribeJobOutputStream(
    String sessionId,
    String jobId, {
    int offset = 0,
  }) {
    return _apiManager.requireClient().subscribeSse(
          '/sessions/${Uri.encodeComponent(sessionId)}/jobs/${Uri.encodeComponent(jobId)}/output/stream?offset=$offset',
        );
  }

  @override
  Future<void> sendJobInput(String sessionId, String jobId, String data) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/jobs/${Uri.encodeComponent(jobId)}/input',
      body: <String, dynamic>{'data': data},
    );
  }

  @override
  Future<void> killJob(String sessionId, String jobId) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/jobs/${Uri.encodeComponent(jobId)}/kill',
    );
  }

  @override
  Future<String> exportSessionJsonl(String sessionId, {String format = 'jsonl'}) {
    return _apiManager.requireClient().requestText(
      'GET',
      '/sessions/${Uri.encodeComponent(sessionId)}/export?format=${Uri.encodeQueryComponent(format)}',
    );
  }

  @override
  Future<MetricsEntity> getMetrics(String sessionId) async {
    final data = await _apiManager.requireClient().requestJson(
      'GET',
      '/sessions/${Uri.encodeComponent(sessionId)}/metrics',
    );
    return WorkbenchDtos.metricsFromJson(data);
  }

  @override
  Stream<EventEntity> subscribe(String sessionId, {int afterSeq = -1}) {
    return _apiManager
        .requireClient()
        .subscribeRaw(sessionId, afterSeq: afterSeq)
        .map(WorkbenchDtos.eventFromJson);
  }

  static SessionSummaryEntity _summaryFromJson(Map<String, dynamic> raw) {
    return WorkbenchDtos.sessionSummaryFromJson(raw);
  }

  @override
  Stream<List<SessionSummaryEntity>> subscribeSummaries() {
    return _apiManager.requireClient().subscribeSummariesRaw().map((frame) {
      if (frame.event == 'summary.snapshot') {
        final raw = frame.data['summaries'] as List<dynamic>? ?? const [];
        return raw
            .whereType<Map>()
            .map((e) => _summaryFromJson(Map<String, dynamic>.from(e)))
            .where((s) => s.sessionId.isNotEmpty)
            .toList(growable: false);
      }
      final single = _summaryFromJson(frame.data);
      return single.sessionId.isEmpty ? const <SessionSummaryEntity>[] : [single];
    });
  }

  @override
  Future<List<WorkspaceFileEntity>> listWorkspaceFiles({
    String? root,
    String? query,
    int limit = 40,
  }) async {
    final params = <String, String>{
      if (root != null && root.isNotEmpty) 'root': root,
      if (query != null && query.isNotEmpty) 'q': query,
      'limit': '$limit',
    };
    final qs = params.entries
        .map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
        .join('&');
    final data = await _apiManager.requireClient().requestJson(
          'GET',
          qs.isEmpty ? '/workspace/files' : '/workspace/files?$qs',
        );
    final raw = data['files'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map>()
        .map((e) => WorkspaceFileEntity(
              path: (e['path'] as String?) ?? '',
              name: (e['name'] as String?) ?? '',
            ))
        .where((f) => f.path.isNotEmpty)
        .toList(growable: false);
  }

  @override
  Future<List<SessionSearchHitEntity>> searchSessionMessages(
    String query, {
    int limit = 20,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const <SessionSearchHitEntity>[];
    final qs = 'q=${Uri.encodeQueryComponent(q)}&limit=$limit';
    final data = await _apiManager.requireClient().requestJson(
          'GET',
          '/sessions/search?$qs',
        );
    final raw = data['results'];
    if (raw is! List) return const <SessionSearchHitEntity>[];
    return raw
        .whereType<Map>()
        .map((e) {
          final seq = e['seq'];
          return SessionSearchHitEntity(
            sessionId: e['sessionId'] is String ? e['sessionId'] as String : '',
            sessionTitle: e['sessionTitle'] is String ? e['sessionTitle'] as String : '',
            seq: seq is num ? seq.toInt() : -1,
            type: e['type'] is String ? e['type'] as String : '',
            snippet: e['snippet'] is String ? e['snippet'] as String : '',
          );
        })
        .where((h) => h.sessionId.isNotEmpty)
        .toList(growable: false);
  }

  @override
  Future<void> createWorkspaceFile({
    String? root,
    required String path,
    bool isDir = false,
    String content = '',
  }) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/workspace/files/create',
      body: <String, dynamic>{
        if (root != null && root.isNotEmpty) 'root': root,
        'path': path,
        'isDir': isDir,
        'content': content,
      },
    );
  }

  @override
  Future<void> writeWorkspaceFile({
    String? root,
    required String path,
    required String content,
  }) async {
    await _apiManager.requireClient().requestJson(
      'PUT',
      '/workspace/files/write',
      body: <String, dynamic>{
        if (root != null && root.isNotEmpty) 'root': root,
        'path': path,
        'content': content,
      },
    );
  }

  @override
  Future<void> renameWorkspaceFile({
    String? root,
    required String from,
    required String to,
  }) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/workspace/files/rename',
      body: <String, dynamic>{
        if (root != null && root.isNotEmpty) 'root': root,
        'from': from,
        'to': to,
      },
    );
  }

  @override
  Future<void> deleteWorkspaceFile({
    String? root,
    required String path,
  }) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/workspace/files/delete',
      body: <String, dynamic>{
        if (root != null && root.isNotEmpty) 'root': root,
        'path': path,
      },
    );
  }

  @override
  Future<GitStatusEntity> getWorkspaceGitStatus({String? root}) async {
    final qs = (root != null && root.isNotEmpty)
        ? '?root=${Uri.encodeQueryComponent(root)}'
        : '';
    final data = await _apiManager
        .requireClient()
        .requestJson('GET', '/workspace/git/status$qs');
    final rawFiles = data['files'] as List<dynamic>? ?? const [];
    final files = rawFiles
        .whereType<Map>()
        .map((e) => GitStatusFileEntity(
              path: (e['path'] as String?) ?? '',
              status: (e['status'] as String?) ?? '',
            ))
        .where((f) => f.path.isNotEmpty)
        .toList(growable: false);
    return GitStatusEntity(
      isRepo: data['isRepo'] == true,
      branch: (data['branch'] as String?) ?? '',
      dirty: data['dirty'] == true,
      changedCount: (data['changedCount'] as num?)?.toInt() ?? 0,
      files: files,
    );
  }

  @override
  Future<TerminalSessionEntity> createOrReuseTerminal(
    String sessionId, {
    String? cwd,
    int cols = 80,
    int rows = 24,
    bool forceNew = false,
  }) async {
    final data = await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/terminal',
      body: <String, dynamic>{
        if (cwd != null && cwd.isNotEmpty) 'cwd': cwd,
        'cols': cols,
        'rows': rows,
        'new': forceNew,
      },
    );
    return TerminalSessionEntity(
      terminalId: (data['terminalId'] as String?) ?? '',
      sessionId: (data['sessionId'] as String?) ?? sessionId,
      shell: (data['shell'] as String?) ?? '',
      cwd: (data['cwd'] as String?) ?? '',
      cols: (data['cols'] as num?)?.toInt() ?? cols,
      rows: (data['rows'] as num?)?.toInt() ?? rows,
      running: data['running'] == true,
      exitCode: (data['exitCode'] as num?)?.toInt() ?? 0,
      startedAt: (data['startedAt'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Stream<({String event, Map<String, dynamic> data})> subscribeTerminalStream(
    String sessionId,
    String terminalId,
  ) {
    return _apiManager.requireClient().subscribeSse(
          '/sessions/${Uri.encodeComponent(sessionId)}/terminal/${Uri.encodeComponent(terminalId)}/stream',
        );
  }

  @override
  Future<void> sendTerminalInput(
    String sessionId,
    String terminalId,
    String data,
  ) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/terminal/${Uri.encodeComponent(terminalId)}/input',
      body: <String, dynamic>{'data': data},
    );
  }

  @override
  Future<void> resizeTerminal(
    String sessionId,
    String terminalId, {
    required int cols,
    required int rows,
  }) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/terminal/${Uri.encodeComponent(terminalId)}/resize',
      body: <String, dynamic>{'cols': cols, 'rows': rows},
    );
  }

  @override
  Future<void> killTerminal(String sessionId, String terminalId) async {
    await _apiManager.requireClient().requestJson(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/terminal/${Uri.encodeComponent(terminalId)}/kill',
      body: const <String, dynamic>{},
    );
  }

  @override
  Future<({bool runtimeAttached, List<McpServerStatusEntity> servers})>
      listMcpServers() async {
    final data = await _apiManager.requireClient().requestJson('GET', '/mcp/servers');
    final raw = data['servers'] as List<dynamic>? ?? const [];
    return (
      runtimeAttached: data['runtimeAttached'] == true,
      servers: raw
          .whereType<Map>()
          .map((e) => McpServerStatusEntity(
                name: (e['name'] as String?) ?? '',
                transport: (e['transport'] as String?) ?? 'stdio',
                target: (e['target'] as String?) ?? '',
                enabled: e['enabled'] != false,
                status: (e['status'] as String?) ?? 'configured_unattached',
                toolCount: (e['toolCount'] as num?)?.toInt() ?? 0,
                error: (e['error'] as String?) ?? '',
                command: (e['command'] as String?) ?? '',
                url: (e['url'] as String?) ?? '',
                tools: (e['tools'] is List)
                    ? (e['tools'] as List).map((x) => x.toString()).toList(growable: false)
                    : const <String>[],
              ))
          .where((s) => s.name.isNotEmpty)
          .toList(growable: false),
    );
  }

  @override
  Future<List<SkillEntity>> listSkills({String? root}) async {
    final qs = (root != null && root.isNotEmpty)
        ? '?root=${Uri.encodeQueryComponent(root)}'
        : '';
    final data = await _apiManager
        .requireClient()
        .requestJson('GET', '/skills$qs');
    final raw = data['skills'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map>()
        .map((e) => WorkbenchDtos.skillFromJson(Map<String, dynamic>.from(e)))
        .where((s) => s.name.isNotEmpty)
        .toList(growable: false);
  }

  @override
  Future<Map<String, dynamic>> checkHealth() {
    return _apiManager.requireClient().health();
  }
}
