part of 'timeline_pane.dart';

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
            context.l10n.thinking,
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
    context.l10n.copied,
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
      label: _copied ? context.l10n.interactionDockCardsCopied : widget.label,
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
      tooltip: context.l10n.tlTailsMoreActions,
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
                  context.l10n.retry,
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
                  context.l10n.tlTailsForkHere,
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

/// Incrementally maintains filtered, approval-collapsed, and tool-grouped
/// timeline views across live appends and tail edits on 50k+ card histories.
///
/// Uses [firstPossibleCardDiffIndex] to skip the immutable prefix in O(N/256)
/// pointer comparisons and replays only the affected tail through the exact
/// same per-card logic as a full rebuild.
class _TimelineDerivedCache {
  List<TimelineCard>? _source;
  bool _showAudit = false;
  bool _filtering = false;
  String _query = '';

  final List<TimelineCard> _visible = <TimelineCard>[];
  final List<int> _visibleSrcIdx = <int>[];
  final List<TimelineCard> _deduped = <TimelineCard>[];
  final List<int> _dedupedSrcIdx = <int>[];
  final Map<int, String> _approvalOutcomes = <int, String>{};
  final List<({int approvalSrcIdx, int toolSeq})> _outcomeLog =
      <({int approvalSrcIdx, int toolSeq})>[];
  final List<List<TimelineCard>> _grouped = <List<TimelineCard>>[];
  final List<int> _groupStartSrcIdx = <int>[];
  final Set<int> _runningToolSeqs = <int>{};
  int? _lastAssistantSeq;

  List<TimelineCard> get visibleCards => _visible;
  List<TimelineCard> get dedupedCards => _deduped;
  Map<int, String> get approvalOutcomeByToolSeq => _approvalOutcomes;
  int? get lastAssistantSeq => _lastAssistantSeq;
  List<List<TimelineCard>> get grouped => _grouped;
  bool get hasRunningTool => _runningToolSeqs.isNotEmpty;

  void _reset() {
    _visible.clear();
    _visibleSrcIdx.clear();
    _deduped.clear();
    _dedupedSrcIdx.clear();
    _approvalOutcomes.clear();
    _outcomeLog.clear();
    _grouped.clear();
    _groupStartSrcIdx.clear();
    _runningToolSeqs.clear();
    _lastAssistantSeq = null;
  }

  bool _matchesFilter(TimelineCard c) {
    if (!_showAudit &&
        (c.kind == TimelineCardKind.audit || _isSeriesDividerCard(c))) {
      return false;
    }
    if (_filtering &&
        !c.title.toLowerCase().contains(_query) &&
        !c.body.toLowerCase().contains(_query)) {
      return false;
    }
    return true;
  }

  void _processCard(TimelineCard card, int srcIdx) {
    if (!_matchesFilter(card)) return;
    _visible.add(card);
    _visibleSrcIdx.add(srcIdx);

    final isResolvedApproval = card.kind == TimelineCardKind.approval &&
        (card.toolStatus == 'ok' ||
            card.toolStatus == 'error' ||
            card.toolStatus == 'interrupted');
    if (isResolvedApproval) {
      TimelineCard? matchedTool;
      final lower = (_deduped.length - 4).clamp(0, _deduped.length);
      for (var i = _deduped.length - 1; i >= lower; i--) {
        final prev = _deduped[i];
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
        _approvalOutcomes[matchedTool.seq] = card.toolStatus!;
        _outcomeLog.add((approvalSrcIdx: srcIdx, toolSeq: matchedTool.seq));
        return;
      }
    }

    _deduped.add(card);
    _dedupedSrcIdx.add(srcIdx);
    if (card.kind == TimelineCardKind.assistant) {
      _lastAssistantSeq = card.seq;
    } else if (card.kind == TimelineCardKind.tool &&
        card.toolStatus == 'running') {
      _runningToolSeqs.add(card.seq);
    }

    final isGroupable = card.kind == TimelineCardKind.tool;
    if (isGroupable &&
        _grouped.isNotEmpty &&
        _grouped.last.last.kind == TimelineCardKind.tool) {
      _grouped.last.add(card);
    } else {
      _grouped.add(<TimelineCard>[card]);
      _groupStartSrcIdx.add(srcIdx);
    }
  }

  /// Rolls back all derived lists strictly before [minSrcIdx] (plus any
  /// dependent tool group boundary) and returns the exact source index to
  /// resume replaying from.
  int _rollbackTo(int minSrcIdx) {
    // Rewind to the start of any group overlapping minSrcIdx so adjacent
    // tool-group merging stays identical to a full pass.
    var resumeIdx = minSrcIdx;
    while (_groupStartSrcIdx.isNotEmpty &&
        _groupStartSrcIdx.last >= resumeIdx) {
      _grouped.removeLast();
      _groupStartSrcIdx.removeLast();
    }
    if (_grouped.isNotEmpty && _dedupedSrcIdx.isNotEmpty) {
      // Check whether the surviving last group contains any item >= resumeIdx.
      final lastGroupStart = _groupStartSrcIdx.last;
      if (_dedupedSrcIdx.last >= resumeIdx && lastGroupStart < resumeIdx) {
        resumeIdx = lastGroupStart;
        _grouped.removeLast();
        _groupStartSrcIdx.removeLast();
      }
    }

    while (_visibleSrcIdx.isNotEmpty && _visibleSrcIdx.last >= resumeIdx) {
      _visible.removeLast();
      _visibleSrcIdx.removeLast();
    }
    var needLastAssistant = false;
    while (_dedupedSrcIdx.isNotEmpty && _dedupedSrcIdx.last >= resumeIdx) {
      final removed = _deduped.removeLast();
      _dedupedSrcIdx.removeLast();
      if (removed.kind == TimelineCardKind.tool) {
        _runningToolSeqs.remove(removed.seq);
      }
      if (removed.seq == _lastAssistantSeq) {
        needLastAssistant = true;
      }
    }
    while (_outcomeLog.isNotEmpty &&
        _outcomeLog.last.approvalSrcIdx >= resumeIdx) {
      final entry = _outcomeLog.removeLast();
      _approvalOutcomes.remove(entry.toolSeq);
    }
    // If a popped approval overwrote an earlier outcome for the same toolSeq,
    // fall back to a full rebuild so approvalOutcomeByToolSeq stays exact.
    if (_approvalOutcomes.length < _outcomeLog.length) {
      return -1;
    }
    if (needLastAssistant) {
      _lastAssistantSeq = null;
      for (var i = _deduped.length - 1; i >= 0; i--) {
        if (_deduped[i].kind == TimelineCardKind.assistant) {
          _lastAssistantSeq = _deduped[i].seq;
          break;
        }
      }
    }
    return resumeIdx;
  }

  void update(
    List<TimelineCard> cards, {
    required bool showAudit,
    required bool filtering,
    required String query,
  }) {
    final prev = _source;
    if (identical(prev, cards) &&
        showAudit == _showAudit &&
        filtering == _filtering &&
        query == _query) {
      return;
    }
    final configChanged =
        prev == null ||
        showAudit != _showAudit ||
        filtering != _filtering ||
        query != _query;

    _showAudit = showAudit;
    _filtering = filtering;
    _query = query;

    if (configChanged) {
      _reset();
      for (var i = 0; i < cards.length; i++) {
        _processCard(cards[i], i);
      }
      _source = cards;
      return;
    }

    final firstDiff = firstPossibleCardDiffIndex(prev, cards);
    if (firstDiff == 0 || (prev.length - firstDiff) > 512) {
      _reset();
      for (var i = 0; i < cards.length; i++) {
        _processCard(cards[i], i);
      }
      _source = cards;
      return;
    }

    final startIdx = firstDiff == prev.length
        ? firstDiff
        : _rollbackTo(firstDiff);
    if (startIdx < 0) {
      _reset();
      for (var i = 0; i < cards.length; i++) {
        _processCard(cards[i], i);
      }
      _source = cards;
      return;
    }
    for (var i = startIdx; i < cards.length; i++) {
      _processCard(cards[i], i);
    }
    _source = cards;
  }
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
          ? context.l10n.tlTailsFailed((errors.length).toString())
          : '';
      headerText = context.l10n.tlTailsRunning((step).toString(), (count).toString(), (_label(active)).toString(), (failSuffix).toString());
    } else if (hasError) {
      headerText = context.l10n.tlTailsExecutedStepsFailed((count).toString(), (errors.length).toString(), (breakdownSuffix).toString());
    } else {
      final suffix = totalMs > 0 ? ' · ${(totalMs / 1000).toStringAsFixed(1)}s' : '';
      headerText = context.l10n.tlTailsExecutedSteps((count).toString(), (breakdownSuffix).toString(), (suffix).toString());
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
