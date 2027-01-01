import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/code_highlighter.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../../host_connection/presentation/bloc/host_event.dart';
import '../../domain/entities/workbench_entities.dart';
import '../../domain/usecases/diff_parser.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';
import 'icon_rail.dart';
import 'mermaid_preview.dart';
import 'session_error_card.dart';
import 'session_error_view.dart';
import 'trust_bar.dart';

part 'timeline_markdown.dart';

class TimelinePane extends StatefulWidget {
  const TimelinePane({
    super.key,
    required this.scrollController,
    this.onOpenDiffTab,
    this.onQuickPrompt,
    this.searchOpen = false,
    this.onCloseSearch,
    this.floatingLeftRailInset = 0,
    this.onOpenHost,
    this.onSwitchModel,
    this.errorRetryFocusNode,
  });

  final ScrollController scrollController;
  final VoidCallback? onOpenDiffTab;
  final ValueChanged<String>? onQuickPrompt;
  final bool searchOpen;
  final VoidCallback? onCloseSearch;
  final double floatingLeftRailInset;
  final VoidCallback? onOpenHost;
  final VoidCallback? onSwitchModel;
  final FocusNode? errorRetryFocusNode;

  /// Returns true only when fields rendered by the outer [TimelinePane] shell
  /// change. Per-token [SessionViewState.streamingText] and
  /// [SessionViewState.streamingReasoning] deltas are isolated inside
  /// [_StreamingCard], so the shell only rebuilds when streaming starts/stops.
  static bool shouldRebuild(WorkbenchState p, WorkbenchState n) {
    final pHasStreaming =
        p.session.streamingText.isNotEmpty ||
        p.session.streamingReasoning.isNotEmpty;
    final nHasStreaming =
        n.session.streamingText.isNotEmpty ||
        n.session.streamingReasoning.isNotEmpty;
    return p.connected != n.connected ||
        p.activeSessionId != n.activeSessionId ||
        p.session.cards != n.session.cards ||
        p.session.hasOlderEvents != n.session.hasOlderEvents ||
        p.session.loadingEarlierEvents != n.session.loadingEarlierEvents ||
        p.session.trustByTurn != n.session.trustByTurn ||
        p.session.planSteps != n.session.planSteps ||
        p.session.goal != n.session.goal ||
        p.session.preset != n.session.preset ||
        p.session.planApprovalPending != n.session.planApprovalPending ||
        p.session.goalPendingAction != n.session.goalPendingAction ||
        p.showAuditCards != n.showAuditCards ||
        p.session.activeDiff != n.session.activeDiff ||
        p.session.turnRunning != n.session.turnRunning ||
        pHasStreaming != nHasStreaming ||
        p.errorMessage != n.errorMessage ||
        p.session.optimisticPrompt != n.session.optimisticPrompt ||
        p.timelineFocusSeq != n.timelineFocusSeq ||
        p.timelineFocusNonce != n.timelineFocusNonce;
  }

  @override
  State<TimelinePane> createState() => _TimelinePaneState();
}

class _TimelinePaneState extends State<TimelinePane> {
  static const _diffParser = UnifiedDiffParser();
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final GlobalKey _focusAnchorKey = GlobalKey();
  String _searchQuery = '';
  int _searchHitIndex = 0;
  bool _pinnedToBottom = true;
  bool _scrollToBottomScheduled = false;
  bool _scrollCalibrationScheduled = false;
  bool _diffSummaryExpanded = false;
  Timer? _focusHighlightTimer;
  int? _highlightedSeq;
  int? _pendingFocusSeq;
  int _lastFocusNonce = 0;
  String? _lastFocusSessionId;
  int _focusScrollAttempts = 0;
  int? _focusGroupIndex;
  int _focusGroupCount = 0;
  final Map<String, BuildContext> _anchorContexts = <String, BuildContext>{};
  String? _prependAnchorKeyId;
  double? _prependAnchorDy;
  double? _prependAnchorAvgHeight;
  int? _prependOldGroupCount;
  int _lastCardCount = 0;
  String? _lastErrorMessage;
  List<TimelineCard>? _derivedCardsSource;
  bool _derivedShowAudit = false;
  bool _derivedFiltering = false;
  String _derivedQuery = '';
  List<TimelineCard> _derivedVisibleCards = const <TimelineCard>[];
  List<TimelineCard> _derivedDedupedCards = const <TimelineCard>[];
  Map<int, String> _derivedApprovalOutcome = const <int, String>{};
  int? _derivedLastAssistantSeq;
  List<List<TimelineCard>> _derivedGrouped = const <List<TimelineCard>>[];
  bool _derivedHasRunningTool = false;
  String? _cachedDiffText;
  String? _pendingDiffText;
  List<DiffFileSection> _cachedDiffSections = const <DiffFileSection>[];
  int _cachedDiffAdded = 0;
  int _cachedDiffRemoved = 0;

  void _ensureDiffParsed(String? rawDiff) {
    if (rawDiff == null || rawDiff.isEmpty) {
      _pendingDiffText = null;
      if (_cachedDiffText != null) {
        _cachedDiffText = null;
        _cachedDiffSections = const <DiffFileSection>[];
        _cachedDiffAdded = 0;
        _cachedDiffRemoved = 0;
      }
      return;
    }
    if (identical(rawDiff, _cachedDiffText) || rawDiff == _cachedDiffText) {
      _pendingDiffText = null;
      return;
    }
    if (rawDiff.length < UnifiedDiffParser.asyncIsolateThreshold) {
      _pendingDiffText = null;
      final sections = _diffParser.parseSections(rawDiff);
      _cachedDiffText = rawDiff;
      _cachedDiffSections = sections;
      _cachedDiffAdded = sections.fold<int>(0, (sum, s) => sum + s.addedCount);
      _cachedDiffRemoved = sections.fold<int>(0, (sum, s) => sum + s.removedCount);
      return;
    }
    if (identical(rawDiff, _pendingDiffText) || rawDiff == _pendingDiffText) {
      return;
    }
    _pendingDiffText = rawDiff;
    unawaited(_parseDiffAsync(rawDiff));
  }

  Future<void> _parseDiffAsync(String rawDiff) async {
    final sections = await _diffParser.parseSectionsAsync(rawDiff);
    if (!mounted) return;
    if (!identical(rawDiff, _pendingDiffText) && rawDiff != _pendingDiffText) {
      return;
    }
    setState(() {
      _cachedDiffText = rawDiff;
      _pendingDiffText = null;
      _cachedDiffSections = sections;
      _cachedDiffAdded = sections.fold<int>(0, (sum, s) => sum + s.addedCount);
      _cachedDiffRemoved = sections.fold<int>(0, (sum, s) => sum + s.removedCount);
    });
  }

  @override
  void initState() {
    super.initState();
    widget.scrollController.addListener(_onScroll);
    if (widget.searchOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(covariant TimelinePane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.searchOpen && !oldWidget.searchOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    } else if (!widget.searchOpen && oldWidget.searchOpen) {
      _focusHighlightTimer?.cancel();
      _searchCtrl.clear();
      _searchQuery = '';
      _searchHitIndex = 0;
      _highlightedSeq = null;
      _pendingFocusSeq = null;
    }
  }

  @override
  void dispose() {
    _focusHighlightTimer?.cancel();
    widget.scrollController.removeListener(_onScroll);
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!widget.scrollController.hasClients) return;
    final pos = widget.scrollController.position;
    final nearBottom = (pos.maxScrollExtent - pos.pixels) <= 80;
    if (nearBottom != _pinnedToBottom) {
      setState(() => _pinnedToBottom = nearBottom);
    }
  }

  void _onSearchChanged(String value) {
    _focusHighlightTimer?.cancel();
    setState(() {
      _searchQuery = value;
      _searchHitIndex = 0;
      _highlightedSeq = null;
      _pendingFocusSeq = null;
    });
    if (value.trim().isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.scrollController.hasClients) return;
      widget.scrollController.jumpTo(0);
    });
  }

  void _clearSearch() {
    _focusHighlightTimer?.cancel();
    _searchCtrl.clear();
    setState(() {
      _searchQuery = '';
      _searchHitIndex = 0;
      _highlightedSeq = null;
      _pendingFocusSeq = null;
    });
  }

  void _stepSearchHit(int delta) {
    final hits = _derivedDedupedCards;
    if (!widget.searchOpen || _searchQuery.trim().isEmpty || hits.isEmpty) return;
    final current = _searchHitIndex.clamp(0, hits.length - 1);
    final next = (current + delta) % hits.length;
    final seq = hits[next].seq;
    setState(() {
      _searchHitIndex = next;
      _highlightedSeq = seq;
      _pendingFocusSeq = seq;
      _focusScrollAttempts = 0;
    });
    _focusHighlightTimer?.cancel();
    _focusHighlightTimer = Timer(const Duration(milliseconds: 2600), () {
      if (!mounted) return;
      setState(() => _highlightedSeq = null);
    });
    _scheduleFocusReveal();
  }

  void _scheduleScrollToBottom() {
    if (_scrollToBottomScheduled) return;
    _scrollToBottomScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToBottomScheduled = false;
      if (!mounted || !_pinnedToBottom || _pendingFocusSeq != null) return;
      _scrollToBottom();
    });
  }

  void _scrollToBottom({bool animate = true}) {
    if (!widget.scrollController.hasClients) return;
    final pos = widget.scrollController.position;
    final prevMaxExtent = pos.maxScrollExtent;
    if ((prevMaxExtent - pos.pixels).abs() > 0.5) {
      pos.jumpTo(prevMaxExtent);
    }
    if (_scrollCalibrationScheduled) return;
    _scrollCalibrationScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollCalibrationScheduled = false;
      if (!mounted || !widget.scrollController.hasClients || !_pinnedToBottom) {
        return;
      }
      final settled = widget.scrollController.position;
      if (settled.maxScrollExtent > prevMaxExtent + 0.5 &&
          (settled.maxScrollExtent - settled.pixels).abs() > 1) {
        settled.jumpTo(settled.maxScrollExtent);
      }
    });
  }

  void _scheduleFocusReveal() {
    if (_pendingFocusSeq == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryRevealFocus());
  }

  void _beginLoadEarlierEvents() {
    final sid = context.read<WorkbenchBloc>().state.activeSessionId ?? '';
    String? anchorId;
    double? anchorDy;
    var heightSum = 0.0;
    var heightCount = 0;
    for (final entry in _derivedGrouped) {
      final id = '$sid:${entry.first.seq}';
      final box = _anchorContexts[id]?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      heightSum += box.size.height;
      heightCount++;
      if (anchorId != null) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      if (top + box.size.height <= 48) continue;
      anchorId = id;
      anchorDy = top;
    }
    _prependAnchorKeyId = anchorId;
    _prependAnchorDy = anchorDy;
    _prependAnchorAvgHeight =
        heightCount > 0 ? heightSum / heightCount : null;
    _prependOldGroupCount = _derivedGrouped.length;
    context
        .read<WorkbenchBloc>()
        .add(const WorkbenchLoadEarlierEventsRequested());
  }

  void _schedulePrependAnchorRestore() {
    if (_prependAnchorKeyId == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final keyId = _prependAnchorKeyId;
      final oldDy = _prependAnchorDy;
      final avg = _prependAnchorAvgHeight;
      final oldCount = _prependOldGroupCount;
      if (keyId == null || oldDy == null || !widget.scrollController.hasClients) {
        _clearPrependAnchor();
        return;
      }
      final added =
          oldCount == null ? 0 : _derivedGrouped.length - oldCount;
      if (added > 0 && avg != null && avg > 0) {
        final pos = widget.scrollController.position;
        widget.scrollController.jumpTo(
          (pos.pixels + added * avg)
              .clamp(pos.minScrollExtent, pos.maxScrollExtent),
        );
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _refinePrependAnchor(keyId, oldDy),
        );
        return;
      }
      _refinePrependAnchor(keyId, oldDy);
    });
  }

  void _refinePrependAnchor(String keyId, double oldDy) {
    if (!mounted) return;
    _clearPrependAnchor();
    if (!widget.scrollController.hasClients) return;
    final box = _anchorContexts[keyId]?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return;
    final delta = box.localToGlobal(Offset.zero).dy - oldDy;
    if (delta.abs() < 0.5) return;
    final pos = widget.scrollController.position;
    widget.scrollController.jumpTo(
      (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent),
    );
  }

  void _clearPrependAnchor() {
    _prependAnchorKeyId = null;
    _prependAnchorDy = null;
    _prependAnchorAvgHeight = null;
    _prependOldGroupCount = null;
  }

  void _tryRevealFocus() {
    if (!mounted || _pendingFocusSeq == null) return;
    final anchorContext = _focusAnchorKey.currentContext;
    if (anchorContext != null) {
      Scrollable.ensureVisible(
        anchorContext,
        alignment: 0.32,
        duration: RuyiMotion.effective(context, RuyiMotion.panel),
        curve: RuyiMotion.curve,
      );
      _pendingFocusSeq = null;
      _focusScrollAttempts = 0;
      return;
    }
    if (_focusScrollAttempts >= 3 ||
        !widget.scrollController.hasClients ||
        _focusGroupCount <= 0) {
      return;
    }
    final pos = widget.scrollController.position;
    final maxIndex = (_focusGroupCount - 1).clamp(1, 1 << 30);
    final targetIndex = (_focusGroupIndex ?? 0).clamp(0, maxIndex);
    final target = (pos.maxScrollExtent * (targetIndex / maxIndex))
        .clamp(0.0, pos.maxScrollExtent);
    pos.jumpTo(target);
    _focusScrollAttempts++;
    _scheduleFocusReveal();
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<WorkbenchBloc, WorkbenchState>(
      listenWhen: (p, n) =>
          p.activeSessionId != n.activeSessionId ||
          p.errorMessage != n.errorMessage ||
          p.session.cards.length != n.session.cards.length ||
          p.session.streamingText.length != n.session.streamingText.length ||
          p.session.streamingReasoning.length != n.session.streamingReasoning.length ||
          p.session.optimisticPrompt != n.session.optimisticPrompt ||
          p.timelineFocusNonce != n.timelineFocusNonce,
      listener: (context, state) {
        var focusChanged = false;
        if (state.activeSessionId != _lastFocusSessionId) {
          _lastFocusSessionId = state.activeSessionId;
          _pendingFocusSeq = null;
          _highlightedSeq = null;
          _focusScrollAttempts = 0;
          _clearPrependAnchor();
          focusChanged = true;
        }
        if (state.timelineFocusNonce != _lastFocusNonce) {
          _lastFocusNonce = state.timelineFocusNonce;
          final seq = state.timelineFocusSeq;
          if (seq != null && seq >= 0) {
            _highlightedSeq = seq;
            _pendingFocusSeq = seq;
            _focusScrollAttempts = 0;
            focusChanged = true;
            _focusHighlightTimer?.cancel();
            _focusHighlightTimer = Timer(const Duration(milliseconds: 2600), () {
              if (!mounted) return;
              setState(() => _highlightedSeq = null);
            });
          }
        }
        if (focusChanged && mounted) {
          setState(() {});
        }
        final cardsChanged = state.session.cards.length != _lastCardCount;
        _lastCardCount = state.session.cards.length;
        if (cardsChanged &&
            !state.session.loadingEarlierEvents &&
            _prependAnchorKeyId != null) {
          _schedulePrependAnchorRestore();
        }
        if (cardsChanged && _pendingFocusSeq != null) {
          _scheduleFocusReveal();
        }
        final hasStreaming =
            state.session.streamingText.isNotEmpty ||
                state.session.streamingReasoning.isNotEmpty;
        final errorAppeared = state.errorMessage != null &&
            state.errorMessage != _lastErrorMessage;
        _lastErrorMessage = state.errorMessage;
        if (_pendingFocusSeq == null &&
            _pinnedToBottom &&
            (state.session.cards.isNotEmpty ||
                hasStreaming ||
                errorAppeared ||
                (state.session.optimisticPrompt ?? '').trim().isNotEmpty)) {
          _scheduleScrollToBottom();
        }
      },
      buildWhen: TimelinePane.shouldRebuild,
      builder: (context, state) {
        final palette = context.palette;
        final l10n = context.l10n;
        if (state.activeSessionId == null) {
          final workspaceRoot = context.select((HostBloc b) => b.state.workspaceRoot);
          final wsName = p.basename(workspaceRoot).isEmpty
              ? workspaceRoot
              : p.basename(workspaceRoot);
          return Container(
            color: palette.bgCanvas,
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(RuyiRadius.lg),
                          border: Border.all(color: palette.borderHairline),
                          boxShadow: context.tokens.elevationMid,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Image.asset(
                          'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_128.png',
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                            color: palette.accentSoft,
                            child: HugeIcon(
                              icon: RuyiIcons.sparkles,
                              color: palette.accent,
                              size: 26,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        l10n.selectOrCreateSession,
                        textAlign: TextAlign.center,
                        style: RuyiTextStyles.display.copyWith(
                          
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.4,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (wsName.isNotEmpty)
                        Tooltip(
                          message: workspaceRoot,
                          child: InkWell(
                            onTap: () async {
                              final picked = await MacosBridge.pickDirectory(
                                initialPath: workspaceRoot,
                              );
                              if (picked != null &&
                                  picked.isNotEmpty &&
                                  context.mounted) {
                                context
                                    .read<HostBloc>()
                                    .add(HostWorkspacePicked(picked));
                              }
                            },
                            borderRadius: BorderRadius.circular(RuyiRadius.xl),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: palette.bgSidebar,
                                borderRadius: BorderRadius.circular(RuyiRadius.xl),
                                border: Border.all(color: palette.borderHairline),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  HugeIcon(
                                    icon: RuyiIcons.folder,
                                    size: 13.5,
                                    color: palette.textSecondary,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      wsName,
                                      overflow: TextOverflow.ellipsis,
                                      style: RuyiTextStyles.label.copyWith(
                                        
                                        color: palette.textSecondary,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: state.connected
                            ? () => context.read<WorkbenchBloc>().add(
                                  WorkbenchCreateSessionRequested(
                                    workspaceRoot: workspaceRoot,
                                  ),
                                )
                            : null,
                        icon: HugeIcon(
                          icon: RuyiIcons.add,
                          size: 16,
                          color: state.connected
                              ? Theme.of(context).colorScheme.onPrimary
                              : palette.textMuted,
                        ),
                        label: Text(l10n.createSession),
                      ),
                      if (widget.onQuickPrompt != null) ...[
                        const SizedBox(height: 14),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final item in [
                              (
                                tr(context, en: 'Explain this repo', zh: '解释当前仓库'),
                                tr(
                                  context,
                                  en: 'Explain the structure of this repository and its key entry points.',
                                  zh: '解释当前仓库的目录结构和关键入口文件。',
                                ),
                              ),
                              (
                                tr(context, en: 'Review uncommitted changes', zh: '检查未提交改动'),
                                tr(
                                  context,
                                  en: 'Review the uncommitted changes in this workspace and call out risks.',
                                  zh: '检查当前工作区未提交的改动并指出潜在风险。',
                                ),
                              ),
                              (
                                tr(context, en: 'Run tests and diagnose', zh: '跑测试并定位失败'),
                                tr(
                                  context,
                                  en: 'Find the relevant test command, run it, and diagnose any failures.',
                                  zh: '找到相关的测试命令并运行，定位任何失败原因。',
                                ),
                              ),
                            ])
                              ActionChip(
                                label: Text(item.$1, style: RuyiTextStyles.caption),
                                onPressed: () => widget.onQuickPrompt!(item.$2),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 16),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 10,
                        runSpacing: 6,
                        children: [
                          _OnboardHint(
                            keys: '⌘N',
                            label: tr(context, en: 'New session', zh: '新建会话'),
                          ),
                          _OnboardHint(
                            keys: '⌘K',
                            label: tr(context, en: 'Command center', zh: '命令中心'),
                          ),
                          _OnboardHint(
                            keys: '⌘O',
                            label: tr(context, en: 'Open workspace', zh: '打开工作区'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        tr(
                          context,
                          en: 'Tip: real turns run in your workspace with shadow-git snapshots; use /dry-run to simulate or /replay to reuse recorded effects.',
                          zh: '提示：real 模式会在工作区真实执行并自动记录 Shadow-Git 快照；使用 /dry-run 预演，或 /replay 回放已记录的效应。',
                        ),
                        textAlign: TextAlign.center,
                        style: RuyiTextStyles.caption.copyWith( height: 1.45, color: palette.textMuted),
                      ),
                    ],
                  ),
                ),
              ),
              ),
            ),
          );
        }

        final diff = state.session.activeDiff;
        _ensureDiffParsed(diff?.diff);
        final sections = _cachedDiffSections;
        final totalAdded = _cachedDiffAdded;
        final totalRemoved = _cachedDiffRemoved;
        final cardsIdentity = state.session.cards;
        final trimmedQuery = _searchQuery.trim().toLowerCase();
        final filtering = widget.searchOpen && trimmedQuery.isNotEmpty;
        if (!identical(cardsIdentity, _derivedCardsSource) ||
            state.showAuditCards != _derivedShowAudit ||
            filtering != _derivedFiltering ||
            trimmedQuery != _derivedQuery) {
          final allVisibleCards = state.showAuditCards
              ? cardsIdentity
              : cardsIdentity
                  .where(
                    (c) =>
                        c.kind != TimelineCardKind.audit &&
                        !_isSeriesDividerCard(c),
                  )
                  .toList(growable: false);
          final visible = filtering
              ? allVisibleCards
                  .where(
                    (c) =>
                        c.title.toLowerCase().contains(trimmedQuery) ||
                        c.body.toLowerCase().contains(trimmedQuery),
                  )
                  .toList(growable: false)
              : allVisibleCards;
          final collapsed = _collapseResolvedApprovals(visible);
          int? lastAssistantSeq;
          for (var i = collapsed.cards.length - 1; i >= 0; i--) {
            if (collapsed.cards[i].kind == TimelineCardKind.assistant) {
              lastAssistantSeq = collapsed.cards[i].seq;
              break;
            }
          }
          _derivedCardsSource = cardsIdentity;
          _derivedShowAudit = state.showAuditCards;
          _derivedFiltering = filtering;
          _derivedQuery = trimmedQuery;
          _derivedVisibleCards = visible;
          _derivedDedupedCards = collapsed.cards;
          _derivedApprovalOutcome = collapsed.approvalOutcomeByToolSeq;
          _derivedLastAssistantSeq = lastAssistantSeq;
          _derivedGrouped = _groupTimelineCards(collapsed.cards);
          _derivedHasRunningTool = collapsed.cards.any(
            (c) => c.kind == TimelineCardKind.tool && c.toolStatus == 'running',
          );
        }
        final visibleCards = _derivedVisibleCards;
        final dedupedCards = _derivedDedupedCards;
        final searchHitCount = filtering ? dedupedCards.length : 0;
        final searchHitIndex = searchHitCount == 0
            ? 0
            : _searchHitIndex.clamp(0, searchHitCount - 1);
        final approvalOutcomeByToolSeq = _derivedApprovalOutcome;
        final lastAssistantSeq = _derivedLastAssistantSeq;
        final grouped = _derivedGrouped;
        final hasRunningTool = _derivedHasRunningTool;
        final focusGroupIndex = _focusGroupIndexForSeq(
          grouped,
          _highlightedSeq ?? _pendingFocusSeq,
        );
        _focusGroupIndex = focusGroupIndex;
        _focusGroupCount = grouped.length;
        final hasDiffSummary = diff != null && diff.paths.isNotEmpty;
        final showJump = !_pinnedToBottom && visibleCards.isNotEmpty;
        final showOlderEvents = !filtering &&
            (state.session.hasOlderEvents ||
                state.session.loadingEarlierEvents);

        final hasStreaming =
            !filtering &&
            (state.session.streamingText.isNotEmpty || state.session.streamingReasoning.isNotEmpty);
        final sseError = state.errorMessage != null &&
                state.errorMessage!.startsWith('SSE stream error:')
            ? state.errorMessage
            : null;
        final hostConnection = context.select(
          (HostBloc b) => (b.state.errorMessage, b.state.isConnected),
        );
        final errorView = SessionErrorView.from(
          sseError: sseError,
          hostError: hostConnection.$1,
          isConnected: hostConnection.$2,
        );
        return Container(
          color: palette.bgCanvas,
          child: Column(
            children: [
              if (state.session.goal != null)
                _GoalBanner(
                  goal: state.session.goal!,
                  pendingAction: state.session.goalPendingAction,
                ),
              Expanded(
                child: Stack(
                  children: [
                    Builder(
                      builder: (context) {
                        if (filtering && dedupedCards.isEmpty) {
                          return Center(
                            child: Text(
                              tr(
                                context,
                                en: 'No messages match "$_searchQuery"',
                                zh: '没有匹配“$_searchQuery”的消息',
                              ),
                              style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                            ),
                          );
                        }
                        final optimistic =
                            filtering ? '' : (state.session.optimisticPrompt ?? '').trim();
                        final showOptimistic = optimistic.isNotEmpty;
                        final showWaiting =
                            !filtering &&
                            state.session.turnRunning &&
                            !hasStreaming &&
                            !hasRunningTool;
                        final tailCount = (showOptimistic ? 1 : 0) +
                            (hasStreaming ? 1 : 0) +
                            (showWaiting ? 1 : 0) +
                            (errorView != null ? 1 : 0);
                        final olderCount = showOlderEvents ? 1 : 0;
                        return LayoutBuilder(
                          builder: (context, listConstraints) {
                            const baseLeft = 24.0;
                            const baseRight = 24.0;
                            final leftPad = floatingLeftRailPadding(
                              availableWidth: listConstraints.maxWidth,
                              baseLeft: baseLeft,
                              baseRight: baseRight,
                              floatingLeftRailInset: widget.floatingLeftRailInset,
                            );
                            return ListView.builder(
                          controller: widget.scrollController,
                          physics: const ClampingScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(
                            leftPad,
                            widget.searchOpen ? 56 : 16,
                            baseRight,
                            16,
                          ),
                          itemCount: olderCount + grouped.length + tailCount,
                          itemBuilder: (context, index) {
                            Widget cardWidget;
                            final contentIndex = showOlderEvents ? index - 1 : index;
                            if (showOlderEvents && index == 0) {
                              cardWidget = _LoadEarlierEventsButton(
                                loading: state.session.loadingEarlierEvents,
                                onLoad: _beginLoadEarlierEvents,
                              );
                            } else if (contentIndex < grouped.length) {
                              final entry = grouped[contentIndex];
                              if (entry.length > 1) {
                                cardWidget = _ToolGroupCard(
                                  key: ValueKey('${state.activeSessionId ?? ''}:grp:${entry.first.seq}:$index'),
                                  cards: entry,
                                  approvalOutcomeByToolSeq: approvalOutcomeByToolSeq,
                                );
                              } else {
                                final card = entry.first;
                                final isTurnEnd = card.kind == TimelineCardKind.system &&
                                    (card.title == 'turn/end' ||
                                        card.title.startsWith('turn/abort') ||
                                        card.title.startsWith('turn/cancel') ||
                                        card.title.startsWith('turn/interrupt'));
                                final trust =
                                    isTurnEnd ? state.session.trustByTurn[card.turnIndex] : null;
                                if (trust != null) {
                                  String? messageText;
                                  for (var j = contentIndex - 1; j >= 0; j--) {
                                    final prev = grouped[j].first;
                                    if (card.turnIndex != null &&
                                        prev.turnIndex != null &&
                                        prev.turnIndex != card.turnIndex) {
                                      break;
                                    }
                                    if (prev.kind == TimelineCardKind.assistant &&
                                        prev.body.trim().isNotEmpty) {
                                      messageText = prev.body;
                                      break;
                                    }
                                  }
                                  cardWidget = TurnTrustBar(
                                    stats: trust,
                                    messageText: messageText,
                                    onOpenDiffTab: widget.onOpenDiffTab,
                                  );
                                } else {
                                  bool hasTurnFooter = false;
                                  if (card.kind == TimelineCardKind.assistant &&
                                      contentIndex + 1 < grouped.length) {
                                    final nextEntry = grouped[contentIndex + 1];
                                    if (nextEntry.length == 1) {
                                      final nextCard = nextEntry.first;
                                      final nextIsTurnEnd =
                                          nextCard.kind == TimelineCardKind.system &&
                                              (nextCard.title == 'turn/end' ||
                                                  nextCard.title.startsWith('turn/abort') ||
                                                  nextCard.title.startsWith('turn/cancel') ||
                                                  nextCard.title.startsWith('turn/interrupt'));
                                      if (nextIsTurnEnd &&
                                          nextCard.turnIndex == card.turnIndex &&
                                          state.session.trustByTurn[nextCard.turnIndex] != null) {
                                        hasTurnFooter = true;
                                      }
                                    }
                                  }
                                  cardWidget = _CardItem(
                                    key: ValueKey('${state.activeSessionId ?? ''}:${card.seq}:${card.kind.name}:$index'),
                                    card: card,
                                    hideAssistantFooter:
                                        hasTurnFooter && !state.showAuditCards,
                                    hideAssistantMeta: !state.showAuditCards &&
                                        _isIntermediateAssistant(grouped, contentIndex),
                                    approvalOutcome: approvalOutcomeByToolSeq[card.seq],
                                    canApprovePlan: state.session.preset == 'plan',
                                    planApprovalPending:
                                        state.session.planApprovalPending,
                                    alwaysShowActions: card.kind == TimelineCardKind.assistant &&
                                        card.seq == lastAssistantSeq,
                                  );
                                }
                              }
                            } else {
                              var tailIndex = contentIndex - grouped.length;
                              Widget? tailWidget;
                              if (showOptimistic) {
                                if (tailIndex == 0) {
                                  tailWidget = _OptimisticUserBubble(text: optimistic);
                                }
                                tailIndex -= 1;
                              }
                              if (tailWidget == null && hasStreaming) {
                                if (tailIndex == 0) {
                                  tailWidget = _StreamingCard(
                                    key: ValueKey('streaming:${state.activeSessionId ?? ''}'),
                                  );
                                }
                                tailIndex -= 1;
                              }
                              if (tailWidget == null && showWaiting) {
                                if (tailIndex == 0) {
                                  tailWidget = const _WaitingIndicator();
                                }
                                tailIndex -= 1;
                              }
                              if (tailWidget == null && errorView != null) {
                                tailWidget = SessionErrorCard(
                                  key: ValueKey(
                                    'session_error_${errorView.kind.name}_${state.activeSessionId ?? ''}',
                                  ),
                                  view: errorView,
                                  retryFocusNode: widget.errorRetryFocusNode,
                                  onRetry: () => context
                                      .read<WorkbenchBloc>()
                                      .add(const WorkbenchStreamReconnectRequested()),
                                  onSwitchModel: widget.onSwitchModel ?? () {},
                                  onOpenHost: widget.onOpenHost ?? () {},
                                );
                              }
                              cardWidget = tailWidget!;
                            }
                            final isFocusTarget =
                                focusGroupIndex == contentIndex;
                            final showFocusHighlight =
                                isFocusTarget && _highlightedSeq != null;
                            final groupAnchorId = contentIndex >= 0 &&
                                    contentIndex < grouped.length
                                ? '${state.activeSessionId ?? ''}:${grouped[contentIndex].first.seq}'
                                : null;
                            return _AnchorProbe(
                              anchorId: groupAnchorId,
                              registry: _anchorContexts,
                              child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: RuyiLayout.timelineMaxWidth,
                                ),
                                child: SizedBox(
                                  width: double.infinity,
                                  child: Container(
                                    key: isFocusTarget
                                        ? _focusAnchorKey
                                        : null,
                                    child: AnimatedContainer(
                                      key: showFocusHighlight
                                          ? const ValueKey(
                                              'timeline-focus-highlight',
                                            )
                                          : null,
                                      duration: RuyiMotion.micro,
                                      padding: EdgeInsets.all(
                                        showFocusHighlight ? 6 : 0,
                                      ),
                                      decoration: showFocusHighlight
                                          ? BoxDecoration(
                                              color: palette.accent
                                                  .withValues(alpha: 0.07),
                                              borderRadius:
                                                  RuyiRadius.radiusMd,
                                              border: Border.all(
                                                color: palette.accent
                                                    .withValues(alpha: 0.28),
                                              ),
                                            )
                                          : null,
                                      child: SelectionArea(
                                        child: RepaintBoundary(
                                          child: cardWidget,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ));
                          },
                        );
                          },
                        );
                      },
                    ),
                    if (widget.searchOpen)
                      Positioned(
                        top: 10,
                        right: 20,
                        child: CallbackShortcuts(
                          bindings: {
                            const SingleActivator(LogicalKeyboardKey.escape): () {
                              widget.onCloseSearch?.call();
                            },
                          },
                          child: Material(
                            color: palette.bgCanvas,
                            elevation: 4,
                            shadowColor: context.tokens.overlayColor.withValues(alpha: 0.14),
                            borderRadius: RuyiRadius.radiusMd,
                            child: Container(
                              width: 360,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                borderRadius: RuyiRadius.radiusMd,
                                border: Border.all(color: palette.borderHairline),
                              ),
                              child: Row(
                                children: [
                                  HugeIcon(
                                    icon: RuyiIcons.search,
                                    size: 14,
                                    color: palette.textMuted,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: TextField(
                                      controller: _searchCtrl,
                                      focusNode: _searchFocus,
                                      style: RuyiTextStyles.caption.copyWith(color: palette.textPrimary),
                                      decoration: InputDecoration(
                                        isDense: true,
                                        border: InputBorder.none,
                                        hintText: tr(
                                          context,
                                          en: 'Search in conversation…',
                                          zh: '搜索当前会话…',
                                        ),
                                        hintStyle: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                                      ),
                                      onChanged: _onSearchChanged,
                                      onSubmitted: (_) => _stepSearchHit(1),
                                    ),
                                  ),
                                  if (filtering)
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '${searchHitIndex + 1} / $searchHitCount',
                                          key: const ValueKey('timeline-search-position'),
                                          style: RuyiTextStyles.caption.copyWith(
                                            color: palette.textMuted,
                                            fontFeatures: const [FontFeature.tabularFigures()],
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        _SearchNavButton(
                                          key: const ValueKey('timeline-search-prev'),
                                          icon: RuyiIcons.chevronUp,
                                          tooltip: tr(
                                            context,
                                            en: 'Previous match',
                                            zh: '上一个匹配',
                                          ),
                                          enabled: searchHitCount > 0,
                                          onTap: () => _stepSearchHit(-1),
                                        ),
                                        _SearchNavButton(
                                          key: const ValueKey('timeline-search-next'),
                                          icon: RuyiIcons.chevronDown,
                                          tooltip: tr(
                                            context,
                                            en: 'Next match',
                                            zh: '下一个匹配',
                                          ),
                                          enabled: searchHitCount > 0,
                                          onTap: () => _stepSearchHit(1),
                                        ),
                                      ],
                                    ),
                                  if (_searchQuery.isNotEmpty)
                                    InkWell(
                                      key: const ValueKey('timeline-search-clear'),
                                      borderRadius: RuyiRadius.radiusSm,
                                      onTap: _clearSearch,
                                      child: Padding(
                                        padding: const EdgeInsets.all(2),
                                        child: HugeIcon(
                                          icon: RuyiIcons.close,
                                          size: 13,
                                          color: palette.textMuted,
                                        ),
                                      ),
                                    ),
                                  const SizedBox(width: 2),
                                  InkWell(
                                    borderRadius: RuyiRadius.radiusXs,
                                    onTap: () => widget.onCloseSearch?.call(),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: palette.bgSubtle,
                                        borderRadius: RuyiRadius.radiusXs,
                                        border: Border.all(color: palette.borderHairline),
                                      ),
                                      child: Text(
                                        'Esc',
                                        style: RuyiTextStyles.micro.copyWith(
                                          color: palette.textMuted,
                                          fontFamily: RuyiTextStyles.monoFamily,
                                          fontFamilyFallback: RuyiTextStyles.monoFallback,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (hasDiffSummary || showJump)
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: palette.bgCanvas,
                    border: Border(
                      top: BorderSide(color: palette.borderHairline),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (hasDiffSummary && _diffSummaryExpanded) ...[
                        LayoutBuilder(
                          builder: (context, expandedConstraints) {
                            const baseLeft = 20.0;
                            const baseRight = 20.0;
                            final leftPad = floatingLeftRailPadding(
                              availableWidth: expandedConstraints.maxWidth,
                              baseLeft: baseLeft,
                              baseRight: baseRight,
                              floatingLeftRailInset:
                                  widget.floatingLeftRailInset,
                            );
                            return Padding(
                              padding: EdgeInsets.fromLTRB(
                                leftPad,
                                4,
                                baseRight,
                                4,
                              ),
                              child: Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: RuyiLayout.timelineMaxWidth,
                                    maxHeight: 190,
                                  ),
                                  child: ListView(
                                    shrinkWrap: true,
                                    padding: EdgeInsets.zero,
                                    children: [
                                      for (final sec in sections)
                                        InkWell(
                                          borderRadius: RuyiRadius.radiusSm,
                                          onTap: widget.onOpenDiffTab,
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 4,
                                              vertical: 4,
                                            ),
                                            child: Row(
                                              children: [
                                                HugeIcon(
                                                  icon: RuyiIcons.file,
                                                  size: 13,
                                                  color: palette.textMuted,
                                                ),
                                                const SizedBox(width: 7),
                                                Text(
                                                  p.basename(sec.path),
                                                  style: RuyiTextStyles.mono
                                                      .copyWith(
                                                    fontWeight: FontWeight.w500,
                                                    color: palette.textPrimary,
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: Text(
                                                    p.dirname(sec.path) == '.'
                                                        ? ''
                                                        : p.dirname(sec.path),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: RuyiTextStyles
                                                        .caption
                                                        .copyWith(
                                                      color: palette.textMuted,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Text(
                                                  '+${sec.addedCount}',
                                                  style: RuyiTextStyles.mono
                                                      .copyWith(
                                                    fontWeight: FontWeight.w600,
                                                    color:
                                                        palette.diffAddedText,
                                                    fontFeatures: const [
                                                      FontFeature
                                                          .tabularFigures(),
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  '-${sec.removedCount}',
                                                  style: RuyiTextStyles.mono
                                                      .copyWith(
                                                    fontWeight: FontWeight.w600,
                                                    color:
                                                        palette.diffRemovedText,
                                                    fontFeatures: const [
                                                      FontFeature
                                                          .tabularFigures(),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                        Divider(
                          height: 1,
                          color: palette.borderHairline.withValues(alpha: 0.7),
                        ),
                      ],
                      Container(
                        key: const ValueKey('timeline_docked_footer'),
                        constraints: const BoxConstraints(minHeight: 38),
                        child: LayoutBuilder(
                          builder: (context, footerConstraints) {
                            const baseLeft = 20.0;
                            const baseRight = 20.0;
                            final leftPad = floatingLeftRailPadding(
                              availableWidth: footerConstraints.maxWidth,
                              baseLeft: baseLeft,
                              baseRight: baseRight,
                              floatingLeftRailInset:
                                  widget.floatingLeftRailInset,
                            );
                            final row = Row(
                          children: [
                            if (hasDiffSummary) ...[
                              Flexible(
                                child: InkWell(
                                  onTap: () => setState(
                                    () => _diffSummaryExpanded = !_diffSummaryExpanded,
                                  ),
                                  borderRadius: RuyiRadius.radiusSm,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 4,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        HugeIcon(
                                          icon: RuyiIcons.fileDiff,
                                          size: 13.5,
                                          color: palette.textSecondary,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            l10n.filesChangedCount(diff.paths.length),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: RuyiTextStyles.caption.copyWith(
                                              color: palette.textPrimary,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                        if (totalAdded > 0 || totalRemoved > 0) ...[
                                          const SizedBox(width: 6),
                                          Text(
                                            '+$totalAdded',
                                            style: RuyiTextStyles.caption.copyWith(
                                              fontWeight: FontWeight.w600,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                              color: palette.diffAddedText,
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            '-$totalRemoved',
                                            style: RuyiTextStyles.caption.copyWith(
                                              fontWeight: FontWeight.w600,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                              color: palette.diffRemovedText,
                                            ),
                                          ),
                                        ],
                                        const SizedBox(width: 4),
                                        HugeIcon(
                                          icon: _diffSummaryExpanded
                                              ? RuyiIcons.chevronDown
                                              : RuyiIcons.chevronRight,
                                          size: 12.5,
                                          color: palette.textMuted,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              InkWell(
                                onTap: widget.onOpenDiffTab,
                                borderRadius: RuyiRadius.radiusSm,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: palette.bgSubtle,
                                    borderRadius: RuyiRadius.radiusSm,
                                    border: Border.all(
                                      color: palette.borderHairline,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      HugeIcon(
                                        icon: RuyiIcons.fileDiff,
                                        size: 12,
                                        color: palette.textSecondary,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        tr(context, en: 'Review', zh: '审查'),
                                        style: RuyiTextStyles.caption.copyWith(
                                          color: palette.textPrimary,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                            const Spacer(),
                            if (showJump)
                              InkWell(
                                onTap: _scrollToBottom,
                                borderRadius: RuyiRadius.radiusPill,
                                hoverColor: palette.bgHover,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 3.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: palette.bgSubtle,
                                    borderRadius: RuyiRadius.radiusPill,
                                    border: Border.all(color: palette.borderHairline),
                                    boxShadow: context.tokens.elevationLow,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      HugeIcon(
                                        icon: RuyiIcons.arrowDown,
                                        size: 13,
                                        color: palette.accent,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        l10n.jumpToLatest,
                                        style: RuyiTextStyles.caption.copyWith(
                                          color: palette.textPrimary,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        );
                            return Padding(
                              padding: EdgeInsets.fromLTRB(
                                leftPad,
                                4,
                                baseRight,
                                4,
                              ),
                              child: Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: RuyiLayout.timelineMaxWidth,
                                  ),
                                  child: row,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _GoalBanner extends StatelessWidget {
  const _GoalBanner({required this.goal, this.pendingAction});

  final GoalEntity goal;
  final String? pendingAction;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final active = goal.active;
    final paused = active && goal.paused;
    final rounds = goal.maxRounds > 0
        ? '${goal.rounds}/${goal.maxRounds}'
        : '${goal.rounds}';
    final label = !active
        ? tr(context, en: 'Goal completed', zh: '目标已完成')
        : paused
            ? tr(context, en: 'Goal paused', zh: '目标已暂停')
            : tr(context, en: 'Goal in progress', zh: '目标进行中');
    final accent = !active
        ? palette.success
        : paused
            ? palette.warning
            : palette.accent;
    final background = !active
        ? palette.bgSidebar
        : paused
            ? palette.warningBg
            : palette.accentSoft;
    final busy = pendingAction != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: background,
        border: Border(
          bottom: BorderSide(color: palette.borderHairline),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: RuyiLayout.timelineMaxWidth,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: HugeIcon(
                  icon: !active
                      ? RuyiIcons.statusSuccess
                      : paused
                          ? RuyiIcons.pause
                          : RuyiIcons.speed,
                  size: 15,
                  color: accent,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          label,
                          style: RuyiTextStyles.caption.copyWith(
                            fontWeight: FontWeight.w600,
                            color: accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: palette.bgCanvas.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(RuyiRadius.xs),
                            border: Border.all(color: palette.borderHairline),
                          ),
                          child: Text(
                            tr(
                              context,
                              en: 'rounds $rounds',
                              zh: '续跑 $rounds 轮',
                            ),
                            style: RuyiTextStyles.micro.copyWith(
                              color: palette.textMuted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (goal.text.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Tooltip(
                        message: goal.text,
                        child: Text(
                          goal.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.label.copyWith(
                            height: 1.4,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (active) ...[
                const SizedBox(width: 8),
                if (paused)
                  _actionButton(
                    context,
                    key: const ValueKey('goal_resume_btn'),
                    icon: RuyiIcons.play,
                    label: pendingAction == 'resume'
                        ? tr(context, en: 'Resuming…', zh: '正在恢复…')
                        : tr(context, en: 'Resume goal', zh: '恢复目标'),
                    busy: busy,
                    color: palette.textSecondary,
                    onPressed: () => context
                        .read<WorkbenchBloc>()
                        .add(const WorkbenchGoalResumed()),
                  )
                else
                  _actionButton(
                    context,
                    key: const ValueKey('goal_pause_btn'),
                    icon: RuyiIcons.pause,
                    label: pendingAction == 'pause'
                        ? tr(context, en: 'Pausing…', zh: '正在暂停…')
                        : tr(context, en: 'Pause goal', zh: '暂停目标'),
                    busy: busy,
                    color: palette.textSecondary,
                    onPressed: () => context
                        .read<WorkbenchBloc>()
                        .add(const WorkbenchGoalPaused()),
                  ),
                const SizedBox(width: 4),
                _actionButton(
                  context,
                  key: const ValueKey('goal_stop_btn'),
                  icon: RuyiIcons.stop,
                  label: pendingAction == 'clear'
                      ? tr(context, en: 'Stopping…', zh: '正在停止…')
                      : tr(context, en: 'Stop goal', zh: '停止目标'),
                  busy: busy,
                  color: palette.textSecondary,
                  onPressed: () => context
                      .read<WorkbenchBloc>()
                      .add(const WorkbenchGoalCleared()),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _actionButton(
    BuildContext context, {
    required Key key,
    required List<List<dynamic>> icon,
    required String label,
    required bool busy,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return TextButton.icon(
      key: key,
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),
      onPressed: busy ? null : onPressed,
      icon: busy
          ? const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.6),
            )
          : HugeIcon(icon: icon, size: 13, color: color),
      label: Text(
        label,
        style: RuyiTextStyles.caption.copyWith(
          color: color,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _LoadEarlierEventsButton extends StatelessWidget {
  const _LoadEarlierEventsButton({required this.loading, required this.onLoad});

  final bool loading;
  final VoidCallback onLoad;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: TextButton.icon(
          key: const ValueKey('load-earlier-events'),
          onPressed: loading ? null : onLoad,
          icon: loading
              ? const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.6),
                )
              : HugeIcon(
                  icon: RuyiIcons.arrowUp,
                  size: 13,
                  color: palette.textSecondary,
                ),
          label: Text(
            loading
                ? tr(context, en: 'Loading earlier events…', zh: '正在加载更早消息…')
                : tr(context, en: 'Load earlier events', zh: '加载更早消息'),
            style: RuyiTextStyles.caption.copyWith(
              color: palette.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _AnchorProbe extends StatefulWidget {
  const _AnchorProbe({
    required this.anchorId,
    required this.registry,
    required this.child,
  });

  final String? anchorId;
  final Map<String, BuildContext> registry;
  final Widget child;

  @override
  State<_AnchorProbe> createState() => _AnchorProbeState();
}

class _AnchorProbeState extends State<_AnchorProbe> {
  String? _registered;

  @override
  void initState() {
    super.initState();
    _register();
  }

  @override
  void didUpdateWidget(covariant _AnchorProbe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_registered == widget.anchorId) return;
    if (_registered != null && widget.registry[_registered] == context) {
      widget.registry.remove(_registered);
    }
    _registered = null;
    _register();
  }

  void _register() {
    final id = widget.anchorId;
    if (id == null) return;
    widget.registry[id] = context;
    _registered = id;
  }

  @override
  void dispose() {
    if (_registered != null && widget.registry[_registered] == context) {
      widget.registry.remove(_registered);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

bool _isSeriesDividerCard(TimelineCard card) {
  if (card.kind != TimelineCardKind.system &&
      card.kind != TimelineCardKind.audit) {
    return false;
  }
  final raw = (card.body.isNotEmpty ? card.body : card.title).toLowerCase();
  return raw.contains('cache series reset') || raw.startsWith('cache series ');
}

enum _ToolApprovalKind { allowed, denied, pending, cancelled }

class _ToolApprovalBadge extends StatelessWidget {
  const _ToolApprovalBadge({required this.label, required this.kind});

  final String label;
  final _ToolApprovalKind kind;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (Color foreground, Color background, Color border) = switch (kind) {
      _ToolApprovalKind.allowed => (
          palette.diffAddedText,
          palette.bgDiffAdded,
          palette.success.withValues(alpha: 0.35),
        ),
      _ToolApprovalKind.denied => (
          palette.diffRemovedText,
          palette.bgDiffRemoved,
          palette.diffRemovedText.withValues(alpha: 0.25),
        ),
      _ToolApprovalKind.pending => (
          palette.warning,
          palette.warningBg,
          palette.warningBorder,
        ),
      _ToolApprovalKind.cancelled => (
          palette.textSecondary,
          palette.bgSubtle,
          palette.borderHairline,
        ),
    };
    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(RuyiRadius.sm),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: RuyiTextStyles.caption.copyWith(
          height: 1,
          fontWeight: FontWeight.w600,
          color: foreground,
        ),
      ),
    );
  }
}

class _ToolIconButton extends StatefulWidget {
  const _ToolIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final List<List<dynamic>> icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  State<_ToolIconButton> createState() => _ToolIconButtonState();
}

class _ToolIconButtonState extends State<_ToolIconButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: widget.tooltip,
      child: SizedBox(
        width: 28,
        height: 28,
        child: AnimatedContainer(
          duration: RuyiMotion.effective(context, RuyiMotion.instant),
          curve: RuyiMotion.curve,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(RuyiRadius.sm),
            border: _focused
                ? Border.all(color: palette.accent, width: 2)
                : null,
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(RuyiRadius.sm),
            child: InkWell(
              onTap: widget.onPressed,
              onFocusChange: (value) {
                if (value != _focused) setState(() => _focused = value);
              },
              focusColor: Colors.transparent,
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
              hoverColor: palette.bgHover,
              child: Center(
                child: HugeIcon(
                  icon: widget.icon,
                  size: 13,
                  color: palette.textMuted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CardItem extends StatefulWidget {
  const _CardItem({
    super.key,
    required this.card,
    this.hideAssistantFooter = false,
    this.hideAssistantMeta = false,
    this.approvalOutcome,
    this.canApprovePlan = false,
    this.planApprovalPending = false,
    this.alwaysShowActions = false,
  });

  final TimelineCard card;
  final bool hideAssistantFooter;
  final bool hideAssistantMeta;
  final String? approvalOutcome;
  final bool canApprovePlan;
  final bool planApprovalPending;
  final bool alwaysShowActions;

  @override
  State<_CardItem> createState() => _CardItemState();
}

bool _isIntermediateAssistant(
  List<List<TimelineCard>> grouped,
  int index,
) {
  final card = grouped[index].first;
  if (card.kind != TimelineCardKind.assistant) return false;
  for (var j = index + 1; j < grouped.length; j++) {
    final next = grouped[j].first;
    if (card.turnIndex != null &&
        next.turnIndex != null &&
        next.turnIndex != card.turnIndex) {
      return false;
    }
    if (next.kind == TimelineCardKind.system &&
        (next.title == 'turn/end' ||
            next.title.startsWith('turn/abort') ||
            next.title.startsWith('turn/cancel') ||
            next.title.startsWith('turn/interrupt'))) {
      return false;
    }
    if (next.kind == TimelineCardKind.user) return false;
    if (next.kind == TimelineCardKind.assistant) return true;
  }
  return false;
}

class _CardItemState extends State<_CardItem> {
  late bool _expanded;
  bool _hovered = false;
  bool _argsExpanded = false;
  bool _errorDetailsExpanded = false;
  bool _traceExpanded = false;
  bool _compactionExpanded = false;

  bool _isBenignToolMiss(TimelineCard card) {
    if (card.kind != TimelineCardKind.tool || card.toolStatus != 'error') {
      return false;
    }
    if (card.toolName != 'read' && card.toolName != 'lsp') {
      return false;
    }
    final detail = card.toolOutput ?? card.body;
    if (!detail.contains('NOT_FOUND')) return false;
    if (detail.contains('sensitive directory') || detail.contains('escapes workspace')) {
      return false;
    }
    return true;
  }

  bool _isCancelledAttempt(TimelineCard card) {
    if (card.kind != TimelineCardKind.error) return false;
    final code = (card.errorCode ?? '').toUpperCase();
    if (code == 'CANCELLED' || code == 'INTERRUPTED') return true;
    return card.body.toLowerCase().contains('context canceled');
  }

  ({int steps, int toolCalls, bool? ok}) _subagentTraceStats(String trace) {
    var steps = 0;
    var toolCalls = 0;
    bool? ok;
    for (final raw in trace.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (RegExp(r'^step \d+\b').hasMatch(line)) steps += 1;
      if (RegExp(r'^\d+ → ').hasMatch(line)) toolCalls += 1;
      if (line.contains('subagent completed')) {
        ok = true;
      } else if (line.contains('subagent failed')) {
        ok = false;
      }
      if (steps == 0) {
        final completionMatch = RegExp(r'· (\d+) steps?\b').firstMatch(line);
        if (completionMatch != null) {
          steps = int.tryParse(completionMatch.group(1) ?? '') ?? steps;
        }
      }
    }
    return (steps: steps, toolCalls: toolCalls, ok: ok);
  }

  String _subagentTraceSummary(BuildContext context, String trace) {
    final stats = _subagentTraceStats(trace);
    if (stats.ok == false && stats.steps == 0) {
      return tr(context, en: 'Subagent failed', zh: '子代理失败');
    }
    final parts = <String>[tr(context, en: 'Subagent', zh: '子代理')];
    if (stats.steps > 0) {
      parts.add(
        tr(
          context,
          en: '${stats.steps} step${stats.steps == 1 ? '' : 's'}',
          zh: '${stats.steps} 步',
        ),
      );
    }
    if (stats.toolCalls > 0) {
      parts.add(
        tr(
          context,
          en: '${stats.toolCalls} tool${stats.toolCalls == 1 ? '' : 's'}',
          zh: '${stats.toolCalls} 次工具',
        ),
      );
    }
    if (stats.ok == null && stats.steps == 0) {
      parts.add(tr(context, en: 'running', zh: '运行中'));
    }
    return parts.join(' · ');
  }

  Widget _buildSubagentTrace(BuildContext context) {
    final trace = widget.card.subagentTrace;
    if (trace == null || trace.isEmpty) return const SizedBox.shrink();
    final palette = context.palette;
    final stats = _subagentTraceStats(trace);
    final lines = trace
        .split('\n')
        .map((line) => line.trimRight())
        .where((line) => line.trim().isNotEmpty)
        .toList(growable: false);
    var previewLine = lines.isEmpty ? '' : lines.last.trim();
    for (var i = lines.length - 1; i >= 0; i--) {
      final candidate = lines[i].trim();
      if (candidate.contains('subagent completed') ||
          candidate.contains('subagent failed') ||
          candidate.startsWith('✓') ||
          candidate.startsWith('✗')) {
        previewLine = candidate;
        break;
      }
    }
    final statusColor = stats.ok == true
        ? palette.success
        : stats.ok == false
            ? palette.error
            : palette.textMuted;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InkWell(
                key: const ValueKey('subagent-trace-toggle'),
                borderRadius: BorderRadius.circular(RuyiRadius.xs),
                onTap: () => setState(() => _traceExpanded = !_traceExpanded),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      HugeIcon(
                        icon: _traceExpanded
                            ? RuyiIcons.chevronDown
                            : RuyiIcons.chevronRight,
                        size: 12.5,
                        color: palette.textMuted,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        tr(
                          context,
                          en: 'SUBAGENT TRACE',
                          zh: '子代理轨迹',
                        ),
                        style: RuyiTextStyles.micro.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              _ToolIconButton(
                icon: RuyiIcons.copy,
                tooltip: context.l10n.copy,
                onPressed: () => _copyWithToast(context, trace),
              ),
            ],
          ),
          if (!_traceExpanded && previewLine.isNotEmpty) ...[
            const SizedBox(height: 3),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: palette.bgSubtle.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(RuyiRadius.sm),
                border: Border.all(
                  color: palette.borderHairline.withValues(alpha: 0.6),
                ),
              ),
              child: Text(
                previewLine,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: RuyiTextStyles.caption.copyWith(
                  height: 1.4,
                  fontFamily: RuyiTextStyles.monoFamily,
                  fontFamilyFallback: RuyiTextStyles.monoFallback,
                  color: statusColor,
                ),
              ),
            ),
          ],
          if (_traceExpanded) ...[
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: palette.bgSubtle.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(RuyiRadius.sm),
                border: Border.all(
                  color: palette.borderHairline.withValues(alpha: 0.7),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final rawLine in lines)
                    _buildSubagentTraceLine(context, rawLine),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSubagentTraceLine(BuildContext context, String rawLine) {
    final palette = context.palette;
    final leading = rawLine.length - rawLine.trimLeft().length;
    final line = rawLine.trim();
    final isCompletion = line.contains('subagent completed') || line.startsWith('✓');
    final isFailure = line.contains('subagent failed') || line.startsWith('✗');
    final isStarted = line.startsWith('↳');
    final isToolCall = RegExp(r'^\d+ → ').hasMatch(line);
    final isToolResult = RegExp(r'^\d+ ← ').hasMatch(line);
    final icon = isCompletion
        ? RuyiIcons.statusSuccess
        : isFailure
            ? RuyiIcons.unavailable
            : isStarted
                ? RuyiIcons.sparkles
                : isToolCall
                    ? RuyiIcons.tool
                    : isToolResult
                        ? RuyiIcons.arrowRight
                        : null;
    final color = isCompletion
        ? palette.success
        : isFailure
            ? palette.error
            : isStarted
                ? palette.textPrimary
                : palette.textSecondary;
    final display = isStarted && line.startsWith('↳ ')
        ? line.substring(2)
        : line;
    final indent = leading >= 4 ? 14.0 : (leading >= 2 ? 8.0 : 0.0);
    return Padding(
      padding: EdgeInsets.only(bottom: 2, left: indent),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Padding(
              padding: const EdgeInsets.only(top: 2.5),
              child: HugeIcon(icon: icon, size: 11, color: color),
            ),
            const SizedBox(width: 5),
          ],
          Expanded(
            child: Text(
              display,
              style: RuyiTextStyles.caption.copyWith(
                height: 1.45,
                fontFamily: RuyiTextStyles.monoFamily,
                fontFamilyFallback: RuyiTextStyles.monoFallback,
                fontWeight: isStarted || isCompletion || isFailure
                    ? FontWeight.w600
                    : FontWeight.w400,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlanStep(BuildContext context, String rawLine) {
    final palette = context.palette;
    var text = rawLine.replaceFirst(RegExp(r'^[-*]\s+'), '').trim();
    var status = 'pending';
    final marker = RegExp(r'^\[(x|X|>| )\]\s*').firstMatch(text);
    if (marker != null) {
      final value = marker.group(1)!;
      status = value == '>'
          ? 'in_progress'
          : (value.toLowerCase() == 'x' ? 'completed' : 'pending');
      text = text.substring(marker.end).trim();
    }
    final completed = status == 'completed';
    final inProgress = status == 'in_progress';
    final color = completed
        ? palette.success
        : inProgress
            ? palette.accent
            : palette.textMuted;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: HugeIcon(
              icon: completed ? RuyiIcons.checkSquare : RuyiIcons.dotOutline,
              size: 12,
              color: color,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text.isEmpty ? rawLine : text,
              style: RuyiTextStyles.label.copyWith(
                height: 1.4,
                fontWeight: inProgress ? FontWeight.w600 : FontWeight.w400,
                color: completed ? palette.textSecondary : palette.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _expanded = (widget.card.kind != TimelineCardKind.reasoning &&
            widget.card.kind != TimelineCardKind.tool &&
            widget.card.kind != TimelineCardKind.audit) ||
        (widget.card.toolStatus == 'error' && !_isBenignToolMiss(widget.card));
  }

  @override
  void didUpdateWidget(covariant _CardItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.card.toolStatus == 'error' &&
        oldWidget.card.toolStatus != 'error' &&
        !_isBenignToolMiss(widget.card)) {
      setState(() => _expanded = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final card = widget.card;

    // 1. User message: right-aligned soft pill bubble (Qoder style).
    if (card.kind == TimelineCardKind.user) {
      return MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Align(
            alignment: Alignment.centerRight,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: RuyiLayout.userBubbleMaxWidth,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (card.attachmentBlobs != null && card.attachmentBlobs!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _AttachmentThumbnails(blobs: card.attachmentBlobs!),
                    ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      color: palette.bgUserBubble,
                      border: Border.all(
                        color: palette.borderHairline.withValues(alpha: 0.85),
                      ),
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(16),
                        topRight: Radius.circular(16),
                        bottomLeft: Radius.circular(16),
                        bottomRight: Radius.circular(6),
                      ),
                    ),
                    child: FormattedMarkdownBody(
                      body: card.body,
                      parseFences: true,
                    ),
                  ),
                  const SizedBox(height: 3),
                  AnimatedOpacity(
                    duration: RuyiMotion.effective(context, RuyiMotion.instant),
                    opacity: _hovered ? 1.0 : 0.0,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _CopyMiniAction(
                          label: l10n.copy,
                          text: card.rawPrompt ?? card.body,
                        ),
                        const SizedBox(width: 2),
                        _OverflowMiniMenu(
                          onRetry: () => context.read<WorkbenchBloc>().add(
                                WorkbenchRetryPrompt(card.rawPrompt ?? card.body),
                              ),
                          onFork: card.seq > 0
                              ? () => context
                                  .read<WorkbenchBloc>()
                                  .add(WorkbenchForkAtSeq(card.seq - 1))
                              : null,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // 2. System marker: quiet hairline divider with muted centered label.
    if (card.kind == TimelineCardKind.system ||
        (card.kind == TimelineCardKind.audit &&
            card.title == 'request/header')) {
      final rawLabel = card.body.isNotEmpty ? card.body : card.title;
      final turnMatch = RegExp(r'^Turn (\d+) started$').firstMatch(rawLabel);
      final isTurnDivider = turnMatch != null;
      final lowerLabel = rawLabel.toLowerCase();
      final isSeriesDivider = lowerLabel.contains('cache series reset') ||
          lowerLabel.startsWith('cache series ');
      final isDebugDivider = !isTurnDivider && isSeriesDivider;
      final String label;
      String? seriesReasonLabel;
      String? noticeRaw;
      if (turnMatch != null) {
        label = tr(
          context,
          en: 'Turn ${turnMatch.group(1)} started',
          zh: '第 ${turnMatch.group(1)} 轮开始',
        );
      } else if (rawLabel.startsWith('context compacted')) {
        final compactionMatch = RegExp(
          r'^context compacted(?: \(([^)]*)\))?(?: · (.*))?$',
        ).firstMatch(rawLabel);
        final strategy = compactionMatch?.group(1) ?? '';
        final details = compactionMatch?.group(2) ?? '';
        final base = strategy.isNotEmpty
            ? tr(
                context,
                en: 'Context compacted ($strategy)',
                zh: '上下文已压缩（$strategy）',
              )
            : tr(context, en: 'Context compacted', zh: '上下文已压缩');
        label = details.isEmpty ? base : '$base · $details';
      } else if (rawLabel == 'completed') {
        label = tr(context, en: 'Completed', zh: '已完成');
      } else if (rawLabel == 'interrupted' || rawLabel == 'cancelled') {
        label = tr(context, en: 'Interrupted', zh: '已中断');
      } else if (rawLabel == 'budget') {
        label = tr(context, en: 'Stopped at budget limit', zh: '达到预算上限已停止');
      } else if (rawLabel == 'error') {
        label = tr(context, en: 'Ended with error', zh: '因错误结束');
      } else if (card.title == 'job/started') {
        noticeRaw = rawLabel;
        final kind = RegExp(r'\(([^)]*)\)').firstMatch(rawLabel)?.group(1)?.trim() ?? '';
        final jobId = rawLabel
            .replaceFirst(RegExp(r'\s*\([^)]*\)\s*$'), '')
            .trim();
        label = [
          tr(context, en: 'Background job started', zh: '后台任务已开始'),
          if (kind.isNotEmpty) kind,
          if (jobId.isNotEmpty) jobId,
        ].join(' · ');
      } else if (card.title == 'job/exited') {
        noticeRaw = rawLabel;
        final exitMatch = RegExp(r'\bexit=(-?\d+)\b').firstMatch(rawLabel);
        final exitCode = int.tryParse(exitMatch?.group(1) ?? '');
        final jobId = rawLabel
            .replaceFirst(RegExp(r'\s*\bexit=-?\d+\b'), '')
            .trim();
        final status = exitCode == null
            ? tr(context, en: 'Background job exited', zh: '后台任务已退出')
            : exitCode == 0
                ? tr(context, en: 'Background job finished', zh: '后台任务已完成')
                : tr(
                    context,
                    en: 'Background job failed (exit $exitCode)',
                    zh: '后台任务失败（退出码 $exitCode）',
                  );
        label = [status, if (jobId.isNotEmpty) jobId].join(' · ');
      } else if (card.title == 'job/killed') {
        noticeRaw = rawLabel;
        label = rawLabel.isEmpty
            ? tr(context, en: 'Background job stopped', zh: '后台任务已停止')
            : tr(
                context,
                en: 'Background job stopped · $rawLabel',
                zh: '后台任务已停止 · $rawLabel',
              );
      } else if (card.title == 'question/asked') {
        noticeRaw = rawLabel;
        final oneLine = rawLabel.replaceAll(RegExp(r'\s+'), ' ').trim();
        final preview = oneLine.length > 72
            ? '${oneLine.substring(0, 71)}…'
            : oneLine;
        label = preview.isEmpty
            ? tr(context, en: 'Question asked', zh: '收到提问')
            : tr(
                context,
                en: 'Question · $preview',
                zh: '提问 · $preview',
              );
      } else if (rawLabel.startsWith('[policy]')) {
        noticeRaw = rawLabel;
        final text = rawLabel.substring('[policy]'.length).trim();
        final lower = text.toLowerCase();
        if (lower.contains('approval policy is never')) {
          label = tr(
            context,
            en: 'Approval policy: never (approval-gated commands are rejected)',
            zh: '审批策略：从不询问（需审批的命令会被拒绝）',
          );
        } else if (lower.contains('approval policy is ask')) {
          label = tr(
            context,
            en: 'Approval policy: ask before running commands',
            zh: '审批策略：运行命令前询问',
          );
        } else {
          label = text;
        }
      } else if (rawLabel.startsWith('[budget]')) {
        noticeRaw = rawLabel;
        final stepMatch = RegExp(r'after (\d+) steps').firstMatch(rawLabel);
        final stepText = stepMatch != null ? ' · ${stepMatch.group(1)} steps' : '';
        label = tr(
          context,
          en: 'Step checkpoint$stepText · continuing',
          zh: '步骤检查点$stepText · 继续执行',
        );
      } else if (rawLabel.startsWith('[loop-guard')) {
        noticeRaw = rawLabel;
        final String guard;
        if (rawLabel.contains('no_progress')) {
          guard = tr(context, en: 'no progress', zh: '连续无进展');
        } else if (rawLabel.contains('repeated_failure')) {
          guard = tr(context, en: 'repeated failure', zh: '重复失败');
        } else {
          guard = '';
        }
        final answer =
            RegExp(r'user answered (.*)$').firstMatch(rawLabel)?.group(1)?.trim() ?? '';
        if (guard.isEmpty) {
          label = tr(context, en: 'Loop guard', zh: '循环保护');
        } else if (answer.isEmpty) {
          label = tr(context, en: 'Loop guard · $guard', zh: '循环保护 · $guard');
        } else {
          label = tr(
            context,
            en: 'Loop guard · $guard · $answer',
            zh: '循环保护 · $guard · $answer',
          );
        }
      } else if (isDebugDivider) {
        final reason = RegExp(r'\(([^()]*)\)')
            .firstMatch(rawLabel)
            ?.group(1)
            ?.trim()
            .toLowerCase();
        seriesReasonLabel = switch (reason) {
          'route' => tr(
            context,
            en: 'model or thinking changed',
            zh: '模型或推理档位变化',
          ),
          'tools' => tr(context, en: 'tool schemas changed', zh: '工具声明变化'),
          'compaction' => tr(context, en: 'context compacted', zh: '上下文压缩'),
          'repair' => tr(
            context,
            en: 'reasoning replay repaired',
            zh: '推理回放修复',
          ),
          'revert' => tr(context, en: 'history reverted', zh: '历史回退'),
          'initial' => tr(context, en: 'first request', zh: '首次请求'),
          'new series' => tr(context, en: 'New cache series', zh: '新建缓存序列'),
          'change' ||
          'series' => tr(context, en: 'request prefix changed', zh: '请求前缀变化'),
          _ => reason,
        };
        label = seriesReasonLabel != null
            ? tr(
                context,
                en: 'Request series · $seriesReasonLabel',
                zh: '请求系列 · $seriesReasonLabel',
              )
            : tr(context, en: 'Request series', zh: '请求系列');
      } else {
        label = rawLabel;
      }
      String? coldStartChip;
      if (isDebugDivider && card.inputTokens != null && card.inputTokens! > 0) {
        final cacheRead = card.cacheReadTokens;
        if (cacheRead != null) {
          final uncached = (card.inputTokens! - cacheRead).clamp(
            0,
            card.inputTokens!,
          );
          final hit = card.cacheHitPercent?.round();
          coldStartChip = tr(
            context,
            en: 'first request ${compactTokens(card.inputTokens!)} · uncached ${compactTokens(uncached)}${hit != null ? ' · $hit% hit' : ''}',
            zh: '首请求 ${compactTokens(card.inputTokens!)} · 未缓存 ${compactTokens(uncached)}${hit != null ? ' · 命中 $hit%' : ''}',
          );
        } else {
          coldStartChip = tr(
            context,
            en: 'first request ${compactTokens(card.inputTokens!)} · cache n/a',
            zh: '首请求 ${compactTokens(card.inputTokens!)} · 缓存未上报',
          );
        }
      }
      final labelText = Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: (isDebugDivider
                ? RuyiTextStyles.micro
                : RuyiTextStyles.caption)
            .copyWith(
          color: isTurnDivider
              ? palette.textSecondary
              : palette.textMuted.withValues(
                  alpha: isDebugDivider ? 0.75 : 1.0,
                ),
          fontWeight: isTurnDivider ? FontWeight.w600 : FontWeight.w500,
          fontStyle: isDebugDivider ? FontStyle.italic : FontStyle.normal,
        ),
      );
      final labelWidget = noticeRaw == null
          ? labelText
          : Tooltip(
              message: noticeRaw,
              waitDuration: const Duration(milliseconds: 250),
              child: labelText,
            );
      final compactionSummary = card.compactionSummary?.trim() ?? '';
      return Column(
        children: [
          Padding(
            padding: EdgeInsets.symmetric(vertical: isTurnDivider ? 12 : 6),
            child: LayoutBuilder(
              builder: (context, dividerConstraints) {
                final inlineMax =
                    (dividerConstraints.maxWidth - 48).clamp(0.0, dividerConstraints.maxWidth);
                return Row(
              children: [
            Expanded(
              child: Divider(
                height: 1,
                color: isTurnDivider
                    ? palette.borderHairline
                    : palette.borderHairline.withValues(alpha: 0.55),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: inlineMax),
              child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: labelWidget),
                  if (coldStartChip != null) ...[
                    const SizedBox(width: 6),
                    Tooltip(
                      message: card.cacheReadTokens != null
                          ? tr(
                              context,
                              en: 'Header changes start a new request series. Actual prompt-cache reuse is measured from provider usage: first request ${card.inputTokens} input, ${card.cacheReadTokens} cached, ${(card.inputTokens! - card.cacheReadTokens!).clamp(0, card.inputTokens!)} uncached.',
                              zh: '请求头变化会开启新的请求系列；实际提示缓存命中以服务商上报为准。首请求输入 ${card.inputTokens}，缓存读取 ${card.cacheReadTokens}，未缓存 ${(card.inputTokens! - card.cacheReadTokens!).clamp(0, card.inputTokens!)}。',
                            )
                          : tr(
                              context,
                              en: 'Header changes start a new request series. First request: ${card.inputTokens} input; provider did not report cache usage.',
                              zh: '请求头变化会开启新的请求系列。首请求输入 ${card.inputTokens}，服务商未上报缓存读取。',
                            ),
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 300),
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: palette.bgSubtle,
                          borderRadius: BorderRadius.circular(RuyiRadius.xs),
                          border: Border.all(
                            color: palette.borderHairline,
                          ),
                        ),
                        child: Text(
                          coldStartChip,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.micro.copyWith(
                            
                            color: palette.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (card.meta != null && card.meta!.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                      decoration: BoxDecoration(
                        color: palette.bgSubtle,
                        borderRadius: BorderRadius.circular(RuyiRadius.xs),
                        border: Border.all(color: palette.borderHairline),
                      ),
                      child: Text(
                        card.meta!,
                        style: RuyiTextStyles.micro.copyWith(
                          fontFamily: RuyiTextStyles.monoFamily,
                          fontFamilyFallback: RuyiTextStyles.monoFallback,
                          color: palette.textMuted,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            ),
            Expanded(child: Divider(height: 1, color: palette.borderHairline)),
              ],
            );
              },
            ),
          ),
          if (compactionSummary.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: RuyiLayout.proseMaxWidth,
                ),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: palette.bgSubtle.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(RuyiRadius.sm),
                    border: Border.all(
                      color: palette.borderHairline.withValues(alpha: 0.75),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          InkWell(
                            key: ValueKey(
                              'compaction-summary-toggle-${card.seq}',
                            ),
                            borderRadius: BorderRadius.circular(RuyiRadius.xs),
                            onTap: () => setState(
                              () => _compactionExpanded = !_compactionExpanded,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  HugeIcon(
                                    icon: _compactionExpanded
                                        ? RuyiIcons.chevronDown
                                        : RuyiIcons.chevronRight,
                                    size: 12.5,
                                    color: palette.textMuted,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    tr(
                                      context,
                                      en: 'Compaction summary',
                                      zh: '压缩摘要',
                                    ),
                                    style: RuyiTextStyles.micro.copyWith(
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.5,
                                      color: palette.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const Spacer(),
                          _ToolIconButton(
                            icon: RuyiIcons.copy,
                            tooltip: l10n.copy,
                            onPressed: () =>
                                _copyWithToast(context, compactionSummary),
                          ),
                        ],
                      ),
                      if (!_compactionExpanded) ...[
                        const SizedBox(height: 3),
                        Text(
                          compactionSummary,
                          key: ValueKey(
                            'compaction-summary-collapsed-${card.seq}',
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.caption.copyWith(
                            height: 1.45,
                            color: palette.textSecondary,
                          ),
                        ),
                      ] else ...[
                        const SizedBox(height: 4),
                        SelectableText(
                          compactionSummary,
                          key: ValueKey(
                            'compaction-summary-expanded-${card.seq}',
                          ),
                          style: RuyiTextStyles.caption.copyWith(
                            height: 1.5,
                            color: palette.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      );
    }

    // 3. Collapsible reasoning & merged tool execution cards (Codex / Antigravity style).
    if (card.kind == TimelineCardKind.reasoning || card.kind == TimelineCardKind.tool) {
      final isReasoning = card.kind == TimelineCardKind.reasoning;
      final isToolResult = !isReasoning &&
          card.toolName == null &&
          card.title.startsWith('tool/result');
      final isBenignMiss = !isReasoning && _isBenignToolMiss(card);
      final isErrorResult = !isBenignMiss &&
          (card.toolStatus == 'error' || (isToolResult && card.title.contains('error')));
      final isRunning = !isReasoning && card.toolStatus == 'running';
      final isInterrupted = !isReasoning && card.toolStatus == 'interrupted';
      final isOk = !isReasoning && card.toolStatus == 'ok';
      final displayTitle = isReasoning
          ? l10n.reasoningLabel
          : card.toolName != null
              ? card.toolName!
              : isToolResult
                  ? (isErrorResult ? l10n.toolErrorLabel : l10n.toolResultLabel)
                  : card.title.startsWith('tool: ')
                      ? card.title.substring(6)
                      : card.title;
      final isCompact = isReasoning || isToolResult;
      final hasMergedSections =
          !isReasoning && card.toolArgs != null && card.toolOutput != null;
      final hasSubagentTrace =
          card.subagentTrace != null && card.subagentTrace!.isNotEmpty;
      final subagentTraceStats = hasSubagentTrace
          ? _subagentTraceStats(card.subagentTrace!)
          : null;
      final approvalOutcome = widget.approvalOutcome;
      final isApprovalDenied = !isReasoning && approvalOutcome == 'error';
      final _ToolApprovalKind? approvalKind = switch (approvalOutcome) {
        'error' => _ToolApprovalKind.denied,
        'ok' => _ToolApprovalKind.allowed,
        'interrupted' => _ToolApprovalKind.cancelled,
        'pending' => _ToolApprovalKind.pending,
        _ => null,
      };
      final String? approvalLabel = switch (approvalKind) {
        _ToolApprovalKind.denied => tr(context, en: 'Denied', zh: '已拒绝'),
        _ToolApprovalKind.allowed => tr(context, en: 'Allowed', zh: '已允许'),
        _ToolApprovalKind.cancelled => tr(context, en: 'Cancelled', zh: '已取消'),
        _ToolApprovalKind.pending => tr(context, en: 'Pending', zh: '待处理'),
        null => null,
      };
      final rawOutputText = card.toolOutput ?? card.body;
      final errorContent = hasMergedSections
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(RuyiRadius.xs),
                  onTap: () => setState(() => _argsExpanded = !_argsExpanded),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        HugeIcon(
                          icon: _argsExpanded ? RuyiIcons.chevronDown : RuyiIcons.chevronRight,
                          size: 12.5,
                          color: palette.textMuted,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          tr(context, en: 'ARGS', zh: '参数'),
                          style: RuyiTextStyles.micro.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                            color: palette.textMuted,
                          ),
                        ),
                        const Spacer(),
                        _ToolIconButton(
                          icon: RuyiIcons.copy,
                          tooltip: l10n.copy,
                          onPressed: () => _copyWithToast(context, card.toolArgs!),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_argsExpanded) ...[
                  const SizedBox(height: 3),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 180),
                    child: SingleChildScrollView(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Text(
                          card.toolArgs!,
                          style: RuyiTextStyles.mono.copyWith(
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                if (isApprovalDenied) ...[
                  Text(
                    tr(
                      context,
                      en: 'Denied by approval policy; the command was not run.',
                      zh: '已被审批策略拒绝，未执行该命令。',
                    ),
                    style: RuyiTextStyles.label.copyWith(
                      
                      height: 1.45,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  InkWell(
                    borderRadius: BorderRadius.circular(RuyiRadius.xs),
                    onTap: () => setState(
                      () => _errorDetailsExpanded = !_errorDetailsExpanded,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          HugeIcon(
                            icon: _errorDetailsExpanded
                                ? RuyiIcons.chevronDown
                                : RuyiIcons.chevronRight,
                            size: 12.5,
                            color: palette.textMuted,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            tr(context, en: 'Details', zh: '详情'),
                            style: RuyiTextStyles.caption.copyWith(
                              
                              fontWeight: FontWeight.w500,
                              color: palette.textSecondary,
                            ),
                          ),
                          const Spacer(),
                          _ToolIconButton(
                            icon: RuyiIcons.copy,
                            tooltip: l10n.copy,
                            onPressed: () => _copyWithToast(context, rawOutputText),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_errorDetailsExpanded) ...[
                    const SizedBox(height: 3),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 180),
                      child: SingleChildScrollView(
                        child: Text(
                          rawOutputText,
                          style: RuyiTextStyles.mono.copyWith(
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ] else ...[
                  Row(
                    children: [
                      Text(
                        isErrorResult
                            ? tr(context, en: 'ERROR', zh: '错误')
                            : tr(context, en: 'OUTPUT', zh: '输出'),
                        style: RuyiTextStyles.micro.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                          color: isErrorResult ? palette.error : palette.textMuted,
                        ),
                      ),
                      const Spacer(),
                      _ToolIconButton(
                        icon: RuyiIcons.copy,
                        tooltip: l10n.copy,
                        onPressed: () => _copyWithToast(context, card.toolOutput!),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 180),
                    child: SingleChildScrollView(
                      child: Text(
                        card.toolOutput!,
                        style: RuyiTextStyles.mono.copyWith(
                          color: isErrorResult
                              ? palette.error
                              : palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            )
          : (isApprovalDenied
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr(
                        context,
                        en: 'Denied by approval policy; the command was not run.',
                        zh: '已被审批策略拒绝，未执行该命令。',
                      ),
                      style: RuyiTextStyles.label.copyWith(
                        
                        height: 1.45,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    InkWell(
                      borderRadius: BorderRadius.circular(RuyiRadius.xs),
                      onTap: () => setState(
                        () => _errorDetailsExpanded = !_errorDetailsExpanded,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            HugeIcon(
                              icon: _errorDetailsExpanded
                                  ? RuyiIcons.chevronDown
                                  : RuyiIcons.chevronRight,
                              size: 12.5,
                              color: palette.textMuted,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              tr(context, en: 'Details', zh: '详情'),
                              style: RuyiTextStyles.caption.copyWith(
                                
                                fontWeight: FontWeight.w500,
                                color: palette.textSecondary,
                              ),
                            ),
                            const Spacer(),
                            _ToolIconButton(
                              icon: RuyiIcons.copy,
                              tooltip: l10n.copy,
                              onPressed: () => _copyWithToast(context, card.body),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_errorDetailsExpanded) ...[
                      const SizedBox(height: 3),
                      Text(
                        card.body,
                        style: RuyiTextStyles.caption.copyWith(
                          
                          height: 1.4,
                          fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        card.body,
                        style: RuyiTextStyles.caption.copyWith(
                          
                          height: 1.45,
                          fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                          color: isErrorResult ? palette.error : palette.textSecondary,
                        ),
                      ),
                    ),
                    _ToolIconButton(
                      icon: RuyiIcons.copy,
                      tooltip: l10n.copy,
                      onPressed: () => _copyWithToast(context, card.body),
                    ),
                  ],
                ));
      return Padding(
        padding: EdgeInsets.only(
          left: isToolResult ? 16 : 0,
          bottom: (isToolResult || card.toolName != null) ? 8 : 4,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Material(
              color: isCompact ? Colors.transparent : palette.bgSidebar,
              borderRadius: BorderRadius.circular(RuyiRadius.md),
              child: InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                borderRadius: BorderRadius.circular(RuyiRadius.md),
                hoverColor: palette.bgHover,
                child: Container(
                  width: isCompact ? null : double.infinity,
                  constraints: const BoxConstraints(minHeight: 32),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: isCompact
                      ? null
                      : BoxDecoration(
                          borderRadius: BorderRadius.circular(RuyiRadius.md),
                          border: Border.all(
                            color: isErrorResult
                                ? palette.error.withValues(alpha: 0.35)
                                : palette.borderHairline,
                          ),
                        ),
                  child: Row(
                    mainAxisSize:
                        isCompact ? MainAxisSize.min : MainAxisSize.max,
                    children: [
                      if (isRunning)
                        const Padding(
                          padding: EdgeInsets.only(right: 6),
                          child: SizedBox(
                            width: 11,
                            height: 11,
                            child: CircularProgressIndicator(strokeWidth: 1.7),
                          ),
                        )
                      else if (isReasoning)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: HugeIcon(
                            icon: RuyiIcons.reasoning,
                            size: 13,
                            color: palette.textMuted,
                          ),
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: HugeIcon(
                            icon: isErrorResult
                                ? RuyiIcons.error
                                : isInterrupted
                                    ? RuyiIcons.cancelled
                                    : isOk
                                        ? RuyiIcons.statusSuccess
                                        : isToolResult
                                            ? RuyiIcons.chevronRight
                                            : RuyiIcons.shell,
                            size: 13,
                            color: isErrorResult
                                ? palette.error
                                : isBenignMiss
                                    ? palette.textMuted
                                    : isInterrupted
                                        ? palette.warning
                                        : isOk
                                            ? palette.success
                                            : isCompact
                                                ? palette.textMuted
                                                : palette.textSecondary,
                          ),
                        ),
                      if (isCompact)
                        Flexible(
                          child: Text(
                            displayTitle,
                            overflow: TextOverflow.ellipsis,
                            style: RuyiTextStyles.label.copyWith(
                              
                              color: isErrorResult
                                  ? palette.error
                                  : palette.textMuted,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        )
                      else ...[
                        Text(
                          displayTitle,
                          style: RuyiTextStyles.mono.copyWith(
                            
                            fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                            color: isErrorResult
                                ? palette.error
                                : isBenignMiss
                                    ? palette.textSecondary
                                    : palette.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (isBenignMiss) ...[
                          const SizedBox(width: 6),
                          Text(
                            tr(context, en: 'not found', zh: '未找到'),
                            style: RuyiTextStyles.micro.copyWith(
                              
                              color: palette.textMuted,
                            ),
                          ),
                        ],
                        if (card.meta != null && card.meta!.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              card.meta!,
                              overflow: TextOverflow.ellipsis,
                              style: RuyiTextStyles.caption.copyWith(
                                
                                fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                                color: palette.textMuted,
                              ),
                            ),
                          ),
                        ] else
                          const Spacer(),
                        if (subagentTraceStats != null) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: (subagentTraceStats.ok == true
                                      ? palette.success
                                      : subagentTraceStats.ok == false
                                          ? palette.error
                                          : palette.textMuted)
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(RuyiRadius.xs),
                            ),
                            child: Text(
                              _subagentTraceSummary(
                                context,
                                card.subagentTrace!,
                              ),
                              style: RuyiTextStyles.micro.copyWith(
                                fontWeight: FontWeight.w600,
                                color: subagentTraceStats.ok == true
                                    ? palette.success
                                    : subagentTraceStats.ok == false
                                        ? palette.error
                                        : palette.textSecondary,
                              ),
                            ),
                          ),
                        ],
                        if (approvalKind != null && approvalLabel != null) ...[
                          const SizedBox(width: 6),
                          _ToolApprovalBadge(
                            label: approvalLabel,
                            kind: approvalKind,
                          ),
                        ],
                      ],
                      const SizedBox(width: 6),
                      HugeIcon(
                        icon: _expanded
                            ? RuyiIcons.chevronDown
                            : RuyiIcons.chevronRight,
                        size: 13,
                        color: isErrorResult
                            ? palette.error.withValues(alpha: 0.75)
                            : palette.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            AnimatedSize(
              duration: RuyiMotion.effective(context, RuyiMotion.micro),
              curve: RuyiMotion.curve,
              alignment: Alignment.topCenter,
              child: (_expanded &&
                      (card.body.isNotEmpty ||
                          hasMergedSections ||
                          hasSubagentTrace))
                  ? Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(left: 8, top: 4, bottom: 2),
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: palette.bgCode,
                        border: Border.all(color: palette.borderHairline),
                        borderRadius: BorderRadius.circular(RuyiRadius.md),
                      ),
                      child: isErrorResult
                          ? IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Container(width: 3, color: palette.error),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          errorContent,
                                          if (hasSubagentTrace)
                                            _buildSubagentTrace(context),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : Padding(
                              padding: const EdgeInsets.all(8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  errorContent,
                                  if (hasSubagentTrace)
                                    _buildSubagentTrace(context),
                                ],
                              ),
                            ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      );
    }

    // 4. Approval or Error inline card (resolved approvals collapse to a quiet status row).
    if (card.kind == TimelineCardKind.approval &&
        (card.toolStatus == 'ok' ||
            card.toolStatus == 'error' ||
            card.toolStatus == 'interrupted')) {
      final allowed = card.toolStatus == 'ok';
      final rejected = card.toolStatus == 'error';
      final statusColor = allowed
          ? palette.success
          : rejected
              ? palette.error
              : palette.textMuted;
      final statusLabel = allowed
          ? tr(context, en: 'Allowed', zh: '已允许')
          : rejected
              ? tr(context, en: 'Denied', zh: '已拒绝')
              : tr(context, en: 'Cancelled', zh: '已取消');
      final approvalKind = allowed
          ? _ToolApprovalKind.allowed
          : rejected
              ? _ToolApprovalKind.denied
              : _ToolApprovalKind.cancelled;
      return Padding(
        padding: const EdgeInsets.only(left: 16, bottom: 4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: palette.bgSidebar.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(RuyiRadius.md),
            border: Border.all(color: palette.borderHairline),
          ),
          child: Row(
            children: [
              HugeIcon(
                icon: allowed
                    ? RuyiIcons.statusSuccess
                    : rejected
                        ? RuyiIcons.unavailable
                        : RuyiIcons.cancelled,
                size: 13,
                color: statusColor,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  card.body,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.caption.copyWith(
                    
                    fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                    color: palette.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _ToolApprovalBadge(label: statusLabel, kind: approvalKind),
            ],
          ),
        ),
      );
    }

    if (card.kind == TimelineCardKind.approval || card.kind == TimelineCardKind.error) {
      final isError = card.kind == TimelineCardKind.error;
      final isCancelled = _isCancelledAttempt(card);
      final isApprovalBlocked = card.errorCode == 'APPROVAL_BLOCKED';
      final loopRule = card.title == 'loop/tripped' ? (card.errorCode ?? '') : '';
      final approvalParts =
          isApprovalBlocked ? card.body.split(':') : const <String>[];
      final approvalPolicy =
          approvalParts.length > 2 ? approvalParts[1] : 'ask';
      final approvalCount = approvalParts.length > 2
          ? (int.tryParse(approvalParts[2]) ?? 0)
          : 0;
      final isTimeout = isError &&
          !isCancelled &&
          (card.body.toLowerCase().contains('timeout') ||
              card.body.toLowerCase().contains('deadline exceeded'));
      final accentColor = isCancelled
          ? palette.textSecondary
          : isTimeout
              ? palette.warning
              : isApprovalBlocked
                  ? palette.warning
              : isError
                  ? palette.error
                  : palette.warning;
      final bgColor = isCancelled
          ? palette.bgSubtle.withValues(alpha: 0.6)
          : isApprovalBlocked
              ? palette.warningBg
          : isError
              ? palette.bgCode
              : palette.warningBg;
      final borderColor = isCancelled
          ? palette.borderHairline
          : isApprovalBlocked
              ? palette.warningBorder.withValues(alpha: 0.6)
          : isError
              ? palette.borderHairline
              : palette.warningBorder.withValues(alpha: 0.5);
      final hasTechDetails = isError &&
          ((card.errorCode != null && card.errorCode!.isNotEmpty) ||
              card.body.trim().isNotEmpty);
      final summaryTitle = isCancelled
          ? tr(context, en: 'Stopped', zh: '已停止')
          : isTimeout
              ? tr(context, en: 'Request timed out', zh: '请求超时')
              : isApprovalBlocked
                  ? tr(context, en: 'Approval blocked this turn', zh: '审批阻止了本轮操作')
              : card.title == 'assistant/attempt'
                  ? l10n.requestFailed
                  : card.title == 'approval/asked'
                      ? l10n.approvalRequested
                      : loopRule == 'token_budget'
                          ? tr(context, en: 'Turn budget exhausted', zh: '本轮预算已用尽')
                          : loopRule == 'step_budget'
                              ? tr(context, en: 'Step limit reached', zh: '已达单轮步数上限')
                              : loopRule == 'time_budget'
                                  ? tr(context, en: 'Time limit reached', zh: '已达单轮时间上限')
                                  : loopRule == 'no_progress'
                                      ? tr(context, en: 'No progress detected', zh: '连续多步没有进展')
                                      : loopRule == 'repeated_failure'
                                          ? tr(context, en: 'Repeated failure detected', zh: '检测到重复失败')
                      : card.title;
      final summaryBody = isCancelled
          ? tr(context, en: 'Generation stopped before completion.', zh: '生成在完成前已停止。')
          : isTimeout
              ? tr(
                  context,
                  en: 'The model took too long to respond. Try again.',
                  zh: '模型响应超时，可重试继续。',
                )
              : isApprovalBlocked
                  ? (approvalPolicy == 'never'
                      ? tr(
                          context,
                          en: 'Current approval policy is auto-deny, so $approvalCount approval-required action(s) were not executed. Switch to Ask and retry.',
                          zh: '当前审批策略是“自动拒绝”，$approvalCount 个需审批操作没有执行。切到“需确认”后可重试。',
                        )
                      : tr(
                          context,
                          en: '$approvalCount action(s) were rejected and not executed. Confirm permissions before retrying.',
                          zh: '本轮有 $approvalCount 个操作被拒绝，未执行。确认权限后再重试。',
                        ))
              : loopRule == 'token_budget'
                  ? tr(
                      context,
                      en: 'Effective tokens exceeded the turn budget, so execution stopped. Completed work is kept; narrow the task or send “continue” for another turn.',
                      zh: '本轮有效 token 已超过上限，已停止执行以避免失控消耗。已完成内容会保留，可缩小任务范围或发送“继续”接着做。',
                    )
                  : loopRule == 'step_budget'
                      ? tr(
                          context,
                          en: 'This turn reached the step limit and paused. Completed work is kept; send “continue” for another turn.',
                          zh: '本轮已达到步数上限并暂停。已完成内容会保留，发送“继续”可接着做。',
                        )
                      : loopRule == 'time_budget'
                          ? tr(
                              context,
                              en: 'This turn reached the time limit and paused. Send “continue” to keep going in a new turn.',
                              zh: '本轮已达到时间上限并暂停。发送“继续”可在下一轮接着做。',
                            )
              : null;
      return Container(
        width: double.infinity,
        margin: EdgeInsets.only(
          left: isError ? 0 : 16,
          bottom: isError ? 8 : 4,
        ),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: bgColor,
          border: Border.all(color: borderColor),
          borderRadius: BorderRadius.circular(RuyiRadius.md),
        ),
        child: DecoratedBox(
          decoration: isError && !isCancelled
              ? BoxDecoration(
                  border: Border(
                    left: BorderSide(color: accentColor, width: 3),
                  ),
                )
              : const BoxDecoration(),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    HugeIcon(
                      icon: isCancelled
                          ? RuyiIcons.cancelled
                          : isTimeout
                              ? RuyiIcons.timer
                              : isApprovalBlocked
                                  ? RuyiIcons.shield
                              : isError
                                  ? RuyiIcons.error
                                  : RuyiIcons.shield,
                      size: 14,
                      color: accentColor,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        summaryTitle,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.sectionHeader.copyWith(
                          
                          fontWeight: FontWeight.w600,
                          color: isCancelled ? palette.textSecondary : accentColor,
                        ),
                      ),
                    ),
                    if (isApprovalBlocked && approvalPolicy == 'never') ...[
                      const SizedBox(width: 6),
                      _MiniAction(
                        icon: RuyiIcons.shield,
                        label: tr(context, en: 'Switch to Ask', zh: '切换为需确认'),
                        onTap: () => context.read<WorkbenchBloc>().add(
                              const WorkbenchApprovalPolicyChanged('ask'),
                            ),
                      ),
                    ],
                    if (isError && (card.rawPrompt ?? '').trim().isNotEmpty) ...[
                      const SizedBox(width: 6),
                      _MiniAction(
                        icon: RuyiIcons.undo,
                        label: tr(context, en: 'Retry', zh: '重试'),
                        onTap: () => context.read<WorkbenchBloc>().add(
                              WorkbenchRetryPrompt(card.rawPrompt!),
                            ),
                      ),
                    ],
                    if (card.body.isNotEmpty)
                      _ToolIconButton(
                        icon: RuyiIcons.copy,
                        tooltip: l10n.copy,
                        onPressed: () => _copyWithToast(context, card.body),
                      ),
                  ],
                ),
                if (summaryBody != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    summaryBody,
                    style: RuyiTextStyles.label.copyWith(
                      
                      height: 1.45,
                      color: palette.textSecondary,
                    ),
                  ),
                ] else if (!isError && card.body.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    card.body,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.mono.copyWith(
                      
                      height: 1.4,
                      fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                      color: palette.textPrimary,
                    ),
                  ),
                ],
                if (hasTechDetails) ...[
                  const SizedBox(height: 4),
                  InkWell(
                    borderRadius: BorderRadius.circular(RuyiRadius.xs),
                    onTap: () => setState(
                      () => _errorDetailsExpanded = !_errorDetailsExpanded,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          HugeIcon(
                            icon: _errorDetailsExpanded
                                ? RuyiIcons.chevronDown
                                : RuyiIcons.chevronRight,
                            size: 12,
                            color: palette.textMuted,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _errorDetailsExpanded
                                ? tr(context, en: 'Hide details', zh: '收起详情')
                                : tr(context, en: 'Technical details', zh: '技术详情'),
                            style: RuyiTextStyles.caption.copyWith(
                              
                              color: palette.textMuted,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_errorDetailsExpanded) ...[
                    const SizedBox(height: 4),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: palette.bgCanvas,
                        borderRadius: BorderRadius.circular(RuyiRadius.sm),
                        border: Border.all(color: palette.borderHairline),
                      ),
                      child: SelectableText(
                        () {
                          final bodyText = card.body.trim();
                          final code = card.errorCode?.trim() ?? '';
                          if (code.isEmpty) return bodyText;
                          if (bodyText.isEmpty) return code;
                          if (bodyText.startsWith('$code:')) return bodyText;
                          return '$code: $bodyText';
                        }(),
                        style: RuyiTextStyles.caption.copyWith(
                          
                          height: 1.4,
                          fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      );
    }

    if (card.kind == TimelineCardKind.plan) {
      final lines = card.body
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList(growable: false);
      final explanation = (card.meta ?? '').trim();
      final showApprove = widget.canApprovePlan && lines.isNotEmpty;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: palette.bgSidebar,
            borderRadius: BorderRadius.circular(RuyiRadius.md),
            border: Border.all(color: palette.borderHairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  HugeIcon(icon: RuyiIcons.checklist, size: 14, color: palette.accent),
                  const SizedBox(width: 6),
                  Text(
                    card.title.isNotEmpty && card.title != 'plan'
                        ? card.title
                        : tr(context, en: 'Plan', zh: '计划'),
                    style: RuyiTextStyles.sectionHeader.copyWith(
                      
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                ],
              ),
              if (explanation.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: palette.bgCanvas,
                    borderRadius: BorderRadius.circular(RuyiRadius.sm),
                    border: Border.all(color: palette.borderHairline),
                  ),
                  child: Text(
                    explanation,
                    style: RuyiTextStyles.caption.copyWith(
                      height: 1.45,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ],
              if (lines.isNotEmpty) const SizedBox(height: 6),
              for (final line in lines) _buildPlanStep(context, line),
              if (showApprove) ...[
                const SizedBox(height: 8),
                Container(height: 1, color: palette.borderHairline),
                const SizedBox(height: 8),
                Text(
                  tr(
                    context,
                    en: 'Approve to switch to Build and continue automatically.',
                    zh: '批准后切换到构建模式并自动继续执行。',
                  ),
                  style: RuyiTextStyles.caption.copyWith(
                    height: 1.4,
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    key: const ValueKey('plan_approve_btn'),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                    onPressed: widget.planApprovalPending
                        ? null
                        : () => context
                            .read<WorkbenchBloc>()
                            .add(const WorkbenchPlanApproved()),
                    icon: widget.planApprovalPending
                        ? SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.7,
                              color: palette.textMuted,
                            ),
                          )
                        : HugeIcon(
                            icon: RuyiIcons.arrowRight,
                            size: 14,
                            color: Theme.of(context).colorScheme.onPrimary,
                          ),
                    label: Text(
                      widget.planApprovalPending
                          ? tr(context, en: 'Approving…', zh: '正在进入构建…')
                          : tr(context, en: 'Approve & build', zh: '批准并构建'),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (card.kind == TimelineCardKind.audit) {
      final status = card.toolStatus;
      final isErr = status == 'error';
      final isOk = status == 'ok';
      final rawTitle = card.title;
      final rawMeta = card.meta ?? '';
      final String friendlyLabel;
      if (rawTitle == 'effect/Snapshot') {
        if (rawMeta.contains('snapshot_pre')) {
          friendlyLabel = tr(context, en: 'Pre-edit snapshot', zh: '执行前快照');
        } else if (rawMeta.contains('snapshot_post')) {
          friendlyLabel = tr(context, en: 'Post-edit snapshot', zh: '执行后快照');
        } else {
          friendlyLabel = tr(context, en: 'Snapshot', zh: '快照');
        }
      } else if (rawTitle == 'effect/LLMCall') {
        friendlyLabel = tr(context, en: 'Model call', zh: '模型调用');
      } else if (rawTitle == 'fs/observed' || rawTitle.startsWith('fs.observed')) {
        friendlyLabel = tr(context, en: 'Workspace check', zh: '工作区检查');
      } else if (rawTitle == 'subagent') {
        friendlyLabel = tr(context, en: 'Subagent', zh: '子代理');
      } else if (rawMeta.isNotEmpty) {
        friendlyLabel = '$rawTitle · $rawMeta';
      } else {
        friendlyLabel = rawTitle;
      }
      final rawDetail = [
        if (rawTitle.isNotEmpty) rawMeta.isNotEmpty ? '$rawTitle · $rawMeta' : rawTitle,
        if (card.body.isNotEmpty) card.body,
      ].join('\n');
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(RuyiRadius.sm),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      HugeIcon(
                        icon: RuyiIcons.verified,
                        size: 12,
                        color: isErr
                            ? palette.error
                            : isOk
                                ? palette.success
                                : palette.textMuted,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          friendlyLabel,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.caption.copyWith(
                            
                            color: isErr ? palette.error : palette.textMuted,
                          ),
                        ),
                      ),
                      HugeIcon(
                        icon: _expanded
                            ? RuyiIcons.chevronDown
                            : RuyiIcons.chevronRight,
                        size: 12,
                        color: palette.textMuted,
                      ),
                    ],
                  ),
                  if (_expanded && rawDetail.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4, left: 16),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: palette.bgSubtle.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(RuyiRadius.sm),
                          border: Border.all(
                            color: palette.borderHairline.withValues(alpha: 0.7),
                          ),
                        ),
                        child: SelectableText(
                          rawDetail,
                          style: RuyiTextStyles.caption.copyWith(
                            
                            height: 1.4,
                            fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // 5. Assistant prose directly on canvas.
    if (widget.hideAssistantFooter) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: RuyiLayout.proseMaxWidth),
            child: FormattedMarkdownBody(body: card.body, parseFences: true),
          ),
        ),
      );
    }
    final metricParts = <String>[];
    if (card.inputTokens != null) {
      metricParts.add(
        tr(
          context,
          en: 'in ${compactTokens(card.inputTokens!)}',
          zh: '输入 ${compactTokens(card.inputTokens!)}',
        ),
      );
    }
    if (card.outputTokens != null) {
      metricParts.add(
        tr(
          context,
          en: 'out ${compactTokens(card.outputTokens!)}',
          zh: '输出 ${compactTokens(card.outputTokens!)}',
        ),
      );
    }
    if (card.cacheHitPercent != null) {
      metricParts.add(
        tr(
          context,
          en: '${card.cacheHitPercent!.round()}% cache',
          zh: '缓存 ${card.cacheHitPercent!.round()}%',
        ),
      );
    }
    if (card.durationMs != null && card.durationMs! > 0) {
      metricParts.add('${(card.durationMs! / 1000).toStringAsFixed(1)}s');
    }
    if (card.costUsd != null && card.costUsd! > 0) {
      metricParts.add('\$${card.costUsd!.toStringAsFixed(4)}');
    }
    final assistantMeta = metricParts.isEmpty ? null : metricParts.join(' · ');
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: RuyiLayout.proseMaxWidth),
                child: FormattedMarkdownBody(body: card.body, parseFences: true),
              ),
            ),
            if (assistantMeta != null && !widget.hideAssistantMeta)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  assistantMeta,
                  style: RuyiTextStyles.caption.copyWith(
                    
                    color: palette.textMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            const SizedBox(height: 4),
            AnimatedOpacity(
              duration: RuyiMotion.effective(context, RuyiMotion.instant),
              opacity: (widget.alwaysShowActions || _hovered) ? 1.0 : 0.0,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _CopyMiniAction(
                    label: l10n.copy,
                    text: card.body,
                  ),
                  const SizedBox(width: 2),
                  _OverflowMiniMenu(
                    onRetry: (card.rawPrompt ?? '').trim().isNotEmpty
                        ? () => context
                            .read<WorkbenchBloc>()
                            .add(WorkbenchRetryPrompt(card.rawPrompt!))
                        : null,
                    onFork: (card.endSeq != null && card.endSeq! >= 0)
                        ? () => context
                            .read<WorkbenchBloc>()
                            .add(WorkbenchForkAtSeq(card.endSeq!))
                        : null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OptimisticUserBubble extends StatelessWidget {
  const _OptimisticUserBubble({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: RuyiLayout.userBubbleMaxWidth,
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: palette.bgUserBubble,
              border: Border.all(
                color: palette.borderHairline.withValues(alpha: 0.85),
              ),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(16),
                topRight: Radius.circular(16),
                bottomLeft: Radius.circular(16),
                bottomRight: Radius.circular(6),
              ),
            ),
            child: FormattedMarkdownBody(body: text, parseFences: true),
          ),
        ),
      ),
    );
  }
}

class _WaitingIndicator extends StatelessWidget {
  const _WaitingIndicator();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          const SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 1.7),
          ),
          const SizedBox(width: 8),
          Text(
            tr(context, en: 'Thinking…', zh: '思考中…'),
            style: RuyiTextStyles.label.copyWith( color: palette.textSecondary),
          ),
        ],
      ),
    );
  }
}
class _StreamingCard extends StatelessWidget {
  const _StreamingCard({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocSelector<WorkbenchBloc, WorkbenchState,
        ({String reasoning, String text})>(
      selector: (state) => (
        reasoning: state.session.streamingReasoning,
        text: state.session.streamingText,
      ),
      builder: (context, stream) {
        final reasoning = stream.reasoning;
        final text = stream.text;
        if (reasoning.isEmpty && text.isEmpty) {
          return const SizedBox.shrink();
        }
        final palette = context.palette;
        final l10n = context.l10n;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (reasoning.isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: palette.bgCode,
                    border: Border.all(color: palette.borderHairline),
                    borderRadius: BorderRadius.circular(RuyiRadius.md),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const SizedBox(
                            width: 11,
                            height: 11,
                            child: CircularProgressIndicator(strokeWidth: 1.7),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            l10n.thinking,
                            style: RuyiTextStyles.caption.copyWith(
                              fontWeight: FontWeight.w600,
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        reasoning,
                        style: RuyiTextStyles.mono.copyWith(
                          height: 1.45,
                          fontFamily: RuyiTextStyles.monoFamily,
                          fontFamilyFallback: RuyiTextStyles.monoFallback,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              if (text.isNotEmpty)
                Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: RuyiLayout.proseMaxWidth,
                    ),
                    child: FormattedMarkdownBody(body: text, parseFences: true),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

void _copyWithToast(BuildContext context, String text) {
  Clipboard.setData(ClipboardData(text: text));
  RuyiToast.show(
    context,
    tr(context, en: 'Copied to clipboard', zh: '已复制到剪贴板'),
    kind: RuyiToastKind.success,
    duration: const Duration(milliseconds: 1400),
  );
}

class _MiniAction extends StatefulWidget {
  const _MiniAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final List<List<dynamic>> icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  State<_MiniAction> createState() => _MiniActionState();
}

class _MiniActionState extends State<_MiniAction> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final fg = widget.color ?? (_hovered ? palette.textPrimary : palette.textMuted);
    return Tooltip(
      message: widget.label,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: RuyiMotion.effective(context, RuyiMotion.instant),
          curve: RuyiMotion.curve,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(RuyiRadius.sm),
            border: _focused
                ? Border.all(color: palette.accent, width: 2)
                : null,
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(RuyiRadius.sm),
            child: InkWell(
              onTap: widget.onTap,
              onFocusChange: (value) {
                if (value != _focused) setState(() => _focused = value);
              },
              focusColor: Colors.transparent,
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
              hoverColor: palette.bgHover,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 28),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      HugeIcon(icon: widget.icon, size: 14, color: fg),
                      const SizedBox(width: 4),
                      Text(
                        widget.label,
                        style: RuyiTextStyles.caption.copyWith(color: fg),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CopyMiniAction extends StatefulWidget {
  const _CopyMiniAction({
    required this.label,
    required this.text,
  });

  final String label;
  final String text;

  @override
  State<_CopyMiniAction> createState() => _CopyMiniActionState();
}

class _CopyMiniActionState extends State<_CopyMiniAction> {
  bool _copied = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _onTap() {
    _copyWithToast(context, widget.text);
    setState(() => _copied = true);
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return _MiniAction(
      icon: _copied ? RuyiIcons.check : RuyiIcons.copy,
      label: _copied ? tr(context, en: 'Copied', zh: '已复制') : widget.label,
      color: _copied ? palette.success : null,
      onTap: _onTap,
    );
  }
}

class _OverflowMiniMenu extends StatelessWidget {
  const _OverflowMiniMenu({
    this.onRetry,
    this.onFork,
  });

  final VoidCallback? onRetry;
  final VoidCallback? onFork;

  @override
  Widget build(BuildContext context) {
    if (onRetry == null && onFork == null) {
      return const SizedBox.shrink();
    }
    final palette = context.palette;
    return PopupMenuButton<String>(
      tooltip: tr(context, en: 'More actions', zh: '更多操作'),
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        side: BorderSide(color: palette.borderHairline),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: HugeIcon(
            icon: RuyiIcons.more,
            size: 14,
            color: palette.textMuted,
          ),
        ),
      ),
      itemBuilder: (context) => [
        if (onRetry != null)
          PopupMenuItem<String>(
            value: 'retry',
            height: 32,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                HugeIcon(icon: RuyiIcons.undo, size: 14, color: palette.textSecondary),
                const SizedBox(width: 8),
                Text(
                  tr(context, en: 'Retry', zh: '重试'),
                  style: RuyiTextStyles.label.copyWith( color: palette.textPrimary),
                ),
              ],
            ),
          ),
        if (onFork != null)
          PopupMenuItem<String>(
            value: 'fork',
            height: 32,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                HugeIcon(icon: RuyiIcons.gitBranch, size: 14, color: palette.textSecondary),
                const SizedBox(width: 8),
                Text(
                  tr(context, en: 'Fork here', zh: '从此分叉'),
                  style: RuyiTextStyles.label.copyWith( color: palette.textPrimary),
                ),
              ],
            ),
          ),
      ],
      onSelected: (value) {
        if (value == 'retry') {
          onRetry?.call();
        } else if (value == 'fork') {
          onFork?.call();
        }
      },
    );
  }
}

class _OnboardHint extends StatelessWidget {
  const _OnboardHint({required this.keys, required this.label});

  final String keys;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: palette.bgSidebar,
            borderRadius: BorderRadius.circular(RuyiRadius.sm),
            border: Border.all(color: palette.borderHairline),
            boxShadow: [
              BoxShadow(
                color: palette.borderStrong.withValues(alpha: 0.75),
                offset: const Offset(0, 1.5),
                blurRadius: 0,
              ),
            ],
          ),
          child: Text(
            keys,
            style: RuyiTextStyles.micro.copyWith(
              
              fontWeight: FontWeight.w500,
              fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
              color: palette.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: RuyiTextStyles.caption.copyWith( color: palette.textMuted),
        ),
      ],
    );
  }
}

({List<TimelineCard> cards, Map<int, String> approvalOutcomeByToolSeq})
    _collapseResolvedApprovals(List<TimelineCard> cards) {
  final out = <TimelineCard>[];
  final outcomes = <int, String>{};
  for (final card in cards) {
    final isResolvedApproval = card.kind == TimelineCardKind.approval &&
        (card.toolStatus == 'ok' ||
            card.toolStatus == 'error' ||
            card.toolStatus == 'interrupted');
    if (isResolvedApproval) {
      TimelineCard? matchedTool;
      final lower = (out.length - 4).clamp(0, out.length);
      for (var i = out.length - 1; i >= lower; i--) {
        final prev = out[i];
        final name = prev.toolName;
        if (prev.kind == TimelineCardKind.tool &&
            name != null &&
            name.isNotEmpty &&
            (card.body == name ||
                card.body.startsWith('$name ') ||
                card.body.startsWith('$name ·'))) {
          matchedTool = prev;
          break;
        }
      }
      if (matchedTool != null) {
        outcomes[matchedTool.seq] = card.toolStatus!;
        continue;
      }
    }
    out.add(card);
  }
  return (cards: out, approvalOutcomeByToolSeq: outcomes);
}

int? _focusGroupIndexForSeq(
  List<List<TimelineCard>> groups,
  int? seq,
) {
  if (seq == null || groups.isEmpty) return null;
  int? nearestBefore;
  for (var index = 0; index < groups.length; index++) {
    for (final card in groups[index]) {
      final endSeq = card.endSeq ?? card.seq;
      if (card.seq <= seq && seq <= endSeq) {
        return index;
      }
      if (card.seq <= seq) {
        nearestBefore = index;
      }
    }
  }
  return nearestBefore ?? 0;
}

List<List<TimelineCard>> _groupTimelineCards(List<TimelineCard> cards) {
  final result = <List<TimelineCard>>[];
  for (final card in cards) {
    final isGroupable = card.kind == TimelineCardKind.tool;
    if (isGroupable &&
        result.isNotEmpty &&
        result.last.last.kind == TimelineCardKind.tool) {
      result.last.add(card);
    } else {
      result.add([card]);
    }
  }
  return result;
}

/// Compact breakdown of the tools inside a collapsed group, e.g.
/// `read ×2 · edit ×1`, ordered by frequency then first appearance.
String _toolGroupBreakdown(List<TimelineCard> cards) {
  final counts = <String, int>{};
  for (final card in cards) {
    if (card.kind != TimelineCardKind.tool) continue;
    final name = (card.toolName ?? card.title.replaceFirst('tool: ', '')).trim();
    if (name.isEmpty) continue;
    counts[name] = (counts[name] ?? 0) + 1;
  }
  if (counts.isEmpty) return '';
  final names = counts.keys.toList(growable: false);
  final order = <String, int>{
    for (var i = 0; i < names.length; i++) names[i]: i,
  };
  final sorted = names.toList()
    ..sort((a, b) {
      final byCount = counts[b]!.compareTo(counts[a]!);
      return byCount != 0 ? byCount : order[a]!.compareTo(order[b]!);
    });
  final shown = sorted.take(3).map((name) {
    final count = counts[name]!;
    return count > 1 ? '$name ×$count' : name;
  }).join(' · ');
  if (sorted.length <= 3) return shown;
  return '$shown · +${sorted.length - 3}';
}

class _ToolGroupCard extends StatefulWidget {
  const _ToolGroupCard({
    super.key,
    required this.cards,
    this.approvalOutcomeByToolSeq = const <int, String>{},
  });

  final List<TimelineCard> cards;
  final Map<int, String> approvalOutcomeByToolSeq;

  @override
  State<_ToolGroupCard> createState() => _ToolGroupCardState();
}

class _ToolGroupCardState extends State<_ToolGroupCard> {
  bool _expanded = false;
  bool _sawError = false;

  @override
  void initState() {
    super.initState();
    _sawError = widget.cards.any((c) => c.toolStatus == 'error');
    _expanded = _sawError;
  }

  @override
  void didUpdateWidget(covariant _ToolGroupCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final hasError = widget.cards.any((c) => c.toolStatus == 'error');
    if (hasError && !_sawError) {
      setState(() => _expanded = true);
    }
    _sawError = hasError;
  }

  String _label(TimelineCard card) {
    final name = card.toolName ?? card.title.replaceFirst('tool: ', '');
    final meta = (card.meta ?? '').trim();
    return meta.isEmpty ? name : '$name · $meta';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final toolCards = widget.cards
        .where((c) => c.kind == TimelineCardKind.tool)
        .toList(growable: false);
    final cards = toolCards.isEmpty ? widget.cards : toolCards;
    final count = cards.length;
    final running = cards.where((c) => c.toolStatus == 'running').toList(growable: false);
    final errors = cards.where((c) => c.toolStatus == 'error').toList(growable: false);
    final hasRunning = running.isNotEmpty;
    final hasError = errors.isNotEmpty;
    final active = hasRunning ? running.last : (hasError ? errors.last : cards.last);
    final totalMs = cards.fold<int>(0, (sum, c) => sum + (c.durationMs ?? 0));
    final doneCount = count - running.length;
    final breakdown = _toolGroupBreakdown(cards);
    final breakdownSuffix = breakdown.isEmpty ? '' : ' · $breakdown';
    final String headerText;
    if (hasRunning) {
      final step = doneCount + 1;
      final failSuffix = hasError
          ? tr(
              context,
              en: ' · ${errors.length} failed',
              zh: ' · ${errors.length} 次失败',
            )
          : '';
      headerText = tr(
        context,
        en: 'Running $step/$count · ${_label(active)}$failSuffix',
        zh: '正在执行 $step/$count · ${_label(active)}$failSuffix',
      );
    } else if (hasError) {
      headerText = tr(
        context,
        en: 'Executed $count steps · ${errors.length} failed$breakdownSuffix',
        zh: '执行工具 $count 次 · ${errors.length} 次失败$breakdownSuffix',
      );
    } else {
      final suffix = totalMs > 0 ? ' · ${(totalMs / 1000).toStringAsFixed(1)}s' : '';
      headerText = tr(
        context,
        en: 'Executed $count steps$breakdownSuffix$suffix',
        zh: '执行工具 $count 次$breakdownSuffix$suffix',
      );
    }
    final statusColor = hasRunning
        ? palette.accent
        : hasError
            ? palette.error
            : palette.success;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(RuyiRadius.md),
            hoverColor: palette.bgHover,
            child: Container(
              constraints: const BoxConstraints(minHeight: 32),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(
                children: [
                  HugeIcon(
                    icon: _expanded
                        ? RuyiIcons.chevronDown
                        : RuyiIcons.chevronRight,
                    size: 13,
                    color: palette.textMuted,
                  ),
                  const SizedBox(width: 6),
                  if (hasRunning)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: SizedBox(
                        width: 11,
                        height: 11,
                        child: CircularProgressIndicator(strokeWidth: 1.6, color: statusColor),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: HugeIcon(
                        icon: hasError
                            ? RuyiIcons.warning
                            : RuyiIcons.statusSuccess,
                        size: 13,
                        color: statusColor,
                      ),
                    ),
                  Expanded(
                    child: Text(
                      headerText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.bodySmall.copyWith(
                        
                        color: hasError ? palette.error : palette.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Container(
              margin: const EdgeInsets.only(left: 8, top: 4),
              padding: const EdgeInsets.only(left: 12),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(
                    color: palette.borderHairline,
                    width: 1.5,
                  ),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final card in widget.cards)
                    _CardItem(
                      key: ValueKey('grp:${card.seq}:${card.kind.name}'),
                      card: card,
                      approvalOutcome: widget.approvalOutcomeByToolSeq[card.seq],
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Renders thumbnail previews for multimodal user-message attachments. Blob
/// bytes are fetched from the host's BlobStore via GET /blobs/{hash}.
class _AttachmentThumbnails extends StatefulWidget {
  const _AttachmentThumbnails({required this.blobs});

  final List<String> blobs;

  @override
  State<_AttachmentThumbnails> createState() => _AttachmentThumbnailsState();
}

class _AttachmentThumbnailsState extends State<_AttachmentThumbnails> {
  final Map<String, Future<Uint8List?>> _loads = <String, Future<Uint8List?>>{};

  Future<Uint8List?> _load(String hash) {
    return _loads.putIfAbsent(hash, () async {
      try {
        if (!sl.isRegistered<RuyiApiClientManager>()) return null;
        final client = sl<RuyiApiClientManager>().current;
        if (client == null) return null;
        return await client.requestBytes('GET', '/blobs/$hash');
      } catch (_) {
        return null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final hash in widget.blobs)
          ClipRRect(
            borderRadius: BorderRadius.circular(RuyiRadius.md),
            child: FutureBuilder<Uint8List?>(
              future: _load(hash),
              builder: (context, snap) {
                final bytes = snap.data;
                if (bytes != null && bytes.isNotEmpty) {
                  return Image.memory(
                    bytes,
                    width: 48,
                    height: 48,
                    fit: BoxFit.cover,
                  );
                }
                return Container(
                  width: 48,
                  height: 48,
                  color: palette.bgSubtle,
                  child: HugeIcon(
                    icon: RuyiIcons.attachment,
                    size: 16,
                    color: palette.textMuted,
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _SearchNavButton extends StatelessWidget {
  const _SearchNavButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onTap,
  });

  final List<List<dynamic>> icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: RuyiRadius.radiusXs,
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: HugeIcon(
            icon: icon,
            size: 14,
            color: enabled
                ? palette.textSecondary
                : palette.textMuted.withValues(alpha: 0.4),
          ),
        ),
      ),
    );
  }
}
