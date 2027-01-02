part of 'timeline_pane.dart';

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

