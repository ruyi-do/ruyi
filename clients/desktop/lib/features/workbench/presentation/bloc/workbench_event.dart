import 'package:equatable/equatable.dart';

import '../../domain/entities/workbench_entities.dart';
import 'inspector_tab.dart';

sealed class WorkbenchEvent extends Equatable {
  const WorkbenchEvent();

  @override
  List<Object?> get props => const [];
}

final class WorkbenchHostConnected extends WorkbenchEvent {
  const WorkbenchHostConnected();
}

final class WorkbenchHostDisconnected extends WorkbenchEvent {
  const WorkbenchHostDisconnected();
}

final class WorkbenchCatalogRefreshRequested extends WorkbenchEvent {
  const WorkbenchCatalogRefreshRequested();
}

final class WorkbenchCreateSessionRequested extends WorkbenchEvent {
  const WorkbenchCreateSessionRequested({
    required this.workspaceRoot,
    this.mode = 'real',
    this.model,
    this.preset,
    this.approval,
    this.thinking,
    this.initialPrompt,
    this.attachments = const <WorkbenchAttachment>[],
    this.worktree = false,
    this.worktreeBase,
  });

  final String workspaceRoot;
  final String mode;
  final String? model;
  final String? preset;
  final String? approval;
  final String? thinking;
  final String? initialPrompt;
  final List<WorkbenchAttachment> attachments;
  final bool worktree;
  final String? worktreeBase;

  @override
  List<Object?> get props => [
        workspaceRoot,
        mode,
        model,
        preset,
        approval,
        thinking,
        initialPrompt,
        attachments,
        worktree,
        worktreeBase,
      ];
}

final class WorkbenchSelectSessionRequested extends WorkbenchEvent {
  const WorkbenchSelectSessionRequested(
    this.sessionId, {
    this.focusSeq,
    this.autoRestore = false,
  });

  final String sessionId;
  final int? focusSeq;
  final bool autoRestore;

  @override
  List<Object?> get props => [sessionId, focusSeq, autoRestore];
}

final class WorkbenchPromptSubmitted extends WorkbenchEvent {
  const WorkbenchPromptSubmitted({
    required this.text,
    this.delivery = 'steer',
    this.attachments = const <WorkbenchAttachment>[],
  });

  final String text;
  final String delivery;
  final List<WorkbenchAttachment> attachments;

  @override
  List<Object?> get props => [text, delivery, attachments];
}

final class WorkbenchPresetChanged extends WorkbenchEvent {
  const WorkbenchPresetChanged(this.preset);

  final String preset;

  @override
  List<Object?> get props => [preset];
}

final class WorkbenchPlanApproved extends WorkbenchEvent {
  const WorkbenchPlanApproved();
}

final class WorkbenchModelChanged extends WorkbenchEvent {
  const WorkbenchModelChanged(this.route);

  final String route;

  @override
  List<Object?> get props => [route];
}

final class WorkbenchInterruptRequested extends WorkbenchEvent {
  const WorkbenchInterruptRequested();
}

final class WorkbenchCompactRequested extends WorkbenchEvent {
  const WorkbenchCompactRequested();
}

final class WorkbenchGoalCleared extends WorkbenchEvent {
  const WorkbenchGoalCleared();
}

final class WorkbenchGoalPaused extends WorkbenchEvent {
  const WorkbenchGoalPaused();
}

final class WorkbenchGoalResumed extends WorkbenchEvent {
  const WorkbenchGoalResumed();
}

final class WorkbenchResumeRequested extends WorkbenchEvent {
  const WorkbenchResumeRequested();
}

final class WorkbenchForkRequested extends WorkbenchEvent {
  const WorkbenchForkRequested({this.upToSeq});

  final int? upToSeq;

  @override
  List<Object?> get props => [upToSeq];
}

final class WorkbenchArchiveSessionRequested extends WorkbenchEvent {
  const WorkbenchArchiveSessionRequested(
    this.sessionId, {
    this.archived = true,
    this.cleanupWorktree = false,
  });

  final String sessionId;
  final bool archived;
  final bool cleanupWorktree;

  @override
  List<Object?> get props => [sessionId, archived, cleanupWorktree];
}

final class WorkbenchDeleteSessionRequested extends WorkbenchEvent {
  const WorkbenchDeleteSessionRequested(this.sessionId, {this.cleanupWorktree = false});

  final String sessionId;
  final bool cleanupWorktree;

  @override
  List<Object?> get props => [sessionId, cleanupWorktree];
}

final class WorkbenchArchivedFilterToggled extends WorkbenchEvent {
  const WorkbenchArchivedFilterToggled();
}

final class WorkbenchApprovalPolicyChanged extends WorkbenchEvent {
  const WorkbenchApprovalPolicyChanged(this.approval);

  final String approval;

  @override
  List<Object?> get props => [approval];
}

final class WorkbenchRuleRemoved extends WorkbenchEvent {
  const WorkbenchRuleRemoved(this.ruleId);

  final String ruleId;

  @override
  List<Object?> get props => [ruleId];
}

final class WorkbenchApprovalResponded extends WorkbenchEvent {
  const WorkbenchApprovalResponded({
    required this.approval,
    required this.decision,
    this.saveRule = false,
  });

  final ApprovalEntity approval;
  final String decision;
  final bool saveRule;

  @override
  List<Object?> get props => [approval, decision, saveRule];
}

final class WorkbenchQuestionAnswered extends WorkbenchEvent {
  const WorkbenchQuestionAnswered({
    required this.questionId,
    required this.answer,
  });

  final String questionId;
  final Object answer;

  @override
  List<Object?> get props => [questionId, answer];
}

final class WorkbenchSnapshotDiffRequested extends WorkbenchEvent {
  const WorkbenchSnapshotDiffRequested({
    required this.fromSnapshotId,
    this.toSnapshotId,
  });

  final String fromSnapshotId;
  final String? toSnapshotId;

  @override
  List<Object?> get props => [fromSnapshotId, toSnapshotId];
}

final class WorkbenchStageRevertRequested extends WorkbenchEvent {
  const WorkbenchStageRevertRequested({this.targetSeq, this.snapshotId, this.paths});

  final int? targetSeq;
  final String? snapshotId;
  final List<String>? paths;

  @override
  List<Object?> get props => [targetSeq, snapshotId, paths];
}

final class WorkbenchRevertHunkRequested extends WorkbenchEvent {
  const WorkbenchRevertHunkRequested({required this.path, required this.patch});

  final String path;
  final String patch;

  @override
  List<Object?> get props => [path, patch];
}

final class WorkbenchCommitWorkspaceRequested extends WorkbenchEvent {
  const WorkbenchCommitWorkspaceRequested({required this.message, this.paths});

  final String message;
  final List<String>? paths;

  @override
  List<Object?> get props => [message, paths];
}

final class WorkbenchWorktreeMergeRequested extends WorkbenchEvent {
  const WorkbenchWorktreeMergeRequested({this.message});

  final String? message;

  @override
  List<Object?> get props => [message];
}

final class WorkbenchCommitRevertRequested extends WorkbenchEvent {
  const WorkbenchCommitRevertRequested();
}

final class WorkbenchCancelRevertRequested extends WorkbenchEvent {
  const WorkbenchCancelRevertRequested();
}

final class WorkbenchJobOutputRequested extends WorkbenchEvent {
  const WorkbenchJobOutputRequested(this.jobId);

  final String jobId;

  @override
  List<Object?> get props => [jobId];
}

final class WorkbenchJobInputSent extends WorkbenchEvent {
  const WorkbenchJobInputSent({required this.jobId, required this.data});

  final String jobId;
  final String data;

  @override
  List<Object?> get props => [jobId, data];
}

final class WorkbenchJobKilled extends WorkbenchEvent {
  const WorkbenchJobKilled(this.jobId);

  final String jobId;

  @override
  List<Object?> get props => [jobId];
}

final class WorkbenchExportSessionRequested extends WorkbenchEvent {
  const WorkbenchExportSessionRequested({
    required this.sessionId,
    required this.outputPath,
    this.format = 'jsonl',
  });

  final String sessionId;
  final String outputPath;
  final String format;

  @override
  List<Object?> get props => [sessionId, outputPath, format];
}

final class WorkbenchInspectorToggled extends WorkbenchEvent {
  const WorkbenchInspectorToggled();
}

final class WorkbenchInspectorOpenSet extends WorkbenchEvent {
  const WorkbenchInspectorOpenSet(this.open);

  final bool open;

  @override
  List<Object?> get props => [open];
}

final class WorkbenchInspectorTabSelected extends WorkbenchEvent {
  const WorkbenchInspectorTabSelected(this.tab, {this.toggleIfActive = false});

  final InspectorTabKind tab;
  final bool toggleIfActive;

  @override
  List<Object?> get props => [tab, toggleIfActive];
}

final class WorkbenchErrorCleared extends WorkbenchEvent {
  const WorkbenchErrorCleared();
}

final class WorkbenchStreamReconnectRequested extends WorkbenchEvent {
  const WorkbenchStreamReconnectRequested();
}

final class WorkbenchEventsReceived extends WorkbenchEvent {
  const WorkbenchEventsReceived(this.sessionId, this.events);

  final String sessionId;
  final List<EventEntity> events;

  @override
  List<Object?> get props => [sessionId, events];
}

final class WorkbenchLoadEarlierEventsRequested extends WorkbenchEvent {
  const WorkbenchLoadEarlierEventsRequested();
}

final class WorkbenchStreamDeltasReceived extends WorkbenchEvent {
  const WorkbenchStreamDeltasReceived({
    required this.sessionId,
    this.textDelta = '',
    this.reasoningDelta = '',
  });

  final String sessionId;
  final String textDelta;
  final String reasoningDelta;

  @override
  List<Object?> get props => [sessionId, textDelta, reasoningDelta];
}

final class WorkbenchStreamErrorOccurred extends WorkbenchEvent {
  const WorkbenchStreamErrorOccurred(this.sessionId, this.message, {this.statusCode});

  final String sessionId;
  final String message;
  final int? statusCode;

  @override
  List<Object?> get props => [sessionId, message, statusCode];
}

final class WorkbenchSummariesReceived extends WorkbenchEvent {
  const WorkbenchSummariesReceived(this.summaries, {this.isSnapshot = false});

  final List<SessionSummaryEntity> summaries;
  final bool isSnapshot;

  @override
  List<Object?> get props => [summaries, isSnapshot];
}

final class WorkbenchWorktreeRefreshRequested extends WorkbenchEvent {
  const WorkbenchWorktreeRefreshRequested();
}

final class WorkbenchGitStatusRefreshRequested extends WorkbenchEvent {
  const WorkbenchGitStatusRefreshRequested(this.workspaceRoot);

  final String workspaceRoot;

  @override
  List<Object?> get props => [workspaceRoot];
}


final class WorkbenchRetryPrompt extends WorkbenchEvent {
  const WorkbenchRetryPrompt(this.text);

  final String text;

  @override
  List<Object?> get props => [text];
}

final class WorkbenchForkAtSeq extends WorkbenchEvent {
  const WorkbenchForkAtSeq(this.upToSeq);

  final int upToSeq;

  @override
  List<Object?> get props => [upToSeq];
}

final class WorkbenchRollbackToSnapshot extends WorkbenchEvent {
  const WorkbenchRollbackToSnapshot(this.snapshotId);

  final String snapshotId;

  @override
  List<Object?> get props => [snapshotId];
}

final class WorkbenchRollbackToSeq extends WorkbenchEvent {
  const WorkbenchRollbackToSeq(this.targetSeq);

  final int targetSeq;

  @override
  List<Object?> get props => [targetSeq];
}

final class WorkbenchRenameSession extends WorkbenchEvent {
  const WorkbenchRenameSession(this.sessionId, this.title);

  final String sessionId;
  final String title;

  @override
  List<Object?> get props => [sessionId, title];
}

final class WorkbenchTogglePinSession extends WorkbenchEvent {
  const WorkbenchTogglePinSession(this.sessionId);

  final String sessionId;

  @override
  List<Object?> get props => [sessionId];
}

final class WorkbenchMarkSessionRead extends WorkbenchEvent {
  const WorkbenchMarkSessionRead(this.sessionId);

  final String sessionId;

  @override
  List<Object?> get props => [sessionId];
}

final class WorkbenchDraftChanged extends WorkbenchEvent {
  const WorkbenchDraftChanged(this.sessionId, this.text);

  final String sessionId;
  final String text;

  @override
  List<Object?> get props => [sessionId, text];
}

final class WorkbenchSkillsRequested extends WorkbenchEvent {
  const WorkbenchSkillsRequested();
}

final class WorkbenchThinkingLevelChanged extends WorkbenchEvent {
  const WorkbenchThinkingLevelChanged(this.level);

  final String level;

  @override
  List<Object?> get props => [level];
}

final class WorkbenchDiffScopeChanged extends WorkbenchEvent {
  const WorkbenchDiffScopeChanged({this.scope, this.fromSnapshotId, this.toSnapshotId});

  final String? scope;
  final String? fromSnapshotId;
  final String? toSnapshotId;

  @override
  List<Object?> get props => [scope, fromSnapshotId, toSnapshotId];
}

final class WorkbenchAuditVisibilityChanged extends WorkbenchEvent {
  const WorkbenchAuditVisibilityChanged(this.show);

  final bool show;

  @override
  List<Object?> get props => [show];
}

final class WorkbenchKernelHealthRequested extends WorkbenchEvent {
  const WorkbenchKernelHealthRequested();
}

final class WorkbenchSummariesConnectionChanged extends WorkbenchEvent {
  const WorkbenchSummariesConnectionChanged(this.connected);

  final bool connected;

  @override
  List<Object?> get props => [connected];
}

final class WorkbenchSummariesReconnectRequested extends WorkbenchEvent {
  const WorkbenchSummariesReconnectRequested();
}


final class WorkbenchPrefsLoaded extends WorkbenchEvent {
  const WorkbenchPrefsLoaded({
    required this.pinned,
    this.thinkingLevel,
    this.showAudit,
  });

  final Set<String> pinned;
  final String? thinkingLevel;
  final bool? showAudit;

  @override
  List<Object?> get props => [pinned, thinkingLevel, showAudit];
}

final class WorkbenchKernelHealthUpdated extends WorkbenchEvent {
  const WorkbenchKernelHealthUpdated(this.available, {this.reason});

  final bool available;
  final String? reason;

  @override
  List<Object?> get props => [available, reason];
}

final class WorkbenchSkillsUpdated extends WorkbenchEvent {
  const WorkbenchSkillsUpdated(this.skills);

  final List<SkillEntity> skills;

  @override
  List<Object?> get props => [skills];
}


final class WorkbenchDraftAppended extends WorkbenchEvent {
  const WorkbenchDraftAppended(this.text);

  final String text;

  @override
  List<Object?> get props => [text];
}


final class WorkbenchJobOutputChunk extends WorkbenchEvent {
  const WorkbenchJobOutputChunk({
    required this.jobId,
    required this.content,
    required this.nextOffset,
    this.totalBytes = 0,
    this.truncated = false,
    this.eof = false,
  });

  final String jobId;
  final String content;
  final int nextOffset;
  final int totalBytes;
  final bool truncated;
  final bool eof;

  @override
  List<Object?> get props => [jobId, content, nextOffset, totalBytes, truncated, eof];
}

final class WorkbenchJobStreamEnded extends WorkbenchEvent {
  const WorkbenchJobStreamEnded(this.jobId);

  final String jobId;

  @override
  List<Object?> get props => [jobId];
}
