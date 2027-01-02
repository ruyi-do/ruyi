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
    this.protocol = '',
    this.thinkingFormat = 'none',
    this.source = 'builtin',
  });

  final String id;
  final String name;
  final String baseUrl;
  final bool configured;
  final String authSource;
  final bool authOptional;
  final int modelCount;
  final String protocol;
  final String thinkingFormat;
  final String source;

  bool get isCustom => source == 'custom';

  @override
  List<Object?> get props => [
        id,
        name,
        baseUrl,
        configured,
        authSource,
        authOptional,
        modelCount,
        protocol,
        thinkingFormat,
        source,
      ];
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

  SessionEntity copyWith({
    String? sessionId,
    List<String>? workspaceRoots,
    int? createdAt,
    int? updatedAt,
    String? mode,
    String? title,
    String? parentId,
    int? archivedAt,
  }) {
    return SessionEntity(
      sessionId: sessionId ?? this.sessionId,
      workspaceRoots: workspaceRoots ?? this.workspaceRoots,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      mode: mode ?? this.mode,
      title: title ?? this.title,
      parentId: parentId ?? this.parentId,
      archivedAt: archivedAt ?? this.archivedAt,
    );
  }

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

class GoalEntity extends Equatable {
  const GoalEntity({
    required this.text,
    required this.active,
    required this.rounds,
    required this.maxRounds,
    this.paused = false,
    this.turn,
  });

  final String text;
  final bool active;
  final bool paused;
  final int rounds;
  final int maxRounds;
  final int? turn;

  @override
  List<Object?> get props => [text, active, paused, rounds, maxRounds, turn];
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
    this.cacheReported = true,
    this.cacheWriteTokens = 0,
    this.uncachedInputTokens = 0,
    this.compactions = 0,
    this.seriesStartsTotal = 0,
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
  final bool cacheReported;
  final int cacheWriteTokens;
  final int uncachedInputTokens;
  final int compactions;
  final int seriesStartsTotal;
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
        cacheReported,
        cacheWriteTokens,
        uncachedInputTokens,
        compactions,
        seriesStartsTotal,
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
  audit,
  plan,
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
    this.subagentTrace,
    this.toolStatus,
    this.meta,
    this.endSeq,
    this.turnIndex,
    this.model,
    this.inputTokens,
    this.outputTokens,
    this.cacheReadTokens,
    this.cacheHitPercent,
    this.durationMs,
    this.costUsd,
    this.snapshotId,
    this.seriesReason,
    this.compactionSummary,
    this.errorCode,
    this.rawPrompt,
    this.imagePaths,
    this.attachmentBlobs,
  });

  final int seq;
  final TimelineCardKind kind;
  final String title;
  final String body;
  final String? callId;
  final String? toolName;
  final String? toolArgs;
  final String? toolOutput;
  final String? subagentTrace;
  final String? toolStatus; // running | ok | error | interrupted
  final String? meta;

  /// Last event seq merged into this card (useful for Fork upToSeq).
  final int? endSeq;
  final int? turnIndex;
  final String? model;
  final int? inputTokens;
  final int? outputTokens;
  final int? cacheReadTokens;

  /// Cache hit ratio in the 0..100 range (percent).
  final double? cacheHitPercent;
  final int? durationMs;
  final double? costUsd;

  /// Turn pre-snapshot id when known from nearby snapshot events/meta.
  final String? snapshotId;

  /// Reason reported by request/header when a new cache series starts.
  final String? seriesReason;

  /// Model or mechanical summary retained after automatic compaction.
  final String? compactionSummary;
  final String? errorCode;

  /// For user cards: original prompt text for retry/copy.
  /// For assistant cards: last user prompt of that turn for regenerate.
  final String? rawPrompt;
  final List<String>? imagePaths;

  /// BlobStore content hashes for multimodal user-message attachments.
  final List<String>? attachmentBlobs;

  TimelineCard copyWith({
    int? seq,
    TimelineCardKind? kind,
    String? title,
    String? body,
    String? callId,
    String? toolName,
    String? toolArgs,
    String? toolOutput,
    String? subagentTrace,
    String? toolStatus,
    String? meta,
    int? endSeq,
    int? turnIndex,
    String? model,
    int? inputTokens,
    int? outputTokens,
    int? cacheReadTokens,
    double? cacheHitPercent,
    int? durationMs,
    double? costUsd,
    String? snapshotId,
    String? seriesReason,
    String? compactionSummary,
    String? errorCode,
    String? rawPrompt,
    List<String>? imagePaths,
    List<String>? attachmentBlobs,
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
      subagentTrace: subagentTrace ?? this.subagentTrace,
      toolStatus: toolStatus ?? this.toolStatus,
      meta: meta ?? this.meta,
      endSeq: endSeq ?? this.endSeq,
      turnIndex: turnIndex ?? this.turnIndex,
      model: model ?? this.model,
      inputTokens: inputTokens ?? this.inputTokens,
      outputTokens: outputTokens ?? this.outputTokens,
      cacheReadTokens: cacheReadTokens ?? this.cacheReadTokens,
      cacheHitPercent: cacheHitPercent ?? this.cacheHitPercent,
      durationMs: durationMs ?? this.durationMs,
      costUsd: costUsd ?? this.costUsd,
      snapshotId: snapshotId ?? this.snapshotId,
      seriesReason: seriesReason ?? this.seriesReason,
      compactionSummary: compactionSummary ?? this.compactionSummary,
      errorCode: errorCode ?? this.errorCode,
      rawPrompt: rawPrompt ?? this.rawPrompt,
      imagePaths: imagePaths ?? this.imagePaths,
      attachmentBlobs: attachmentBlobs ?? this.attachmentBlobs,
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
        subagentTrace,
        toolStatus,
        meta,
        endSeq,
        turnIndex,
        model,
        inputTokens,
        outputTokens,
        cacheReadTokens,
        cacheHitPercent,
        durationMs,
        costUsd,
        snapshotId,
        seriesReason,
        compactionSummary,
        errorCode,
        rawPrompt,
        imagePaths,
        attachmentBlobs,
      ];
}

/// A multimodal attachment submitted with a prompt. Binary content is sent as
/// base64 in the request body (the host stores it in its BlobStore and puts
/// only a light blobHash reference in the event log).
class WorkbenchAttachment extends Equatable {
  const WorkbenchAttachment({
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
    this.dataBase64,
    this.path,
  });

  final String name;
  final String mimeType;
  final int sizeBytes;
  final String? dataBase64;

  /// Optional local path the bytes came from (used for thumbnail previews).
  final String? path;

  /// Wire payload for POST /sessions/{id}/prompt. The host requires exactly one
  /// of dataBase64 or path, so when inline bytes are present the local preview
  /// `path` is never sent (it is a UI-only field, not an upload source).
  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'mimeType': mimeType,
        'sizeBytes': sizeBytes,
        if (dataBase64 != null)
          'dataBase64': dataBase64
        else if (path != null)
          'path': path,
      };

  @override
  List<Object?> get props => [name, mimeType, sizeBytes, dataBase64, path];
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
    this.title,
    this.mode,
    this.archivedAt,
  });

  final String sessionId;
  final bool turnRunning;
  final int pendingApprovals;
  final int pendingQuestions;
  final int lastSeq;
  final String? lastError;
  final int updatedAt;
  final String? title;
  final String? mode;
  final int? archivedAt;

  int get pendingCount => pendingApprovals + pendingQuestions;

  SessionSummaryEntity copyWith({
    String? sessionId,
    bool? turnRunning,
    int? pendingApprovals,
    int? pendingQuestions,
    int? lastSeq,
    String? lastError,
    int? updatedAt,
    String? title,
    String? mode,
    int? archivedAt,
  }) {
    return SessionSummaryEntity(
      sessionId: sessionId ?? this.sessionId,
      turnRunning: turnRunning ?? this.turnRunning,
      pendingApprovals: pendingApprovals ?? this.pendingApprovals,
      pendingQuestions: pendingQuestions ?? this.pendingQuestions,
      lastSeq: lastSeq ?? this.lastSeq,
      lastError: lastError ?? this.lastError,
      updatedAt: updatedAt ?? this.updatedAt,
      title: title ?? this.title,
      mode: mode ?? this.mode,
      archivedAt: archivedAt ?? this.archivedAt,
    );
  }

  @override
  List<Object?> get props => [
        sessionId,
        turnRunning,
        pendingApprovals,
        pendingQuestions,
        lastSeq,
        lastError,
        updatedAt,
        title,
        mode,
        archivedAt,
      ];
}

/// Per-turn trust and usage metrics computed from real kernel/host events.
/// Keyed by kernel turn number (1-based from `turn/start.data.turn`) in
/// WorkbenchState.trustByTurn and ProjectionOutcome.trustByTurn.
class TurnTrustStats extends Equatable {
  const TurnTrustStats({
    required this.turnIndex,
    this.model,
    this.inputTokens,
    this.outputTokens,
    this.cacheReadTokens,
    this.cacheHitPercent,
    this.durationMs,
    this.costUsd,
    this.snapshotId,
    this.seriesReason,
    this.startsSeries = false,
    this.observedFileCount = 0,
    this.effectCount = 0,
    this.startSeq,
    this.endSeq,
    this.revertTargetSeq,
    this.endedAtMs,
    this.verifyStatus,
  });

  final int turnIndex;
  final String? model;
  final int? inputTokens;
  final int? outputTokens;
  final int? cacheReadTokens;

  /// Cache hit ratio in the 0..100 range (percent).
  final double? cacheHitPercent;
  final int? durationMs;
  final double? costUsd;

  /// Latest pre-snapshot id for this turn.
  final String? snapshotId;
  final String? seriesReason;
  final bool startsSeries;
  final int observedFileCount;
  final int effectCount;

  /// First seq of this turn (turn/start seq when known).
  final int? startSeq;

  /// Last event seq of this turn (for Fork upToSeq).
  final int? endSeq;

  /// Rollback target seq for reverting before this turn (first seq of turn).
  final int? revertTargetSeq;

  /// Unix timestamp (ms) when this turn ended, used for display (e.g. 16:29).
  final int? endedAtMs;

  /// Verification gate outcome for this turn's final snapshot:
  /// `passed`, `failed`, `stale` (edited after passing), or null if not run.
  final String? verifyStatus;

  int get totalTokens => (inputTokens ?? 0) + (outputTokens ?? 0);

  TurnTrustStats copyWith({
    int? turnIndex,
    String? model,
    int? inputTokens,
    int? outputTokens,
    int? cacheReadTokens,
    double? cacheHitPercent,
    int? durationMs,
    double? costUsd,
    String? snapshotId,
    String? seriesReason,
    bool? startsSeries,
    int? observedFileCount,
    int? effectCount,
    int? startSeq,
    int? endSeq,
    int? revertTargetSeq,
    int? endedAtMs,
    String? verifyStatus,
  }) {
    return TurnTrustStats(
      turnIndex: turnIndex ?? this.turnIndex,
      model: model ?? this.model,
      inputTokens: inputTokens ?? this.inputTokens,
      outputTokens: outputTokens ?? this.outputTokens,
      cacheReadTokens: cacheReadTokens ?? this.cacheReadTokens,
      cacheHitPercent: cacheHitPercent ?? this.cacheHitPercent,
      durationMs: durationMs ?? this.durationMs,
      costUsd: costUsd ?? this.costUsd,
      snapshotId: snapshotId ?? this.snapshotId,
      seriesReason: seriesReason ?? this.seriesReason,
      startsSeries: startsSeries ?? this.startsSeries,
      observedFileCount: observedFileCount ?? this.observedFileCount,
      effectCount: effectCount ?? this.effectCount,
      startSeq: startSeq ?? this.startSeq,
      endSeq: endSeq ?? this.endSeq,
      revertTargetSeq: revertTargetSeq ?? this.revertTargetSeq,
      endedAtMs: endedAtMs ?? this.endedAtMs,
      verifyStatus: verifyStatus ?? this.verifyStatus,
    );
  }

  @override
  List<Object?> get props => [
        turnIndex,
        model,
        inputTokens,
        outputTokens,
        cacheReadTokens,
        cacheHitPercent,
        durationMs,
        costUsd,
        snapshotId,
        seriesReason,
        startsSeries,
        observedFileCount,
        effectCount,
        startSeq,
        endSeq,
        revertTargetSeq,
        endedAtMs,
        verifyStatus,
      ];
}

/// A single plan / todo step. Kernel currently emits no dedicated todo event
/// type; kept populated defensively when plan/todo events are present.
class PlanStep extends Equatable {
  const PlanStep({
    required this.title,
    this.status = 'pending',
  });

  final String title;

  /// e.g. pending | in_progress | completed (passes host status through).
  final String status;

  bool get isDone => status == 'completed' || status == 'done';

  factory PlanStep.fromMap(Map<String, dynamic> map) {
    return PlanStep(
      title: (map['title'] as String?) ??
          (map['content'] as String?) ??
          (map['text'] as String?) ??
          '',
      status: (map['status'] as String?) ?? 'pending',
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'title': title,
        'status': status,
      };

  PlanStep copyWith({String? title, String? status}) => PlanStep(
        title: title ?? this.title,
        status: status ?? this.status,
      );

  @override
  List<Object?> get props => [title, status];
}

class SkillEntity extends Equatable {
  const SkillEntity({
    required this.name,
    this.description = '',
    this.source = '',
    this.path = '',
    this.enabled = true,
  });

  final String name;
  final String description;
  final String source;
  final String path;
  final bool enabled;

  factory SkillEntity.fromJson(Map<String, dynamic> json) =>
      SkillEntity.fromMap(json);

  factory SkillEntity.fromMap(Map<String, dynamic> map) {
    return SkillEntity(
      name: (map['name'] as String?) ?? '',
      description: (map['description'] as String?) ?? '',
      source: (map['source'] as String?) ?? '',
      path: (map['path'] as String?) ?? '',
      enabled: map['enabled'] != false,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'description': description,
        'source': source,
        'path': path,
        'enabled': enabled,
      };

  SkillEntity copyWith({
    String? name,
    String? description,
    String? source,
    String? path,
    bool? enabled,
  }) {
    return SkillEntity(
      name: name ?? this.name,
      description: description ?? this.description,
      source: source ?? this.source,
      path: path ?? this.path,
      enabled: enabled ?? this.enabled,
    );
  }

  @override
  List<Object?> get props => [name, description, source, path, enabled];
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

/// One full-text message hit from `GET /sessions/search`.
class SessionSearchHitEntity extends Equatable {
  const SessionSearchHitEntity({
    required this.sessionId,
    required this.sessionTitle,
    required this.seq,
    required this.type,
    required this.snippet,
  });

  final String sessionId;
  final String sessionTitle;
  final int seq;
  final String type;
  final String snippet;

  @override
  List<Object?> get props => [sessionId, sessionTitle, seq, type, snippet];
}

/// One page of session search hits plus pagination metadata.
class SessionSearchPageEntity extends Equatable {
  const SessionSearchPageEntity({
    this.hits = const <SessionSearchHitEntity>[],
    this.hasMore = false,
    this.nextOffset = 0,
  });

  final List<SessionSearchHitEntity> hits;
  final bool hasMore;
  final int nextOffset;

  @override
  List<Object?> get props => [hits, hasMore, nextOffset];
}

/// One bounded page of raw session events used to window long transcripts.
class SessionEventsPageEntity extends Equatable {
  const SessionEventsPageEntity({
    this.events = const <EventEntity>[],
    this.hasMore = false,
  });

  final List<EventEntity> events;
  final bool hasMore;

  @override
  List<Object?> get props => [events, hasMore];
}

class GitStatusFileEntity extends Equatable {
  const GitStatusFileEntity({
    required this.path,
    required this.status,
  });

  final String path;
  final String status;

  @override
  List<Object?> get props => [path, status];
}

class GitStatusEntity extends Equatable {
  const GitStatusEntity({
    this.isRepo = false,
    this.branch = '',
    this.dirty = false,
    this.changedCount = 0,
    this.files = const <GitStatusFileEntity>[],
  });

  final bool isRepo;
  final String branch;
  final bool dirty;
  final int changedCount;
  final List<GitStatusFileEntity> files;

  @override
  List<Object?> get props => [isRepo, branch, dirty, changedCount, files];
}

class TerminalSessionEntity extends Equatable {
  const TerminalSessionEntity({
    required this.terminalId,
    required this.sessionId,
    required this.shell,
    required this.cwd,
    required this.cols,
    required this.rows,
    required this.running,
    this.exitCode = 0,
    this.startedAt = 0,
  });

  final String terminalId;
  final String sessionId;
  final String shell;
  final String cwd;
  final int cols;
  final int rows;
  final bool running;
  final int exitCode;
  final int startedAt;

  @override
  List<Object?> get props => [terminalId, sessionId, shell, cwd, cols, rows, running, exitCode, startedAt];
}

class WorktreeStatusEntity extends Equatable {
  const WorktreeStatusEntity({
    this.sessionId = '',
    this.exists = false,
    this.path = '',
    this.repoRoot = '',
    this.branch = '',
    this.baseBranch = '',
    this.dirty = false,
    this.changedCount = 0,
    this.ahead = 0,
    this.behind = 0,
  });

  final String sessionId;
  final bool exists;
  final String path;
  final String repoRoot;
  final String branch;
  final String baseBranch;
  final bool dirty;
  final int changedCount;
  final int ahead;
  final int behind;

  @override
  List<Object?> get props => [
        sessionId,
        exists,
        path,
        repoRoot,
        branch,
        baseBranch,
        dirty,
        changedCount,
        ahead,
        behind,
      ];
}

class McpServerStatusEntity extends Equatable {
  const McpServerStatusEntity({
    required this.name,
    this.transport = 'stdio',
    this.target = '',
    this.enabled = true,
    this.status = 'configured_unattached',
    this.toolCount = 0,
    this.error = '',
    this.command = '',
    this.url = '',
    this.tools = const <String>[],
  });

  final String name;
  final String transport;
  final String target;
  final bool enabled;
  final String status;
  final int toolCount;
  final String error;
  final String command;
  final String url;
  final List<String> tools;

  @override
  List<Object?> get props =>
      [name, transport, target, enabled, status, toolCount, error, command, url, tools];
}

class SubagentRunEntity extends Equatable {
  const SubagentRunEntity({
    required this.id,
    this.agent = '',
    this.mode = '',
    required this.status,
    this.ok,
    this.code = '',
    this.steps = 0,
    this.wrote = false,
    this.merged = false,
    this.mergeCommit = '',
    this.usedModel = '',
    this.durationMs = 0,
    this.summary = '',
    this.lastSeq = 0,
  });

  final String id;
  final String agent;
  final String mode;
  final String status;
  final bool? ok;
  final String code;
  final int steps;
  final bool wrote;
  final bool merged;
  final String mergeCommit;
  final String usedModel;
  final int durationMs;
  final String summary;
  final int lastSeq;

  factory SubagentRunEntity.fromJson(Map<String, dynamic> json) {
    final rawSteps = json['steps'];
    final rawDuration = json['durationMs'];
    final rawLastSeq = json['lastSeq'];
    return SubagentRunEntity(
      id: (json['id'] as String?) ?? '',
      agent: (json['agent'] as String?) ?? '',
      mode: (json['mode'] as String?) ?? '',
      status: (json['status'] as String?) ?? 'running',
      ok: json['ok'] is bool ? json['ok'] as bool : null,
      code: (json['code'] as String?) ?? '',
      steps: rawSteps is num ? rawSteps.toInt() : 0,
      wrote: json['wrote'] == true,
      merged: json['merged'] == true,
      mergeCommit: (json['mergeCommit'] as String?) ?? '',
      usedModel: (json['usedModel'] as String?) ?? '',
      durationMs: rawDuration is num ? rawDuration.toInt() : 0,
      summary: (json['summary'] as String?) ?? '',
      lastSeq: rawLastSeq is num ? rawLastSeq.toInt() : 0,
    );
  }

  @override
  List<Object?> get props => [
        id,
        agent,
        mode,
        status,
        ok,
        code,
        steps,
        wrote,
        merged,
        mergeCommit,
        usedModel,
        durationMs,
        summary,
        lastSeq,
      ];
}
