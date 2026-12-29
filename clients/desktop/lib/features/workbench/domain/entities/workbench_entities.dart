import 'package:equatable/equatable.dart';

class ProviderEntity extends Equatable {
  const ProviderEntity({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.configured,
    required this.authSource,
    required this.authOptional,
    required this.modelCount,
  });

  final String id;
  final String name;
  final String baseUrl;
  final bool configured;
  final String authSource;
  final bool authOptional;
  final int modelCount;

  @override
  List<Object?> get props => [id, name, baseUrl, configured, authSource, authOptional, modelCount];
}

class ModelEntity extends Equatable {
  const ModelEntity({
    required this.id,
    required this.providerId,
    required this.modelId,
    required this.name,
    required this.configured,
    required this.contextLimit,
    required this.reasoning,
    required this.toolCall,
  });

  final String id;
  final String providerId;
  final String modelId;
  final String name;
  final bool configured;
  final int contextLimit;
  final bool reasoning;
  final bool toolCall;

  @override
  List<Object?> get props => [id, providerId, modelId, name, configured, contextLimit, reasoning, toolCall];
}

class SessionEntity extends Equatable {
  const SessionEntity({
    required this.sessionId,
    required this.workspaceRoots,
    required this.createdAt,
    required this.updatedAt,
    this.mode = 'real',
    this.title = '',
    this.parentId,
    this.archivedAt,
  });

  final String sessionId;
  final List<String> workspaceRoots;
  final int createdAt;
  final int updatedAt;
  final String mode;
  final String title;
  final String? parentId;
  final int? archivedAt;

  @override
  List<Object?> get props => [
        sessionId,
        workspaceRoots,
        createdAt,
        updatedAt,
        mode,
        title,
        parentId,
        archivedAt,
      ];
}

class EventEntity extends Equatable {
  const EventEntity({
    required this.seq,
    required this.time,
    required this.type,
    required this.data,
  });

  final int seq;
  final int time;
  final String type;
  final Map<String, dynamic> data;

  @override
  List<Object?> get props => [seq, time, type, data];
}

class RuleEntity extends Equatable {
  const RuleEntity({
    this.ruleId,
    required this.action,
    required this.resource,
  });

  final String? ruleId;
  final String action;
  final String resource;

  @override
  List<Object?> get props => [ruleId, action, resource];
}

class ApprovalEntity extends Equatable {
  const ApprovalEntity({
    required this.approvalId,
    required this.toolName,
    required this.action,
    required this.resource,
    this.callId,
    this.reason,
    this.suggestedRule,
    required this.createdAt,
  });

  final String approvalId;
  final String toolName;
  final String action;
  final String resource;
  final String? callId;
  final String? reason;
  final RuleEntity? suggestedRule;
  final int createdAt;

  @override
  List<Object?> get props => [approvalId, toolName, action, resource, callId, reason, suggestedRule, createdAt];
}

class QuestionEntity extends Equatable {
  const QuestionEntity({
    required this.questionId,
    required this.prompt,
    required this.options,
    required this.createdAt,
  });

  final String questionId;
  final String prompt;
  final List<String> options;
  final int createdAt;

  @override
  List<Object?> get props => [questionId, prompt, options, createdAt];
}

class PolicyEntity extends Equatable {
  const PolicyEntity({
    required this.policyDigest,
    required this.preset,
    required this.approval,
    required this.route,
    required this.savedRules,
  });

  final String policyDigest;
  final String preset;
  final String approval;
  final String route;
  final List<RuleEntity> savedRules;

  @override
  List<Object?> get props => [policyDigest, preset, approval, route, savedRules];
}

class SnapshotEntity extends Equatable {
  const SnapshotEntity({
    required this.snapshotId,
    required this.sessionId,
    required this.turn,
    required this.step,
    required this.phase,
    required this.repoOid,
  });

  final String snapshotId;
  final String sessionId;
  final int turn;
  final int step;
  final String phase;
  final String repoOid;

  @override
  List<Object?> get props => [snapshotId, sessionId, turn, step, phase, repoOid];
}

class SnapshotDiffEntity extends Equatable {
  const SnapshotDiffEntity({
    required this.fromSnapshotId,
    required this.toSnapshotId,
    required this.paths,
    required this.diff,
    required this.truncated,
  });

  final String fromSnapshotId;
  final String toSnapshotId;
  final List<String> paths;
  final String diff;
  final bool truncated;

  @override
  List<Object?> get props => [fromSnapshotId, toSnapshotId, paths, diff, truncated];
}

class RevertEntity extends Equatable {
  const RevertEntity({
    required this.sessionId,
    required this.targetSeq,
    required this.snapshotId,
    required this.status,
    this.redoSnapshotId,
  });

  final String sessionId;
  final int targetSeq;
  final String snapshotId;
  final String status;
  final String? redoSnapshotId;

  @override
  List<Object?> get props => [sessionId, targetSeq, snapshotId, status, redoSnapshotId];
}

class JobEntity extends Equatable {
  const JobEntity({
    required this.jobId,
    required this.sessionId,
    required this.command,
    required this.status,
    this.exitCode,
  });

  final String jobId;
  final String sessionId;
  final String command;
  final String status;
  final int? exitCode;

  @override
  List<Object?> get props => [jobId, sessionId, command, status, exitCode];
}

class JobOutputEntity extends Equatable {
  const JobOutputEntity({
    required this.content,
    required this.offset,
    required this.nextOffset,
    required this.totalBytes,
    required this.truncated,
    required this.eof,
  });

  final String content;
  final int offset;
  final int nextOffset;
  final int totalBytes;
  final bool truncated;
  final bool eof;

  @override
  List<Object?> get props => [content, offset, nextOffset, totalBytes, truncated, eof];
}

class MetricsEntity extends Equatable {
  const MetricsEntity({
    required this.turns,
    required this.steps,
    required this.eventCount,
    required this.toolResults,
    required this.errors,
    required this.inputTokens,
    required this.outputTokens,
    required this.cacheReadTokens,
    required this.cacheHitRate,
    required this.totalCostUsd,
    this.contextTokens = 0,
    this.llmDurationMs = 0,
    this.tps = 0.0,
  });

  final int turns;
  final int steps;
  final int eventCount;
  final int toolResults;
  final int errors;
  final int inputTokens;
  final int outputTokens;
  final int cacheReadTokens;
  final double cacheHitRate;
  final double totalCostUsd;
  final int contextTokens;
  final int llmDurationMs;
  final double tps;

  int get totalTokens => inputTokens + outputTokens;

  @override
  List<Object?> get props => [
        turns,
        steps,
        eventCount,
        toolResults,
        errors,
        inputTokens,
        outputTokens,
        cacheReadTokens,
        cacheHitRate,
        totalCostUsd,
        contextTokens,
        llmDurationMs,
        tps,
      ];
}

enum TimelineCardKind {
  user,
  assistant,
  reasoning,
  tool,
  system,
  approval,
  error,
}

class TimelineCard extends Equatable {
  const TimelineCard({
    required this.seq,
    required this.kind,
    required this.title,
    required this.body,
    this.callId,
    this.toolName,
    this.toolArgs,
    this.toolOutput,
    this.toolStatus,
    this.meta,
  });

  final int seq;
  final TimelineCardKind kind;
  final String title;
  final String body;
  final String? callId;
  final String? toolName;
  final String? toolArgs;
  final String? toolOutput;
  final String? toolStatus; // running | ok | error
  final String? meta;

  TimelineCard copyWith({
    int? seq,
    TimelineCardKind? kind,
    String? title,
    String? body,
    String? callId,
    String? toolName,
    String? toolArgs,
    String? toolOutput,
    String? toolStatus,
    String? meta,
  }) {
    return TimelineCard(
      seq: seq ?? this.seq,
      kind: kind ?? this.kind,
      title: title ?? this.title,
      body: body ?? this.body,
      callId: callId ?? this.callId,
      toolName: toolName ?? this.toolName,
      toolArgs: toolArgs ?? this.toolArgs,
      toolOutput: toolOutput ?? this.toolOutput,
      toolStatus: toolStatus ?? this.toolStatus,
      meta: meta ?? this.meta,
    );
  }

  @override
  List<Object?> get props => [
        seq,
        kind,
        title,
        body,
        callId,
        toolName,
        toolArgs,
        toolOutput,
        toolStatus,
        meta,
      ];
}

class SessionSummaryEntity extends Equatable {
  const SessionSummaryEntity({
    required this.sessionId,
    this.turnRunning = false,
    this.pendingApprovals = 0,
    this.pendingQuestions = 0,
    this.lastSeq = -1,
    this.lastError,
    this.updatedAt = 0,
  });

  final String sessionId;
  final bool turnRunning;
  final int pendingApprovals;
  final int pendingQuestions;
  final int lastSeq;
  final String? lastError;
  final int updatedAt;

  int get pendingCount => pendingApprovals + pendingQuestions;

  @override
  List<Object?> get props => [
        sessionId,
        turnRunning,
        pendingApprovals,
        pendingQuestions,
        lastSeq,
        lastError,
        updatedAt,
      ];
}

class WorkspaceFileEntity extends Equatable {
  const WorkspaceFileEntity({
    required this.path,
    required this.name,
  });

  final String path;
  final String name;

  @override
  List<Object?> get props => [path, name];
}

class GitStatusEntity extends Equatable {
  const GitStatusEntity({
    this.isRepo = false,
    this.branch = '',
    this.dirty = false,
    this.changedCount = 0,
  });

  final bool isRepo;
  final String branch;
  final bool dirty;
  final int changedCount;

  @override
  List<Object?> get props => [isRepo, branch, dirty, changedCount];
}

class McpServerStatusEntity extends Equatable {
  const McpServerStatusEntity({
    required this.name,
    this.transport = 'stdio',
    this.target = '',
    this.enabled = true,
    this.status = 'configured_unattached',
    this.toolCount = 0,
  });

  final String name;
  final String transport;
  final String target;
  final bool enabled;
  final String status;
  final int toolCount;

  @override
  List<Object?> get props => [name, transport, target, enabled, status, toolCount];
}
