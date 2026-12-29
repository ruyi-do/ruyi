import '../entities/workbench_entities.dart';

abstract interface class WorkbenchRepository {
  Future<({String defaultModel, List<ProviderEntity> providers})> listProviders();
  Future<({String defaultModel, List<ModelEntity> models})> listModels({String? provider});
  Future<List<SessionEntity>> listSessions();
  Future<({String sessionId, String mode})> createSession({
    String? sessionId,
    List<String>? workspaceRoots,
    String mode = 'real',
  });
  Future<void> resumeSession(String sessionId);
  Future<({String childId, int copiedEvents})> forkSession(String sessionId, {int? upToSeq});
  Future<void> archiveSession(String sessionId, {bool archived = true});
  Future<void> deleteSession(String sessionId);
  Future<void> interruptSession(String sessionId);
  Future<void> compactSession(String sessionId);
  Future<void> prompt(String sessionId, {required String text, String delivery = 'steer'});
  Future<void> setMode(String sessionId, {String? preset, String? approval, String? route});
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
    required String fromSnapshotId,
    String? toSnapshotId,
  });
  Future<List<RevertEntity>> listReverts(String sessionId);
  Future<void> stageRevert(String sessionId, {int? targetSeq, String? snapshotId});
  Future<void> commitRevert(String sessionId, {int? targetSeq});
  Future<void> cancelRevert(String sessionId, {int? targetSeq});
  Future<List<JobEntity>> listJobs(String sessionId);
  Future<JobOutputEntity> getJobOutput(String sessionId, String jobId, {int offset = 0, int limit = 65536});
  Future<void> sendJobInput(String sessionId, String jobId, String data);
  Future<void> killJob(String sessionId, String jobId);
  Future<String> exportSessionJsonl(String sessionId, {String format = 'jsonl'});
  Future<MetricsEntity> getMetrics(String sessionId);
  Stream<EventEntity> subscribe(String sessionId, {int afterSeq = -1});
  Stream<List<SessionSummaryEntity>> subscribeSummaries();
  Future<List<WorkspaceFileEntity>> listWorkspaceFiles({String? root, String? query, int limit = 40});
  Future<GitStatusEntity> getWorkspaceGitStatus({String? root});
  Future<({bool runtimeAttached, List<McpServerStatusEntity> servers})> listMcpServers();
}
