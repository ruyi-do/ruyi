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
part 'timeline_list_chrome.dart';
part 'timeline_card_item.dart';
part 'timeline_tail_widgets.dart';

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

