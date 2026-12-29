import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../domain/entities/workbench_entities.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';

class TimelinePane extends StatefulWidget {
  const TimelinePane({
    super.key,
    required this.scrollController,
  });

  final ScrollController scrollController;

  @override
  State<TimelinePane> createState() => _TimelinePaneState();
}

class _TimelinePaneState extends State<TimelinePane> {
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
          p.cards != n.cards,
      builder: (context, state) {
        if (state.activeSessionId == null) {
          final workspaceRoot = context.select((HostBloc b) => b.state.workspaceRoot);
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Select or create a session to begin',
                  style: TextStyle(color: Color(0xFF8B95A7)),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: state.connected
                      ? () => context.read<WorkbenchBloc>().add(
                            WorkbenchCreateSessionRequested(
                              workspaceRoot: workspaceRoot,
                            ),
                          )
                      : null,
                  child: const Text('Create Session'),
                ),
              ],
            ),
          );
        }

        return Stack(
          children: [
            SelectionArea(
              child: ListView.builder(
                controller: widget.scrollController,
                padding: const EdgeInsets.all(14),
                itemCount: state.cards.length,
                itemBuilder: (context, index) {
                  final card = state.cards[index];
                  return _CardItem(key: ValueKey(card.seq), card: card);
                },
              ),
            ),
            if (!_pinnedToBottom && state.cards.isNotEmpty)
              Positioned(
                right: 16,
                bottom: 12,
                child: FilledButton.tonalIcon(
                  onPressed: _scrollToBottom,
                  icon: const Icon(Icons.arrow_downward, size: 14),
                  label: const Text('Jump to latest', style: TextStyle(fontSize: 12)),
                ),
              ),
          ],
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

  Color _borderColor() {
    return switch (widget.card.kind) {
      TimelineCardKind.user => const Color(0xFF3E629C),
      TimelineCardKind.assistant => const Color(0xFF272D38),
      TimelineCardKind.reasoning => const Color(0xFF36334D),
      TimelineCardKind.tool => const Color(0xFF243B34),
      TimelineCardKind.approval => const Color(0xFFF0B44C),
      TimelineCardKind.error => const Color(0xFFF06767),
      TimelineCardKind.system => const Color(0xFF232832),
    };
  }

  bool get _isCollapsible =>
      widget.card.kind == TimelineCardKind.reasoning ||
      widget.card.kind == TimelineCardKind.tool;

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF171B22),
        border: Border.all(color: _borderColor()),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (_isCollapsible)
                InkWell(
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _expanded ? Icons.expand_more : Icons.chevron_right,
                        size: 16,
                        color: const Color(0xFF8B95A7),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '#${card.seq} · ${card.title}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF8B95A7),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Text(
                  '#${card.seq} · ${card.title}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF8B95A7),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              const Spacer(),
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                tooltip: 'Copy',
                icon: const Icon(Icons.copy, size: 13, color: Color(0xFF8B95A7)),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: card.body));
                },
              ),
            ],
          ),
          if (card.body.isNotEmpty && _expanded) ...[
            const SizedBox(height: 6),
            _FormattedBody(
              body: card.body,
              parseFences: card.kind == TimelineCardKind.assistant ||
                  card.kind == TimelineCardKind.user,
            ),
          ],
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
          fontSize: 13,
          height: 1.45,
          fontFamily: 'Menlo',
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
              margin: const EdgeInsets.symmetric(vertical: 6),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF0B0E14),
                border: Border.all(color: const Color(0xFF272D38)),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        seg.lang.isEmpty ? 'code' : seg.lang,
                        style: const TextStyle(fontSize: 10, color: Color(0xFF8B95A7)),
                      ),
                      const Spacer(),
                      InkWell(
                        onTap: () => Clipboard.setData(ClipboardData(text: seg.text)),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          child: Text(
                            'Copy',
                            style: TextStyle(fontSize: 10, color: Color(0xFF5B9DFF)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    seg.text,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      fontFamily: 'Menlo',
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
                style: const TextStyle(fontSize: 13, height: 1.5),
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
