import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../domain/entities/workbench_entities.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';

class TimelinePane extends StatelessWidget {
  const TimelinePane({
    super.key,
    required this.scrollController,
  });

  final ScrollController scrollController;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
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

        return SelectionArea(
          child: ListView.builder(
            controller: scrollController,
            padding: const EdgeInsets.all(14),
            itemCount: state.cards.length,
            itemBuilder: (context, index) {
              final card = state.cards[index];
              return _CardItem(key: ValueKey(card.seq), card: card);
            },
          ),
        );
      },
    );
  }
}

class _CardItem extends StatelessWidget {
  const _CardItem({super.key, required this.card});

  final TimelineCard card;

  Color _borderColor() {
    return switch (card.kind) {
      TimelineCardKind.user => const Color(0xFF3E629C),
      TimelineCardKind.assistant => const Color(0xFF272D38),
      TimelineCardKind.reasoning => const Color(0xFF36334D),
      TimelineCardKind.tool => const Color(0xFF243B34),
      TimelineCardKind.approval => const Color(0xFFF0B44C),
      TimelineCardKind.error => const Color(0xFFF06767),
      TimelineCardKind.system => const Color(0xFF232832),
    };
  }

  @override
  Widget build(BuildContext context) {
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
          if (card.body.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              card.body,
              style: const TextStyle(
                fontSize: 13,
                height: 1.45,
                fontFamily: 'Menlo',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
