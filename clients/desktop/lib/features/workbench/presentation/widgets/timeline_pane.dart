import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../domain/entities/workbench_entities.dart';
import '../../domain/usecases/diff_parser.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';

class TimelinePane extends StatefulWidget {
  const TimelinePane({
    super.key,
    required this.scrollController,
    this.onOpenDiffTab,
  });

  final ScrollController scrollController;
  final VoidCallback? onOpenDiffTab;

  @override
  State<TimelinePane> createState() => _TimelinePaneState();
}

class _TimelinePaneState extends State<TimelinePane> {
  static const _diffParser = UnifiedDiffParser();
  bool _pinnedToBottom = true;

  @override
  void initState() {
    super.initState();
    widget.scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    widget.scrollController.removeListener(_onScroll);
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

  void _scrollToBottom() {
    if (!widget.scrollController.hasClients) return;
    widget.scrollController.animateTo(
      widget.scrollController.position.maxScrollExtent,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<WorkbenchBloc, WorkbenchState>(
      listenWhen: (p, n) => p.cards.length != n.cards.length,
      listener: (context, state) {
        if (_pinnedToBottom && state.cards.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
        }
      },
      buildWhen: (p, n) =>
          p.connected != n.connected ||
          p.activeSessionId != n.activeSessionId ||
          p.cards != n.cards ||
          p.activeDiff != n.activeDiff,
      builder: (context, state) {
        if (state.activeSessionId == null) {
          final workspaceRoot = context.select((HostBloc b) => b.state.workspaceRoot);
          return Container(
            color: RuyiColors.bgCanvas,
            child: Center(
              child: Container(
                constraints: const BoxConstraints(maxWidth: 420),
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: RuyiColors.bgSidebar,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: RuyiColors.borderHairline),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: RuyiColors.accentSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.auto_awesome,
                        color: RuyiColors.accent,
                        size: 22,
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Select or create a session to begin',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: RuyiColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      workspaceRoot,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontFamily: 'Menlo',
                        color: RuyiColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: state.connected
                          ? () => context.read<WorkbenchBloc>().add(
                                WorkbenchCreateSessionRequested(
                                  workspaceRoot: workspaceRoot,
                                ),
                              )
                          : null,
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Create Session'),
                    ),
                  ],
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
        final hasDiffSummary = diff != null && diff.paths.isNotEmpty;
        final showJump = !_pinnedToBottom && state.cards.isNotEmpty;

        return Container(
          color: RuyiColors.bgCanvas,
          child: Stack(
            children: [
              SelectionArea(
                child: ListView.builder(
                  controller: widget.scrollController,
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 52),
                  itemCount: state.cards.length,
                  itemBuilder: (context, index) {
                    final card = state.cards[index];
                    return Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 820),
                        child: _CardItem(key: ValueKey(card.seq), card: card),
                      ),
                    );
                  },
                ),
              ),
              if (hasDiffSummary || showJump)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 10,
                  child: Center(
                    child: Container(
                      decoration: BoxDecoration(
                        color: RuyiColors.bgCanvas,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: RuyiColors.borderHairline),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x12000000),
                            blurRadius: 10,
                            offset: Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (hasDiffSummary)
                            InkWell(
                              onTap: widget.onOpenDiffTab,
                              borderRadius: BorderRadius.circular(20),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.difference_outlined,
                                      size: 13,
                                      color: RuyiColors.textSecondary,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '${diff.paths.length} ${diff.paths.length == 1 ? 'file' : 'files'} changed',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: RuyiColors.textPrimary,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    if (totalAdded > 0 || totalRemoved > 0) ...[
                                      const SizedBox(width: 6),
                                      Text(
                                        '+$totalAdded',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: RuyiColors.diffAddedText,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        '-$totalRemoved',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: RuyiColors.diffRemovedText,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          if (hasDiffSummary && showJump)
                            Container(
                              width: 1,
                              height: 16,
                              color: RuyiColors.borderHairline,
                            ),
                          if (showJump)
                            InkWell(
                              onTap: _scrollToBottom,
                              borderRadius: BorderRadius.circular(20),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.arrow_downward,
                                      size: 13,
                                      color: RuyiColors.textSecondary,
                                    ),
                                    if (!hasDiffSummary) ...[
                                      const SizedBox(width: 4),
                                      const Text(
                                        'Jump to latest',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: RuyiColors.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _CardItem extends StatefulWidget {
  const _CardItem({super.key, required this.card});

  final TimelineCard card;

  @override
  State<_CardItem> createState() => _CardItemState();
}

class _CardItemState extends State<_CardItem> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.card.kind != TimelineCardKind.reasoning &&
        widget.card.kind != TimelineCardKind.tool;
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;

    // 1. User message: right-aligned soft pill bubble (Qoder style).
    if (card.kind == TimelineCardKind.user) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: RuyiColors.bgUserBubble,
                borderRadius: BorderRadius.circular(12),
              ),
              child: _FormattedBody(
                body: card.body,
                parseFences: true,
              ),
            ),
          ),
        ),
      );
    }

    // 2. System marker: subtle compact line.
    if (card.kind == TimelineCardKind.system) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                color: RuyiColors.borderStrong,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${card.title}${card.body.isNotEmpty ? ' · ${card.body}' : ''}',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: RuyiColors.textMuted,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // 3. Collapsible reasoning & tool disclosure rows (Qoder style).
    if (card.kind == TimelineCardKind.reasoning || card.kind == TimelineCardKind.tool) {
      final isReasoning = card.kind == TimelineCardKind.reasoning;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _expanded ? Icons.expand_more : Icons.chevron_right,
                      size: 15,
                      color: RuyiColors.textMuted,
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      isReasoning
                          ? Icons.psychology_outlined
                          : Icons.terminal_outlined,
                      size: 14,
                      color: RuyiColors.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '#${card.seq} · ${card.title}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: RuyiColors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_expanded && card.body.isNotEmpty)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(left: 14, top: 4),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: RuyiColors.bgCode,
                  border: Border.all(color: RuyiColors.borderHairline),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        card.body,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.45,
                          fontFamily: 'Menlo',
                          color: RuyiColors.textSecondary,
                        ),
                      ),
                    ),
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                      tooltip: 'Copy',
                      icon: const Icon(
                        Icons.copy,
                        size: 13,
                        color: RuyiColors.textMuted,
                      ),
                      onPressed: () => Clipboard.setData(ClipboardData(text: card.body)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    }

    // 4. Approval or Error inline alert box.
    if (card.kind == TimelineCardKind.approval || card.kind == TimelineCardKind.error) {
      final isError = card.kind == TimelineCardKind.error;
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isError ? RuyiColors.errorBg : RuyiColors.warningBg,
          border: Border.all(
            color: isError ? RuyiColors.errorBorder : RuyiColors.warningBorder,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              isError ? Icons.error_outline : Icons.shield_outlined,
              size: 16,
              color: isError ? RuyiColors.error : RuyiColors.warning,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    card.title,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isError ? RuyiColors.error : RuyiColors.warning,
                    ),
                  ),
                  if (card.body.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      card.body,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: RuyiColors.textPrimary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }

    // 5. Assistant prose directly on white canvas (Qoder style).
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _FormattedBody(body: card.body, parseFences: true),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: InkWell(
              onTap: () => Clipboard.setData(ClipboardData(text: card.body)),
              borderRadius: BorderRadius.circular(4),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.copy, size: 12, color: RuyiColors.textMuted),
                    SizedBox(width: 4),
                    Text(
                      'Copy',
                      style: TextStyle(fontSize: 11, color: RuyiColors.textMuted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FormattedBody extends StatelessWidget {
  const _FormattedBody({required this.body, required this.parseFences});

  final String body;
  final bool parseFences;

  @override
  Widget build(BuildContext context) {
    if (!parseFences || !body.contains('```')) {
      return Text(
        body,
        style: const TextStyle(
          fontSize: 13.5,
          height: 1.55,
          color: RuyiColors.textPrimary,
        ),
      );
    }

    final segments = _splitCodeFences(body);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final seg in segments)
          if (seg.isCode)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(
                color: RuyiColors.bgCode,
                border: Border.all(color: RuyiColors.borderHairline),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: const BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: RuyiColors.borderHairline),
                      ),
                    ),
                    child: Row(
                      children: [
                        Text(
                          seg.lang.isEmpty ? 'code' : seg.lang,
                          style: const TextStyle(
                            fontSize: 11,
                            fontFamily: 'Menlo',
                            color: RuyiColors.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        InkWell(
                          onTap: () => Clipboard.setData(ClipboardData(text: seg.text)),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            child: Text(
                              'Copy',
                              style: TextStyle(
                                fontSize: 11,
                                color: RuyiColors.blue,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      seg.text,
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.45,
                        fontFamily: 'Menlo',
                        color: RuyiColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (seg.text.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                seg.text,
                style: const TextStyle(
                  fontSize: 13.5,
                  height: 1.55,
                  color: RuyiColors.textPrimary,
                ),
              ),
            ),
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
