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
import 'mermaid_preview.dart';
import 'trust_bar.dart';

class TimelinePane extends StatefulWidget {
  const TimelinePane({
    super.key,
    required this.scrollController,
    this.onOpenDiffTab,
    this.onQuickPrompt,
    this.searchOpen = false,
    this.onCloseSearch,
  });

  final ScrollController scrollController;
  final VoidCallback? onOpenDiffTab;
  final ValueChanged<String>? onQuickPrompt;
  final bool searchOpen;
  final VoidCallback? onCloseSearch;

  @override
  State<TimelinePane> createState() => _TimelinePaneState();
}

class _TimelinePaneState extends State<TimelinePane> {
  static const _diffParser = UnifiedDiffParser();
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String _searchQuery = '';
  bool _pinnedToBottom = true;
  bool _diffSummaryExpanded = false;
  int _lastCardCount = 0;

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
      _searchCtrl.clear();
      _searchQuery = '';
    }
  }

  @override
  void dispose() {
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

  void _scrollToBottom({bool animate = true}) {
    if (!widget.scrollController.hasClients) return;
    final pos = widget.scrollController.position;
    pos.jumpTo(pos.maxScrollExtent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.scrollController.hasClients) return;
      final settled = widget.scrollController.position;
      if ((settled.maxScrollExtent - settled.pixels).abs() > 1) {
        settled.jumpTo(settled.maxScrollExtent);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<WorkbenchBloc, WorkbenchState>(
      listenWhen: (p, n) =>
          p.cards.length != n.cards.length ||
          p.streamingText.length != n.streamingText.length ||
          p.streamingReasoning.length != n.streamingReasoning.length ||
          p.optimisticPrompt != n.optimisticPrompt,
      listener: (context, state) {
        final cardsChanged = state.cards.length != _lastCardCount;
        _lastCardCount = state.cards.length;
        final hasStreaming =
            state.streamingText.isNotEmpty || state.streamingReasoning.isNotEmpty;
        if (_pinnedToBottom &&
            (state.visibleCards.isNotEmpty ||
                hasStreaming ||
                (state.optimisticPrompt ?? '').trim().isNotEmpty)) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _scrollToBottom(animate: cardsChanged),
          );
        }
      },
      buildWhen: (p, n) =>
          p.connected != n.connected ||
          p.activeSessionId != n.activeSessionId ||
          p.cards != n.cards ||
          p.trustByTurn != n.trustByTurn ||
          p.planSteps != n.planSteps ||
          p.showAuditCards != n.showAuditCards ||
          p.activeDiff != n.activeDiff ||
          p.turnRunning != n.turnRunning ||
          p.streamingText != n.streamingText ||
          p.streamingReasoning != n.streamingReasoning ||
          p.optimisticPrompt != n.optimisticPrompt,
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
                          borderRadius: BorderRadius.circular(14),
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
                        style: TextStyle(
                          fontSize: 21,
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
                            borderRadius: BorderRadius.circular(18),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: palette.bgSidebar,
                                borderRadius: BorderRadius.circular(18),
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
                                      style: TextStyle(
                                        fontSize: 12,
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
                        icon: const HugeIcon(
                          icon: RuyiIcons.add,
                          size: 16,
                          color: Colors.white,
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
                                label: Text(item.$1, style: const TextStyle(fontSize: 11.5)),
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
                        style: TextStyle(fontSize: 11.5, height: 1.45, color: palette.textMuted),
                      ),
                    ],
                  ),
                ),
              ),
              ),
            ),
          );
        }

        final diff = state.activeDiff;
        final sections = diff == null
            ? const <DiffFileSection>[]
            : _diffParser.parseSections(diff.diff);
        final totalAdded = sections.fold<int>(0, (sum, s) => sum + s.addedCount);
        final totalRemoved = sections.fold<int>(0, (sum, s) => sum + s.removedCount);
        final allVisibleCards = state.visibleCards;
        final trimmedQuery = _searchQuery.trim().toLowerCase();
        final filtering = widget.searchOpen && trimmedQuery.isNotEmpty;
        final visibleCards = filtering
            ? allVisibleCards
                .where(
                  (c) =>
                      c.title.toLowerCase().contains(trimmedQuery) ||
                      c.body.toLowerCase().contains(trimmedQuery),
                )
                .toList(growable: false)
            : allVisibleCards;
        final hasDiffSummary = diff != null && diff.paths.isNotEmpty;
        final showJump = !_pinnedToBottom && visibleCards.isNotEmpty;

        final hasStreaming =
            !filtering &&
            (state.streamingText.isNotEmpty || state.streamingReasoning.isNotEmpty);
        return Container(
          color: palette.bgCanvas,
          child: LayoutBuilder(
            builder: (context, constraints) {
              return Stack(
                children: [
                  Builder(
                    builder: (context) {
                      if (filtering && visibleCards.isEmpty) {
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
                      final grouped = _groupTimelineCards(visibleCards);
                      final optimistic = filtering ? '' : (state.optimisticPrompt ?? '').trim();
                      final showOptimistic = optimistic.isNotEmpty;
                      final hasRunningTool = visibleCards.any(
                        (c) => c.kind == TimelineCardKind.tool && c.toolStatus == 'running',
                      );
                      final showWaiting =
                          !filtering && state.turnRunning && !hasStreaming && !hasRunningTool;
                      final tailCount = (showOptimistic ? 1 : 0) +
                          (hasStreaming ? 1 : 0) +
                          (showWaiting ? 1 : 0);
                      return ListView.builder(
                        controller: widget.scrollController,
                        physics: const ClampingScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(24, widget.searchOpen ? 56 : 16, 24, 52),
                        itemCount: grouped.length + tailCount,
                        itemBuilder: (context, index) {
                          Widget cardWidget;
                          if (index < grouped.length) {
                            final entry = grouped[index];
                            if (entry.length > 1) {
                              cardWidget = _ToolGroupCard(
                                key: ValueKey('${state.activeSessionId ?? ''}:grp:${entry.first.seq}:$index'),
                                cards: entry,
                              );
                            } else {
                              final card = entry.first;
                              final isTurnEnd = card.kind == TimelineCardKind.system &&
                                  (card.title == 'turn/end' ||
                                      card.title.startsWith('turn/abort') ||
                                      card.title.startsWith('turn/cancel') ||
                                      card.title.startsWith('turn/interrupt'));
                              final trust = isTurnEnd ? state.trustByTurn[card.turnIndex] : null;
                              if (trust != null) {
                                String? messageText;
                                for (var j = index - 1; j >= 0; j--) {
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
                                    index + 1 < grouped.length) {
                                  final nextEntry = grouped[index + 1];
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
                                        state.trustByTurn[nextCard.turnIndex] != null) {
                                      hasTurnFooter = true;
                                    }
                                  }
                                }
                                cardWidget = _CardItem(
                                  key: ValueKey('${state.activeSessionId ?? ''}:${card.seq}:${card.kind.name}:$index'),
                                  card: card,
                                  hideAssistantFooter: hasTurnFooter,
                                );
                              }
                            }
                          } else {
                            var tailIndex = index - grouped.length;
                            if (showOptimistic && tailIndex == 0) {
                              cardWidget = _OptimisticUserBubble(text: optimistic);
                            } else {
                              if (showOptimistic) tailIndex -= 1;
                              if (hasStreaming && tailIndex == 0) {
                                cardWidget = _StreamingCard(
                                  reasoning: state.streamingReasoning,
                                  text: state.streamingText,
                                );
                              } else {
                                cardWidget = const _WaitingIndicator();
                              }
                            }
                          }
                          return Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 820),
                              child: SizedBox(
                                width: double.infinity,
                                child: SelectionArea(
                                  child: RepaintBoundary(child: cardWidget),
                                ),
                              ),
                            ),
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
                        width: 300,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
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
                                onChanged: (v) => setState(() => _searchQuery = v),
                              ),
                            ),
                            if (filtering)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: Text(
                                  '${visibleCards.length}',
                                  style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                                ),
                              ),
                            if (_searchQuery.isNotEmpty)
                              InkWell(
                                borderRadius: RuyiRadius.radiusSm,
                                onTap: () => setState(() {
                                  _searchCtrl.clear();
                                  _searchQuery = '';
                                }),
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
                              borderRadius: RuyiRadius.radiusSm,
                              onTap: () => widget.onCloseSearch?.call(),
                              child: Padding(
                                padding: const EdgeInsets.all(2),
                                child: Text(
                                  'Esc',
                                  style: RuyiTextStyles.caption.copyWith(
                                    color: palette.textMuted,
                                    fontSize: 10,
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
              if (hasDiffSummary || showJump)
                Positioned(
                  right: 20,
                  bottom: 10,
                  left: hasDiffSummary && _diffSummaryExpanded ? 20 : null,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: AnimatedContainer(
                      duration: RuyiMotion.effective(context, RuyiMotion.micro),
                      // AnimatedContainer tweens constraints, and BoxConstraintsTween
                      // cannot interpolate between finite and unbounded constraints.
                      constraints: const BoxConstraints(maxWidth: 540),
                      decoration: BoxDecoration(
                        color: palette.bgCanvas,
                        borderRadius: BorderRadius.circular(
                          _diffSummaryExpanded ? 12 : 20,
                        ),
                        border: Border.all(color: palette.borderHairline),
                        boxShadow: context.tokens.elevationHigh,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: _diffSummaryExpanded
                            ? CrossAxisAlignment.stretch
                            : CrossAxisAlignment.end,
                        children: [
                          Row(
                            mainAxisSize: _diffSummaryExpanded
                                ? MainAxisSize.max
                                : MainAxisSize.min,
                            children: [
                              if (hasDiffSummary)
                                Flexible(
                                  fit: _diffSummaryExpanded
                                      ? FlexFit.tight
                                      : FlexFit.loose,
                                  child: InkWell(
                                    onTap: () => setState(
                                      () => _diffSummaryExpanded =
                                          !_diffSummaryExpanded,
                                    ),
                                    borderRadius: BorderRadius.circular(
                                      _diffSummaryExpanded ? 0 : 20,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 11,
                                        vertical: 5,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          HugeIcon(
                                            icon: RuyiIcons.fileDiff,
                                            size: 13,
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
                                            size: 12,
                                            color: palette.textMuted,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              if (hasDiffSummary) ...[
                                Padding(
                                  padding: const EdgeInsets.only(right: 5),
                                  child: InkWell(
                                    onTap: widget.onOpenDiffTab,
                                    borderRadius: RuyiRadius.radiusSm,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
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
                                            size: 11.5,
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
                                ),
                              ],
                              if (hasDiffSummary && showJump)
                                Container(
                                  width: 1,
                                  height: 15,
                                  color: palette.borderHairline,
                                ),
                              if (showJump)
                                InkWell(
                                  onTap: _scrollToBottom,
                                  borderRadius: BorderRadius.circular(20),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        HugeIcon(
                                          icon: RuyiIcons.arrowDown,
                                          size: 13,
                                          color: palette.textSecondary,
                                        ),
                                        if (!hasDiffSummary) ...[
                                          const SizedBox(width: 4),
                                          Text(
                                            l10n.jumpToLatest,
                                            style: RuyiTextStyles.caption.copyWith(
                                              color: palette.textPrimary,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          if (hasDiffSummary && _diffSummaryExpanded) ...[
                            Divider(
                              height: 1,
                              color: palette.borderHairline.withValues(alpha: 0.7),
                            ),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 190),
                              child: ListView(
                                shrinkWrap: true,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 4,
                                ),
                                children: [
                                  for (final sec in sections)
                                    InkWell(
                                      borderRadius: RuyiRadius.radiusSm,
                                      onTap: widget.onOpenDiffTab,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 5,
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
                                              style: RuyiTextStyles.mono.copyWith(
                                                fontSize: 11.5,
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
                                                overflow: TextOverflow.ellipsis,
                                                style: RuyiTextStyles.caption.copyWith(
                                                  color: palette.textMuted,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              '+${sec.addedCount}',
                                              style: RuyiTextStyles.mono.copyWith(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: palette.diffAddedText,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              '-${sec.removedCount}',
                                              style: RuyiTextStyles.mono.copyWith(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: palette.diffRemovedText,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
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
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      );
    },
    );
  }
}

class _CardItem extends StatefulWidget {
  const _CardItem({
    super.key,
    required this.card,
    this.hideAssistantFooter = false,
  });

  final TimelineCard card;
  final bool hideAssistantFooter;

  @override
  State<_CardItem> createState() => _CardItemState();
}

class _CardItemState extends State<_CardItem> {
  late bool _expanded;
  bool _hovered = false;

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
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (card.attachmentBlobs != null && card.attachmentBlobs!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _AttachmentThumbnails(blobs: card.attachmentBlobs!),
                    ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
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
                        _MiniAction(
                          icon: RuyiIcons.copy,
                          label: l10n.copy,
                          onTap: () => _copyWithToast(context, card.rawPrompt ?? card.body),
                        ),
                        const SizedBox(width: 4),
                        if (card.seq > 0)
                          _MiniAction(
                            icon: RuyiIcons.gitBranch,
                            label: tr(context, en: 'Fork here', zh: '从此分叉'),
                            onTap: () => context
                                .read<WorkbenchBloc>()
                                .add(WorkbenchForkAtSeq(card.seq - 1)),
                          ),
                        const SizedBox(width: 4),
                        _MiniAction(
                          icon: RuyiIcons.undo,
                          label: tr(context, en: 'Retry', zh: '重试'),
                          onTap: () => context.read<WorkbenchBloc>().add(
                                WorkbenchRetryPrompt(card.rawPrompt ?? card.body),
                              ),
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
    if (card.kind == TimelineCardKind.system) {
      final rawLabel = card.body.isNotEmpty ? card.body : card.title;
      final String label;
      final turnMatch = RegExp(r'^Turn (\d+) started$').firstMatch(rawLabel);
      if (turnMatch != null) {
        label = tr(
          context,
          en: 'Turn ${turnMatch.group(1)} started',
          zh: '第 ${turnMatch.group(1)} 轮开始',
        );
      } else if (rawLabel == 'context compacted') {
        label = tr(context, en: 'Context compacted', zh: '上下文已压缩');
      } else if (rawLabel.startsWith('context compacted (')) {
        final strategy = rawLabel.substring('context compacted ('.length, rawLabel.length - 1);
        label = tr(
          context,
          en: 'Context compacted ($strategy)',
          zh: '上下文已压缩（$strategy）',
        );
      } else if (rawLabel == 'completed') {
        label = tr(context, en: 'Completed', zh: '已完成');
      } else if (rawLabel == 'interrupted' || rawLabel == 'cancelled') {
        label = tr(context, en: 'Interrupted', zh: '已中断');
      } else {
        label = rawLabel;
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Expanded(child: Divider(height: 1, color: palette.borderHairline)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      color: palette.textMuted,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (card.meta != null && card.meta!.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: palette.bgSubtle,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: palette.borderHairline),
                      ),
                      child: Text(
                        card.meta!,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontFamily: 'Menlo',
                          color: palette.textMuted,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(child: Divider(height: 1, color: palette.borderHairline)),
          ],
        ),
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
              borderRadius: BorderRadius.circular(8),
              child: InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                borderRadius: BorderRadius.circular(8),
                hoverColor: palette.bgHover,
                child: Container(
                  width: isCompact ? null : double.infinity,
                  padding: EdgeInsets.symmetric(
                    horizontal: isCompact ? 6 : 10,
                    vertical: isCompact ? 3 : 6,
                  ),
                  decoration: isCompact
                      ? null
                      : BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isErrorResult
                                ? palette.errorBorder.withValues(alpha: 0.7)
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
                            size: 13.5,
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
                            size: 13.5,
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
                            style: TextStyle(
                              fontSize: 12,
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
                          style: TextStyle(
                            fontSize: 12,
                            fontFamily: 'Menlo',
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
                            style: TextStyle(
                              fontSize: 10.5,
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
                              style: TextStyle(
                                fontSize: 11.5,
                                fontFamily: 'Menlo',
                                color: palette.textMuted,
                              ),
                            ),
                          ),
                        ] else
                          const Spacer(),
                      ],
                      const SizedBox(width: 6),
                      HugeIcon(
                        icon: _expanded
                            ? RuyiIcons.chevronDown
                            : RuyiIcons.chevronRight,
                        size: 14,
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
              child: (_expanded && (card.body.isNotEmpty || hasMergedSections))
                  ? Container(
                width: double.infinity,
                margin: const EdgeInsets.only(left: 10, top: 4, bottom: 2),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isErrorResult ? palette.errorBg : palette.bgCode,
                  border: Border.all(
                    color: isErrorResult
                        ? palette.errorBorder.withValues(alpha: 0.7)
                        : palette.borderHairline,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: hasMergedSections
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr(context, en: 'ARGS', zh: '参数'),
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                              color: palette.textMuted,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            card.toolArgs!,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.4,
                              fontFamily: 'Menlo',
                              color: palette.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Text(
                                isErrorResult
                                    ? tr(context, en: 'ERROR', zh: '错误')
                                    : tr(context, en: 'OUTPUT', zh: '输出'),
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.5,
                                  color: isErrorResult
                                      ? palette.error
                                      : palette.textMuted,
                                ),
                              ),
                              const Spacer(),
                              IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 20,
                                  minHeight: 20,
                                ),
                                tooltip: l10n.copy,
                                icon: HugeIcon(
                                  icon: RuyiIcons.copy,
                                  size: 12.5,
                                  color: palette.textMuted,
                                ),
                                onPressed: () => _copyWithToast(context, card.toolOutput!),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            card.toolOutput!,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.45,
                              fontFamily: 'Menlo',
                              color: isErrorResult
                                  ? palette.error
                                  : palette.textPrimary,
                            ),
                          ),
                        ],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              card.body,
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.45,
                                fontFamily: 'Menlo',
                                color: isErrorResult
                                    ? palette.error
                                    : palette.textSecondary,
                              ),
                            ),
                          ),
                          IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                            tooltip: l10n.copy,
                            icon: HugeIcon(
                              icon: RuyiIcons.copy,
                              size: 13,
                              color: palette.textMuted,
                            ),
                            onPressed: () => _copyWithToast(context, card.body),
                          ),
                        ],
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
      return Padding(
        padding: const EdgeInsets.only(left: 16, bottom: 4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: palette.bgSidebar.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(7),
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
                size: 13.5,
                color: statusColor,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  card.body,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontFamily: 'Menlo',
                    color: palette.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (card.kind == TimelineCardKind.approval || card.kind == TimelineCardKind.error) {
      final isError = card.kind == TimelineCardKind.error;
      final isCancelled = _isCancelledAttempt(card);
      final accentColor = isCancelled
          ? palette.textSecondary
          : isError
              ? palette.error
              : palette.warning;
      final bgColor = isCancelled
          ? palette.bgSidebar
          : isError
              ? palette.errorBg
              : palette.warningBg;
      final borderColor = isCancelled
          ? palette.borderHairline
          : isError
              ? palette.errorBorder.withValues(alpha: 0.7)
              : palette.warningBorder.withValues(alpha: 0.5);
      return Container(
        width: double.infinity,
        margin: EdgeInsets.only(
          left: isError ? 0 : 16,
          bottom: isError ? 10 : 4,
        ),
        decoration: BoxDecoration(
          color: bgColor,
          border: Border.all(color: borderColor),
          borderRadius: BorderRadius.circular(8),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
                      Row(
                        children: [
                          HugeIcon(
                            icon: isCancelled
                                ? RuyiIcons.cancelled
                                : isError
                                    ? RuyiIcons.error
                                    : RuyiIcons.shield,
                            size: 14,
                            color: accentColor,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              isCancelled
                                  ? tr(context, en: 'Request canceled', zh: '已取消请求')
                                  : card.title == 'assistant/attempt'
                                      ? l10n.requestFailed
                                      : card.title == 'approval/asked'
                                          ? l10n.approvalRequested
                                          : card.title,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: accentColor,
                              ),
                            ),
                          ),
                          if (!isCancelled && card.errorCode != null && card.errorCode!.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: palette.bgCanvas,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: borderColor),
                              ),
                              child: Text(
                                card.errorCode!,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontFamily: 'Menlo',
                                  color: accentColor,
                                ),
                              ),
                            ),
                          ],
                          if (card.body.isNotEmpty)
                            InkWell(
                              onTap: () => _copyWithToast(context, card.body),
                              borderRadius: BorderRadius.circular(4),
                              child: Padding(
                                padding: const EdgeInsets.all(2),
                                child: HugeIcon(
                                  icon: RuyiIcons.copy,
                                  size: 12.5,
                                  color: accentColor.withValues(alpha: 0.75),
                                ),
                              ),
                            ),
                        ],
                      ),
                      if (card.body.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          card.body,
                          maxLines: isError ? null : 3,
                          overflow: isError ? null : TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.4,
                            fontFamily: 'Menlo',
                            color: palette.textPrimary,
                          ),
                        ),
                      ],
                      if (isError && (card.rawPrompt ?? '').trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        _MiniAction(
                          icon: RuyiIcons.undo,
                          label: tr(context, en: 'Retry last prompt', zh: '重试上一条提示词'),
                          onTap: () => context.read<WorkbenchBloc>().add(
                                WorkbenchRetryPrompt(card.rawPrompt!),
                              ),
                        ),
                      ],
          ],
        ),
      );
    }

    if (card.kind == TimelineCardKind.plan) {
      final lines = card.body
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList(growable: false);
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: palette.bgSidebar,
            borderRadius: BorderRadius.circular(8),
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
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                ],
              ),
              if (lines.isNotEmpty) const SizedBox(height: 6),
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: HugeIcon(
                          icon: RuyiIcons.dotOutline,
                          size: 11,
                          color: palette.textMuted,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          line.replaceFirst(RegExp(r'^[-*]\s+'), ''),
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    }

    if (card.kind == TimelineCardKind.audit) {
      final status = card.toolStatus;
      final isErr = status == 'error';
      final isOk = status == 'ok';
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      HugeIcon(
                        icon: RuyiIcons.verified,
                        size: 12.5,
                        color: isErr
                            ? palette.error
                            : isOk
                                ? palette.success
                                : palette.textMuted,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          card.meta != null && card.meta!.isNotEmpty
                              ? '${card.title} · ${card.meta}'
                              : card.title,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'Menlo',
                            color: isErr ? palette.error : palette.textMuted,
                          ),
                        ),
                      ),
                      HugeIcon(
                        icon: _expanded
                            ? RuyiIcons.chevronDown
                            : RuyiIcons.chevronRight,
                        size: 13,
                        color: palette.textMuted,
                      ),
                    ],
                  ),
                  if (_expanded && card.body.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3, left: 17),
                      child: Text(
                        card.body,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.4,
                          fontFamily: 'Menlo',
                          color: palette.textSecondary,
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
        child: FormattedMarkdownBody(body: card.body, parseFences: true),
      );
    }
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FormattedMarkdownBody(body: card.body, parseFences: true),
            const SizedBox(height: 4),
            AnimatedOpacity(
              duration: RuyiMotion.effective(context, RuyiMotion.instant),
              opacity: _hovered ? 1.0 : 0.0,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _MiniAction(
                    icon: RuyiIcons.copy,
                    label: l10n.copy,
                    onTap: () => _copyWithToast(context, card.body),
                  ),
                  if ((card.rawPrompt ?? '').trim().isNotEmpty) ...[
                    const SizedBox(width: 6),
                    _MiniAction(
                      icon: RuyiIcons.undo,
                      label: tr(context, en: 'Retry', zh: '重试'),
                      onTap: () => context
                          .read<WorkbenchBloc>()
                          .add(WorkbenchRetryPrompt(card.rawPrompt!)),
                    ),
                  ],
                  if (card.endSeq != null && card.endSeq! >= 0) ...[
                    const SizedBox(width: 6),
                    _MiniAction(
                      icon: RuyiIcons.gitBranch,
                      label: tr(context, en: 'Fork here', zh: '从此分叉'),
                      onTap: () => context
                          .read<WorkbenchBloc>()
                          .add(WorkbenchForkAtSeq(card.endSeq!)),
                    ),
                  ],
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
          constraints: const BoxConstraints(maxWidth: 560),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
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
      padding: const EdgeInsets.only(bottom: 14),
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
            style: TextStyle(fontSize: 12, color: palette.textSecondary),
          ),
        ],
      ),
    );
  }
}
class _StreamingCard extends StatelessWidget {
  const _StreamingCard({
    required this.reasoning,
    required this.text,
  });

  final String reasoning;
  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (reasoning.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: palette.bgCode,
                border: Border.all(color: palette.borderHairline),
                borderRadius: BorderRadius.circular(8),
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
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    reasoning,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      fontFamily: 'Menlo',
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          if (text.isNotEmpty) FormattedMarkdownBody(body: text, parseFences: true),
        ],
      ),
    );
  }
}

class FormattedMarkdownBody extends StatelessWidget {
  const FormattedMarkdownBody({super.key, required this.body, required this.parseFences});

  final String body;
  final bool parseFences;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final segments = parseFences
        ? _splitCodeFences(body)
        : [(isCode: false, lang: '', text: body)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final seg in segments)
          if (seg.isCode)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(
                color: palette.bgCode,
                border: Border.all(color: palette.borderHairline),
                borderRadius: BorderRadius.circular(10),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: palette.bgSubtle.withValues(alpha: 0.55),
                      border: Border(
                        bottom: BorderSide(color: palette.borderHairline),
                      ),
                    ),
                    child: Row(
                      children: [
                        Text(
                          seg.lang.isEmpty ? 'code' : seg.lang,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            fontFamily: 'Menlo',
                            color: palette.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        _CopyCodeButton(text: seg.text, label: l10n.copy),
                      ],
                    ),
                  ),
                  if (seg.lang.toLowerCase() == 'mermaid')
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
                      child: MermaidPreview(source: seg.text),
                    ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.all(12),
                    child: Text.rich(
                      highlightCode(
                        seg.text,
                        palette: palette,
                        baseStyle: TextStyle(
                          fontSize: 12,
                          height: 1.55,
                          fontFamily: 'Menlo',
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (seg.text.trim().isNotEmpty)
            _MarkdownProse(text: seg.text),
      ],
    );
  }

  static List<({bool isCode, String lang, String text})> _splitCodeFences(String raw) {
    final lines = raw.split('\n');
    final out = <({bool isCode, String lang, String text})>[];
    final buf = StringBuffer();
    var inCode = false;
    var lang = '';

    void flushText() {
      if (buf.isEmpty) return;
      out.add((isCode: false, lang: '', text: buf.toString().trimRight()));
      buf.clear();
    }

    void flushCode() {
      out.add((isCode: true, lang: lang, text: buf.toString().trimRight()));
      buf.clear();
    }

    for (final line in lines) {
      final trimmed = line.trimLeft();
      if (trimmed.startsWith('```')) {
        if (!inCode) {
          flushText();
          inCode = true;
          lang = trimmed.substring(3).trim();
        } else {
          flushCode();
          inCode = false;
          lang = '';
        }
        continue;
      }
      if (buf.isNotEmpty) buf.write('\n');
      buf.write(line);
    }
    if (inCode) {
      flushCode();
    } else {
      flushText();
    }
    return out;
  }
}

class _MarkdownProse extends StatelessWidget {
  const _MarkdownProse({required this.text});

  final String text;

  static final RegExp _orderedListRe = RegExp(r'^(\s*)(\d+)\.\s+(.*)$');
  static final RegExp _taskListRe = RegExp(r'^(\s*)[-*+]\s+\[([ xX])\]\s+(.*)$');
  static final RegExp _bulletListRe = RegExp(r'^(\s*)[-*+]\s+(.*)$');
  static final RegExp _hrRe = RegExp(r'^\s*([-*_])\1{2,}\s*$');
  static final RegExp _inlineRe = RegExp(
    r'(\[[^\]]+\]\([^)\s]+\)|\*\*[^*]+\*\*|~~[^~]+~~|`[^`]+`|\*[^*]+\*)',
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final lines = text.split('\n');
    final widgets = <Widget>[];
    var i = 0;
    while (i < lines.length) {
      final line = lines[i].trimRight();
      // Detect simple GFM pipe tables.
      if (line.contains('|') &&
          i + 1 < lines.length &&
          lines[i + 1].contains('|') &&
          lines[i + 1].contains('---')) {
        final tableLines = <String>[line];
        i += 2; // skip separator row
        while (i < lines.length && lines[i].contains('|')) {
          tableLines.add(lines[i].trimRight());
          i++;
        }
        widgets.add(_buildTable(palette, tableLines));
        continue;
      }
      widgets.add(_buildLine(palette, line));
      i++;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: widgets,
    );
  }

  Widget _buildTable(RuyiPalette palette, List<String> rows) {
    List<String> splitRow(String raw) {
      var trimmed = raw.trim();
      if (trimmed.startsWith('|')) trimmed = trimmed.substring(1);
      if (trimmed.endsWith('|')) {
        trimmed = trimmed.substring(0, trimmed.length - 1);
      }
      return trimmed.split('|').map((c) => c.trim()).toList(growable: false);
    }

    final header = splitRow(rows.first);
    final bodyRows = rows.skip(1).map(splitRow).toList(growable: false);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: palette.borderHairline),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 34,
          dataRowMinHeight: 30,
          dataRowMaxHeight: 52,
          horizontalMargin: 12,
          columnSpacing: 18,
          headingRowColor: WidgetStatePropertyAll(palette.bgSidebar),
          columns: [
            for (final h in header)
              DataColumn(
                label: Text(
                  h,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
              ),
          ],
          rows: [
            for (final r in bodyRows)
              DataRow(
                cells: [
                  for (var c = 0; c < header.length; c++)
                    DataCell(
                      _richLine(
                        palette,
                        c < r.length ? r[c] : '',
                        TextStyle(fontSize: 12, color: palette.textPrimary),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLine(RuyiPalette palette, String line) {
    final trimmed = line.trimRight();
    if (trimmed.trim().isEmpty) {
      return const SizedBox(height: 6);
    }
    if (_hrRe.hasMatch(trimmed)) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Divider(height: 1, color: palette.borderHairline),
      );
    }
    if (trimmed.startsWith('### ')) {
      return Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: _richLine(
          palette,
          trimmed.substring(4),
          TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            height: 1.4,
            color: palette.textPrimary,
          ),
        ),
      );
    }
    if (trimmed.startsWith('## ')) {
      return Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 3),
        child: _richLine(
          palette,
          trimmed.substring(3),
          TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            height: 1.35,
            color: palette.textPrimary,
          ),
        ),
      );
    }
    if (trimmed.startsWith('# ')) {
      return Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 4),
        child: _richLine(
          palette,
          trimmed.substring(2),
          TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            height: 1.3,
            color: palette.textPrimary,
          ),
        ),
      );
    }
    if (trimmed.startsWith('> ')) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.only(left: 10, top: 2, bottom: 2),
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: palette.borderStrong, width: 3)),
        ),
        child: _richLine(
          palette,
          trimmed.substring(2),
          TextStyle(
            fontSize: 13,
            height: 1.5,
            color: palette.textSecondary,
          ),
        ),
      );
    }
    final task = _taskListRe.firstMatch(trimmed);
    if (task != null) {
      final indent = (task.group(1)?.length ?? 0) * 6.0;
      final checked = (task.group(2) ?? '').toLowerCase() == 'x';
      return Padding(
        padding: EdgeInsets.only(left: 6 + indent, top: 1.5, bottom: 1.5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 3, right: 6),
              child: HugeIcon(
                icon: checked
                    ? RuyiIcons.checkSquare
                    : RuyiIcons.square,
                size: 14.5,
                color: checked ? palette.success : palette.textMuted,
              ),
            ),
            Expanded(
              child: _richLine(
                palette,
                task.group(3) ?? '',
                TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: checked ? palette.textMuted : palette.textPrimary,
                  decoration: checked ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
          ],
        ),
      );
    }
    final bullet = _bulletListRe.firstMatch(trimmed);
    if (bullet != null) {
      final indent = (bullet.group(1)?.length ?? 0) * 6.0;
      return Padding(
        padding: EdgeInsets.only(left: 6 + indent, top: 1.5, bottom: 1.5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '• ',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: palette.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
            Expanded(
              child: _richLine(
                palette,
                bullet.group(2) ?? '',
                TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
        ),
      );
    }
    final ordered = _orderedListRe.firstMatch(trimmed);
    if (ordered != null) {
      final indent = (ordered.group(1)?.length ?? 0) * 6.0;
      return Padding(
        padding: EdgeInsets.only(left: 6 + indent, top: 1.5, bottom: 1.5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${ordered.group(2)}. ',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: palette.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            Expanded(
              child: _richLine(
                palette,
                ordered.group(3) ?? '',
                TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: _richLine(
        palette,
        trimmed,
        TextStyle(
          fontSize: 13.5,
          height: 1.55,
          color: palette.textPrimary,
        ),
      ),
    );
  }

  Widget _richLine(RuyiPalette palette, String raw, TextStyle base) {
    if (!raw.contains('`') &&
        !raw.contains('*') &&
        !raw.contains('~') &&
        !raw.contains('[')) {
      return Text(raw, style: base);
    }
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final m in _inlineRe.allMatches(raw)) {
      if (m.start > cursor) {
        spans.add(TextSpan(text: raw.substring(cursor, m.start)));
      }
      final tok = m.group(0)!;
      if (tok.startsWith('[')) {
        final closeBracket = tok.indexOf('](');
        if (closeBracket > 1 && tok.endsWith(')')) {
          final label = tok.substring(1, closeBracket);
          final url = tok.substring(closeBracket + 2, tok.length - 1);
          spans.add(WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: InkWell(
              onTap: () => MacosBridge.openUrl(url),
              child: Text(
                label,
                style: base.copyWith(
                  color: palette.blue,
                  decoration: TextDecoration.underline,
                  decorationColor: palette.blue.withValues(alpha: 0.6),
                ),
              ),
            ),
          ));
        } else {
          spans.add(TextSpan(text: tok));
        }
      } else if (tok.startsWith('**') && tok.endsWith('**') && tok.length > 4) {
        spans.add(TextSpan(
          text: tok.substring(2, tok.length - 2),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ));
      } else if (tok.startsWith('~~') && tok.endsWith('~~') && tok.length > 4) {
        spans.add(TextSpan(
          text: tok.substring(2, tok.length - 2),
          style: const TextStyle(decoration: TextDecoration.lineThrough),
        ));
      } else if (tok.startsWith('`') && tok.endsWith('`') && tok.length > 2) {
        spans.add(TextSpan(
          text: tok.substring(1, tok.length - 1),
          style: TextStyle(
            fontFamily: 'Menlo',
            fontSize: 12,
            backgroundColor: palette.bgSubtle,
            color: palette.textPrimary,
          ),
        ));
      } else if (tok.startsWith('*') && tok.endsWith('*') && tok.length > 2) {
        spans.add(TextSpan(
          text: tok.substring(1, tok.length - 1),
          style: const TextStyle(fontStyle: FontStyle.italic),
        ));
      } else {
        spans.add(TextSpan(text: tok));
      }
      cursor = m.end;
    }
    if (cursor < raw.length) {
      spans.add(TextSpan(text: raw.substring(cursor)));
    }
    return Text.rich(TextSpan(style: base, children: spans));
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

class _MiniAction extends StatelessWidget {
  const _MiniAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final List<List<dynamic>> icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        hoverColor: palette.bgHover,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              HugeIcon(icon: icon, size: 12, color: palette.textMuted),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(fontSize: 11, color: palette.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


class _CopyCodeButton extends StatefulWidget {
  const _CopyCodeButton({required this.text, required this.label});

  final String text;
  final String label;

  @override
  State<_CopyCodeButton> createState() => _CopyCodeButtonState();
}

class _CopyCodeButtonState extends State<_CopyCodeButton> {
  bool _copied = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _copy() {
    Clipboard.setData(ClipboardData(text: widget.text));
    setState(() => _copied = true);
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(5),
      child: InkWell(
        onTap: _copy,
        borderRadius: BorderRadius.circular(5),
        hoverColor: palette.bgHover,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              HugeIcon(
                icon: _copied
                    ? RuyiIcons.check
                    : RuyiIcons.copy,
                size: 12,
                color: _copied ? palette.success : palette.textSecondary,
              ),
              const SizedBox(width: 4),
              Text(
                _copied ? tr(context, en: 'Copied', zh: '已复制') : widget.label,
                style: TextStyle(
                  fontSize: 11,
                  color: _copied ? palette.success : palette.textSecondary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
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
            borderRadius: BorderRadius.circular(5),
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
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              fontFamily: 'Menlo',
              color: palette.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(fontSize: 11, color: palette.textMuted),
        ),
      ],
    );
  }
}

List<List<TimelineCard>> _groupTimelineCards(List<TimelineCard> cards) {
  final result = <List<TimelineCard>>[];
  for (final card in cards) {
    final isGroupable =
        card.kind == TimelineCardKind.tool || card.kind == TimelineCardKind.reasoning;
    if (isGroupable &&
        result.isNotEmpty &&
        (result.last.last.kind == TimelineCardKind.tool ||
            result.last.last.kind == TimelineCardKind.reasoning)) {
      result.last.add(card);
    } else {
      result.add([card]);
    }
  }
  return result;
}

class _ToolGroupCard extends StatefulWidget {
  const _ToolGroupCard({super.key, required this.cards});

  final List<TimelineCard> cards;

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
    final count = widget.cards.length;
    final running = widget.cards.where((c) => c.toolStatus == 'running').toList(growable: false);
    final errors = widget.cards.where((c) => c.toolStatus == 'error').toList(growable: false);
    final hasRunning = running.isNotEmpty;
    final hasError = errors.isNotEmpty;
    final active = hasRunning ? running.last : (hasError ? errors.last : widget.cards.last);
    final totalMs = widget.cards.fold<int>(0, (sum, c) => sum + (c.durationMs ?? 0));
    final doneCount = count - running.length;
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
        en: 'Executed $count steps · ${errors.length} failed',
        zh: '执行工具 $count 次 · ${errors.length} 次失败',
      );
    } else {
      final suffix = totalMs > 0 ? ' · ${(totalMs / 1000).toStringAsFixed(1)}s' : '';
      headerText = tr(
        context,
        en: 'Executed $count steps$suffix',
        zh: '执行工具 $count 次$suffix',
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
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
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
                      padding: const EdgeInsets.only(right: 5),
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
                      style: TextStyle(
                        fontSize: 12.5,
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
              margin: const EdgeInsets.only(left: 10, top: 4),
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
            borderRadius: BorderRadius.circular(8),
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
