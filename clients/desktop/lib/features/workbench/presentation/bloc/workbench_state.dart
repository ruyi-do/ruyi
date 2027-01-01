import 'package:equatable/equatable.dart';

import '../../domain/entities/workbench_entities.dart';
import 'inspector_tab.dart';
import 'session_view_state.dart';

class WorkbenchState extends Equatable {
  const WorkbenchState({
    this.connected = false,
    this.inspectorOpen = false,
    this.inspectorTab = InspectorTabKind.overview,
    this.showArchived = false,
    this.errorMessage,
    this.errorCode,
    this.providers = const [],
    this.models = const [],
    this.defaultModel = '',
    this.thinkingLevel = 'auto',
    this.sessions = const [],
    this.activeSessionId,
    this.session = const SessionViewState(),
    this.sessionSummaries = const {},
    this.gitStatus,
    this.worktrees = const {},
    this.lastFailedPrompt,
    this.lastFailedAttachments = const <WorkbenchAttachment>[],
    this.failedPromptNonce = 0,
    this.kernelAvailable = true,
    this.kernelError,
    this.inputHistory = const {},
    this.drafts = const {},
    this.draftAppendNonce = 0,
    this.pinnedSessionIds = const {},
    this.unreadSessionIds = const {},
    this.summaryStreamConnected = true,
    this.gitRefreshNonce = 0,
    this.skills = const [],
    this.skillsLoaded = false,
    this.showAuditCards = false,
    this.timelineFocusSeq,
    this.timelineFocusNonce = 0,
    this.actionFeedback,
    this.actionFeedbackIsError = false,
    this.actionFeedbackNonce = 0,
  });

  final bool connected;
  final bool inspectorOpen;
  final InspectorTabKind inspectorTab;
  final bool showArchived;
  final String? errorMessage;
  final String? errorCode;

  final List<ProviderEntity> providers;
  final List<ModelEntity> models;
  final String defaultModel;
  final String thinkingLevel;

  final List<SessionEntity> sessions;
  final String? activeSessionId;
  final SessionViewState session;
  final Map<String, SessionSummaryEntity> sessionSummaries;
  final GitStatusEntity? gitStatus;
  final Map<String, WorktreeStatusEntity> worktrees;

  /// Prompt text preserved when submission fails so the composer can restore it.
  final String? lastFailedPrompt;
  final List<WorkbenchAttachment> lastFailedAttachments;
  final int failedPromptNonce;
  final bool kernelAvailable;
  final String? kernelError;
  final Map<String, List<String>> inputHistory;
  final Map<String, String> drafts;
  final int draftAppendNonce;
  final Set<String> pinnedSessionIds;
  final Set<String> unreadSessionIds;
  final bool summaryStreamConnected;
  final int gitRefreshNonce;
  final List<SkillEntity> skills;
  final bool skillsLoaded;
  final bool showAuditCards;
  final int? timelineFocusSeq;
  final int timelineFocusNonce;
  final String? actionFeedback;
  final bool actionFeedbackIsError;
  final int actionFeedbackNonce;

  List<TimelineCard> get visibleCards {
    final cards = session.cards;
    if (showAuditCards) return cards;
    return cards
        .where((c) => c.kind != TimelineCardKind.audit)
        .toList(growable: false);
  }

  /// Resolves the effective workspace root for the active session, preferring
  /// its active worktree path, then its first workspace root, and finally
  /// [fallback] (typically `HostBloc.state.workspaceRoot`).
  String activeWorkspaceRoot([String fallback = '']) {
    final sid = activeSessionId;
    if (sid != null && sid.isNotEmpty) {
      final wt = worktrees[sid];
      if (wt != null && wt.exists && wt.path.isNotEmpty) {
        return wt.path;
      }
      for (final s in sessions) {
        if (s.sessionId == sid) {
          if (s.workspaceRoots.isNotEmpty && s.workspaceRoots.first.isNotEmpty) {
            return s.workspaceRoots.first;
          }
          break;
        }
      }
    }
    return fallback;
  }

  /// Returns an unconfigured provider only when the active provider is missing
  /// credentials AND no other usable provider (such as a connected Magpie
  /// endpoint with models) is available.
  ProviderEntity? get blockingUnconfiguredProvider {
    if (providers.isEmpty) return null;
    final model = session.activeModel.isEmpty ? defaultModel : session.activeModel;
    final activeProvider = model.contains('/')
        ? model.split('/').first
        : 'deepseek';
    final match = providers.where((p) => p.id == activeProvider).toList();
    if (match.isEmpty || match.first.configured) return null;
    final hasUsableAlternative = providers.any(
      (p) => p.id != activeProvider && p.configured && (!p.authOptional || p.modelCount > 0),
    );
    if (hasUsableAlternative) return null;
    return match.first;
  }

  WorkbenchState copyWith({
    bool? connected,
    bool? inspectorOpen,
    InspectorTabKind? inspectorTab,
    bool? showArchived,
    String? errorMessage,
    bool clearError = false,
    String? errorCode,
    bool clearErrorCode = false,
    List<ProviderEntity>? providers,
    List<ModelEntity>? models,
    String? defaultModel,
    String? thinkingLevel,
    List<SessionEntity>? sessions,
    String? activeSessionId,
    bool clearActiveSession = false,
    SessionViewState? session,
    Map<String, SessionSummaryEntity>? sessionSummaries,
    GitStatusEntity? gitStatus,
    bool clearGitStatus = false,
    Map<String, WorktreeStatusEntity>? worktrees,
    String? lastFailedPrompt,
    bool clearLastFailedPrompt = false,
    List<WorkbenchAttachment>? lastFailedAttachments,
    int? failedPromptNonce,
    bool? kernelAvailable,
    String? kernelError,
    bool clearKernelError = false,
    Map<String, List<String>>? inputHistory,
    Map<String, String>? drafts,
    int? draftAppendNonce,
    Set<String>? pinnedSessionIds,
    Set<String>? unreadSessionIds,
    bool? summaryStreamConnected,
    int? gitRefreshNonce,
    List<SkillEntity>? skills,
    bool? skillsLoaded,
    bool? showAuditCards,
    int? timelineFocusSeq,
    bool clearTimelineFocus = false,
    int? timelineFocusNonce,
    String? actionFeedback,
    bool? actionFeedbackIsError,
    int? actionFeedbackNonce,
  }) {
    return WorkbenchState(
      connected: connected ?? this.connected,
      inspectorOpen: inspectorOpen ?? this.inspectorOpen,
      inspectorTab: inspectorTab ?? this.inspectorTab,
      showArchived: showArchived ?? this.showArchived,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      errorCode: clearError || clearErrorCode ? null : (errorCode ?? this.errorCode),
      providers: providers ?? this.providers,
      models: models ?? this.models,
      defaultModel: defaultModel ?? this.defaultModel,
      thinkingLevel: thinkingLevel ?? this.thinkingLevel,
      sessions: sessions ?? this.sessions,
      activeSessionId: clearActiveSession ? null : (activeSessionId ?? this.activeSessionId),
      session: session ?? this.session,
      sessionSummaries: sessionSummaries ?? this.sessionSummaries,
      gitStatus: clearGitStatus ? null : (gitStatus ?? this.gitStatus),
      worktrees: worktrees ?? this.worktrees,
      lastFailedPrompt: clearLastFailedPrompt
          ? null
          : (lastFailedPrompt ?? this.lastFailedPrompt),
      lastFailedAttachments: clearLastFailedPrompt
          ? const <WorkbenchAttachment>[]
          : (lastFailedAttachments ?? this.lastFailedAttachments),
      failedPromptNonce: failedPromptNonce ?? this.failedPromptNonce,
      kernelAvailable: kernelAvailable ?? this.kernelAvailable,
      kernelError: clearKernelError ? null : (kernelError ?? this.kernelError),
      inputHistory: inputHistory ?? this.inputHistory,
      drafts: drafts ?? this.drafts,
      draftAppendNonce: draftAppendNonce ?? this.draftAppendNonce,
      pinnedSessionIds: pinnedSessionIds ?? this.pinnedSessionIds,
      unreadSessionIds: unreadSessionIds ?? this.unreadSessionIds,
      summaryStreamConnected: summaryStreamConnected ?? this.summaryStreamConnected,
      gitRefreshNonce: gitRefreshNonce ?? this.gitRefreshNonce,
      skills: skills ?? this.skills,
      skillsLoaded: skillsLoaded ?? this.skillsLoaded,
      showAuditCards: showAuditCards ?? this.showAuditCards,
      timelineFocusSeq: clearTimelineFocus
          ? null
          : (timelineFocusSeq ?? this.timelineFocusSeq),
      timelineFocusNonce: timelineFocusNonce ?? this.timelineFocusNonce,
      actionFeedback: actionFeedback ?? this.actionFeedback,
      actionFeedbackIsError: actionFeedbackIsError ?? this.actionFeedbackIsError,
      actionFeedbackNonce: actionFeedbackNonce ?? this.actionFeedbackNonce,
    );
  }

  @override
  List<Object?> get props => [
        connected,
        inspectorOpen,
        inspectorTab,
        showArchived,
        errorMessage,
        errorCode,
        providers,
        models,
        defaultModel,
        thinkingLevel,
        sessions,
        activeSessionId,
        session,
        sessionSummaries,
        gitStatus,
        worktrees,
        lastFailedPrompt,
        lastFailedAttachments,
        failedPromptNonce,
        kernelAvailable,
        kernelError,
        inputHistory,
        drafts,
        draftAppendNonce,
        pinnedSessionIds,
        unreadSessionIds,
        summaryStreamConnected,
        gitRefreshNonce,
        skills,
        skillsLoaded,
        showAuditCards,
        timelineFocusSeq,
        timelineFocusNonce,
        actionFeedback,
        actionFeedbackIsError,
        actionFeedbackNonce,
      ];
}
