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
      listenWhen: (p, n) =>
          p.cards.length != n.cards.length ||
          p.streamingText.length != n.streamingText.length ||
          p.streamingReasoning.length != n.streamingReasoning.length,
      listener: (context, state) {
        if (_pinnedToBottom &&
            (state.cards.isNotEmpty ||
                state.streamingText.isNotEmpty ||
                state.streamingReasoning.isNotEmpty)) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
        }
      },
      buildWhen: (p, n) =>
          p.connected != n.connected ||
          p.activeSessionId != n.activeSessionId ||
          p.cards != n.cards ||
          p.activeDiff != n.activeDiff ||
          p.turnRunning != n.turnRunning ||
          p.streamingText != n.streamingText ||
          p.streamingReasoning != n.streamingReasoning,
      builder: (context, state) {
        final palette = context.palette;
        final l10n = context.l10n;
        if (state.activeSessionId == null) {
          final workspaceRoot = context.select((HostBloc b) => b.state.workspaceRoot);
          return Container(
            color: palette.bgCanvas,
            child: Center(
              child: Container(
                constraints: const BoxConstraints(maxWidth: 420),
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: palette.bgSidebar,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: palette.borderHairline),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: palette.accentSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.auto_awesome,
                        color: palette.accent,
                        size: 22,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      l10n.selectOrCreateSession,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      workspaceRoot,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontFamily: 'Menlo',
                        color: palette.textSecondary,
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
                      label: Text(l10n.createSession),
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

        final hasStreaming =
            state.streamingText.isNotEmpty || state.streamingReasoning.isNotEmpty;
        final totalItems = state.cards.length + (hasStreaming ? 1 : 0);

        return Container(
          color: palette.bgCanvas,
          child: Stack(
            children: [
              SelectionArea(
                child: ListView.builder(
                  controller: widget.scrollController,
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 52),
                  itemCount: totalItems,
                  itemBuilder: (context, index) {
                    if (index == state.cards.length && hasStreaming) {
                      return Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 820),
                          child: _StreamingCard(
                            reasoning: state.streamingReasoning,
                            text: state.streamingText,
                          ),
                        ),
                      );
                    }
                    final card = state.cards[index];
                    return Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 820),
                        child: _CardItem(
                          key: ValueKey('${state.activeSessionId ?? ''}:${card.seq}:${card.kind.name}:$index'),
                          card: card,
                        ),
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
                        color: palette.bgCanvas,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: palette.borderHairline),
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
                                    Icon(
                                      Icons.difference_outlined,
                                      size: 13,
                                      color: palette.textSecondary,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      l10n.filesChangedCount(diff.paths.length),
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: palette.textPrimary,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    if (totalAdded > 0 || totalRemoved > 0) ...[
                                      const SizedBox(width: 6),
                                      Text(
                                        '+$totalAdded',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: palette.diffAddedText,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        '-$totalRemoved',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: palette.diffRemovedText,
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
                              color: palette.borderHairline,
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
                                    Icon(
                                      Icons.arrow_downward,
                                      size: 13,
                                      color: palette.textSecondary,
                                    ),
                                    if (!hasDiffSummary) ...[
                                      const SizedBox(width: 4),
                                      Text(
                                        l10n.jumpToLatest,
                                        style: TextStyle(
                                          fontSize: 12,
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
    final palette = context.palette;
    final l10n = context.l10n;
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
                color: palette.bgUserBubble,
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
              decoration: BoxDecoration(
                color: palette.borderStrong,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${card.title}${card.body.isNotEmpty ? ' · ${card.body}' : ''}',
                style: TextStyle(
                  fontSize: 11.5,
                  color: palette.textMuted,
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
                      color: palette.textMuted,
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      isReasoning
                          ? Icons.psychology_outlined
                          : Icons.terminal_outlined,
                      size: 14,
                      color: palette.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '#${card.seq} · ${card.title}',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.textSecondary,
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
                  color: palette.bgCode,
                  border: Border.all(color: palette.borderHairline),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        card.body,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.45,
                          fontFamily: 'Menlo',
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                      tooltip: l10n.copy,
                      icon: Icon(
                        Icons.copy,
                        size: 13,
                        color: palette.textMuted,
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
          color: isError ? palette.errorBg : palette.warningBg,
          border: Border.all(
            color: isError ? palette.errorBorder : palette.warningBorder,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              isError ? Icons.error_outline : Icons.shield_outlined,
              size: 16,
              color: isError ? palette.error : palette.warning,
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
                      color: isError ? palette.error : palette.warning,
                    ),
                  ),
                  if (card.body.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      card.body,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.textPrimary,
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

    // 5. Assistant prose directly on canvas.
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
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.copy, size: 12, color: palette.textMuted),
                    const SizedBox(width: 4),
                    Text(
                      l10n.copy,
                      style: TextStyle(fontSize: 11, color: palette.textMuted),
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
                      Icon(
                        Icons.psychology_outlined,
                        size: 13,
                        color: palette.textSecondary,
                      ),
                      const SizedBox(width: 5),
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
          if (text.isNotEmpty) _FormattedBody(body: text, parseFences: true),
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
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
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
                            fontFamily: 'Menlo',
                            color: palette.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        InkWell(
                          onTap: () => Clipboard.setData(ClipboardData(text: seg.text)),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            child: Text(
                              l10n.copy,
                              style: TextStyle(
                                fontSize: 11,
                                color: palette.blue,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      seg.text,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.45,
                        fontFamily: 'Menlo',
                        color: palette.textPrimary,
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
  static final RegExp _bulletListRe = RegExp(r'^(\s*)[-*+]\s+(.*)$');
  static final RegExp _inlineRe = RegExp(r'(\*\*[^*]+\*\*|`[^`]+`|\*[^*]+\*)');

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final lines = text.split('\n');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in lines) _buildLine(palette, line),
      ],
    );
  }

  Widget _buildLine(RuyiPalette palette, String line) {
    final trimmed = line.trimRight();
    if (trimmed.trim().isEmpty) {
      return const SizedBox(height: 6);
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
    if (!raw.contains('`') && !raw.contains('*')) {
      return Text(raw, style: base);
    }
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final m in _inlineRe.allMatches(raw)) {
      if (m.start > cursor) {
        spans.add(TextSpan(text: raw.substring(cursor, m.start)));
      }
      final tok = m.group(0)!;
      if (tok.startsWith('**') && tok.endsWith('**') && tok.length > 4) {
        spans.add(TextSpan(
          text: tok.substring(2, tok.length - 2),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ));
      } else if (tok.startsWith('`') && tok.endsWith('`') && tok.length > 2) {
        spans.add(TextSpan(
          text: ' ${tok.substring(1, tok.length - 1)} ',
          style: TextStyle(
            fontFamily: 'Menlo',
            fontSize: 12,
            backgroundColor: palette.bgCode,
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
