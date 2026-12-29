import 'package:equatable/equatable.dart';

import '../../domain/entities/workbench_entities.dart';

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
  });

  final String workspaceRoot;
  final String mode;

  @override
  List<Object?> get props => [workspaceRoot, mode];
}

final class WorkbenchSelectSessionRequested extends WorkbenchEvent {
  const WorkbenchSelectSessionRequested(this.sessionId);

  final String sessionId;

  @override
  List<Object?> get props => [sessionId];
}

final class WorkbenchPromptSubmitted extends WorkbenchEvent {
  const WorkbenchPromptSubmitted({required this.text, this.delivery = 'steer'});

  final String text;
  final String delivery;

  @override
  List<Object?> get props => [text, delivery];
}

final class WorkbenchPresetChanged extends WorkbenchEvent {
  const WorkbenchPresetChanged(this.preset);

  final String preset;

  @override
  List<Object?> get props => [preset];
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

final class WorkbenchResumeRequested extends WorkbenchEvent {
  const WorkbenchResumeRequested();
}

final class WorkbenchForkRequested extends WorkbenchEvent {
  const WorkbenchForkRequested();
}

final class WorkbenchArchiveSessionRequested extends WorkbenchEvent {
  const WorkbenchArchiveSessionRequested(this.sessionId, {this.archived = true});

  final String sessionId;
  final bool archived;

  @override
  List<Object?> get props => [sessionId, archived];
}

final class WorkbenchDeleteSessionRequested extends WorkbenchEvent {
  const WorkbenchDeleteSessionRequested(this.sessionId);

  final String sessionId;

  @override
  List<Object?> get props => [sessionId];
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
  final String answer;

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
  const WorkbenchStageRevertRequested({this.targetSeq, this.snapshotId});

  final int? targetSeq;
  final String? snapshotId;

  @override
  List<Object?> get props => [targetSeq, snapshotId];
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

final class WorkbenchErrorCleared extends WorkbenchEvent {
  const WorkbenchErrorCleared();
}

final class WorkbenchEventsReceived extends WorkbenchEvent {
  const WorkbenchEventsReceived(this.sessionId, this.events);

  final String sessionId;
  final List<EventEntity> events;

  @override
  List<Object?> get props => [sessionId, events];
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
  const WorkbenchStreamErrorOccurred(this.sessionId, this.message);

  final String sessionId;
  final String message;

  @override
  List<Object?> get props => [sessionId, message];
}

final class WorkbenchSummariesReceived extends WorkbenchEvent {
  const WorkbenchSummariesReceived(this.summaries, {this.isSnapshot = false});

  final List<SessionSummaryEntity> summaries;
  final bool isSnapshot;

  @override
  List<Object?> get props => [summaries, isSnapshot];
}

final class WorkbenchGitStatusRefreshRequested extends WorkbenchEvent {
  const WorkbenchGitStatusRefreshRequested(this.workspaceRoot);

  final String workspaceRoot;

  @override
  List<Object?> get props => [workspaceRoot];
}
