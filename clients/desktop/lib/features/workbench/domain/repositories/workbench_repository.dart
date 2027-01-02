import '../entities/workbench_entities.dart';

/// Optional event-paging surface for hosts that expose bounded transcript
/// reads. Keeping it separate lets lightweight test repositories omit paging.
abstract interface class SessionEventPagingRepository {
  Future<SessionEventsPageEntity> getSessionEventsPage(
    String sessionId, {
    int limit = 200,
    int? beforeSeq,
  });
}

abstract interface class WorkbenchRepository {
  Future<({String defaultModel, List<ProviderEntity> providers})> listProviders();
  Future<({String defaultModel, List<ModelEntity> models})> listModels({String? provider});
  Future<List<SessionEntity>> listSessions();
  Future<({String sessionId, String mode})> createSession({
    String? sessionId,
    List<String>? workspaceRoots,
    String mode = 'real',
    bool worktree = false,
    String? worktreeBase,
  });
  Future<WorktreeStatusEntity> getWorktreeStatus(String sessionId);
  Future<List<WorktreeStatusEntity>> listWorktrees();
  Future<void> removeWorktree(String sessionId, {bool force = false});
  Future<({String commit, String branch})> commitWorkspace(
    String sessionId, {
    required String message,
    List<String>? paths,
  });
  Future<({String commit, String baseBranch})> mergeWorktree(
    String sessionId, {
    String? message,
  });
  Future<void> resumeSession(String sessionId);
  Future<({String childId, int copiedEvents})> forkSession(String sessionId, {int? upToSeq});
  Future<void> archiveSession(String sessionId, {bool archived = true, bool cleanupWorktree = false});
  Future<void> deleteSession(String sessionId, {bool cleanupWorktree = false});
  Future<void> interruptSession(String sessionId);
  Future<void> compactSession(String sessionId);
  Future<void> approvePlan(String sessionId);
  Future<void> clearGoal(String sessionId);
  Future<void> pauseGoal(String sessionId);
  Future<void> resumeGoal(String sessionId);
  Future<void> prompt(
    String sessionId, {
    required String text,
    String delivery = 'steer',
    List<WorkbenchAttachment> attachments = const <WorkbenchAttachment>[],
  });
  Future<void> setMode(
    String sessionId, {
    String? preset,
    String? approval,
    String? route,
    String? thinking,
  });
  Future<void> renameSession(String sessionId, String title);
  Future<PolicyEntity> getPolicy(String sessionId);
  Future<void> removeRule(String sessionId, String ruleId);
  Future<List<ApprovalEntity>> listApprovals(String sessionId);
  Future<void> respondApproval(
    String sessionId,
    String approvalId, {
    required String decision,
    RuleEntity? savedRule,
  });
  Future<List<QuestionEntity>> listQuestions(String sessionId);
  Future<void> answerQuestion(String sessionId, String questionId, Object answer);
  Future<List<SnapshotEntity>> listSnapshots(String sessionId);
  Future<SnapshotDiffEntity> getSnapshotDiff(
    String sessionId, {
    String? fromSnapshotId,
    String? toSnapshotId,
    String? scope,
  });
  Future<List<RevertEntity>> listReverts(String sessionId);
  Future<void> stageRevert(
    String sessionId, {
    int? targetSeq,
    String? snapshotId,
    List<String>? paths,
  });
  Future<void> commitRevert(String sessionId, {int? targetSeq});
  Future<void> cancelRevert(String sessionId, {int? targetSeq});
  Future<void> revertHunk(String sessionId, {required String path, required String patch});
  Future<List<JobEntity>> listJobs(String sessionId);
  Future<List<SubagentRunEntity>> listSessionSubagents(String sessionId);
  Future<JobOutputEntity> getJobOutput(String sessionId, String jobId, {int offset = 0, int limit = 65536});
  Stream<({String event, Map<String, dynamic> data})> subscribeJobOutputStream(
    String sessionId,
    String jobId, {
    int offset = 0,
  });
  Future<void> sendJobInput(String sessionId, String jobId, String data);
  Future<void> killJob(String sessionId, String jobId);
  Future<String> exportSessionJsonl(String sessionId, {String format = 'jsonl'});
  Future<MetricsEntity> getMetrics(String sessionId);
  Stream<EventEntity> subscribe(String sessionId, {int afterSeq = -1});
  Stream<List<SessionSummaryEntity>> subscribeSummaries();
  Future<List<WorkspaceFileEntity>> listWorkspaceFiles({String? root, String? query, int limit = 40});
  Future<List<SessionSearchHitEntity>> searchSessionMessages(String query, {int limit = 20});
  Future<SessionSearchPageEntity> searchSessionMessagesPage(
    String query, {
    int limit = 20,
    int offset = 0,
    String? type,
  });
  Future<({String content, bool truncated, int size})> readWorkspaceFile({
    String? root,
    required String path,
    int maxBytes = 256 * 1024,
  });
  Future<void> createWorkspaceFile({String? root, required String path, bool isDir = false, String content = ''});
  Future<void> writeWorkspaceFile({String? root, required String path, required String content});
  Future<void> renameWorkspaceFile({String? root, required String from, required String to});
  Future<void> deleteWorkspaceFile({String? root, required String path});
  Future<GitStatusEntity> getWorkspaceGitStatus({String? root});
  Future<TerminalSessionEntity> createOrReuseTerminal(
    String sessionId, {
    String? cwd,
    int cols = 80,
    int rows = 24,
    bool forceNew = false,
  });
  Stream<({String event, Map<String, dynamic> data})> subscribeTerminalStream(
    String sessionId,
    String terminalId,
  );
  Future<void> sendTerminalInput(String sessionId, String terminalId, String data);
  Future<void> resizeTerminal(String sessionId, String terminalId, {required int cols, required int rows});
  Future<void> killTerminal(String sessionId, String terminalId);
  Future<({bool runtimeAttached, List<McpServerStatusEntity> servers})> listMcpServers();
  Future<List<SkillEntity>> listSkills({String? root});
  Future<Map<String, dynamic>> checkHealth();
}
