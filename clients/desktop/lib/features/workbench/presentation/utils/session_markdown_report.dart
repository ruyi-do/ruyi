import '../../domain/entities/workbench_entities.dart';
import '../bloc/workbench_state.dart';

/// Builds a Markdown report for the active session timeline (no I/O).
String buildSessionMarkdownReport(WorkbenchState state) {
  final sid = state.activeSessionId;
  if (sid == null || sid.isEmpty) {
    return '';
  }
  String title = sid;
  for (final s in state.sessions) {
    if (s.sessionId == sid && s.title.isNotEmpty) {
      title = s.title;
      break;
    }
  }
  final buffer = StringBuffer()
    ..writeln('# Ruyi session: $title')
    ..writeln()
    ..writeln('- session: `$sid`')
    ..writeln('- exported: ${DateTime.now().toIso8601String()}')
    ..writeln(
      '- model: `${state.session.activeModel}` · preset: `${state.session.preset}` · approval: `${state.session.approvalPolicy}`',
    )
    ..writeln();
  for (final card in state.visibleCards) {
    switch (card.kind) {
      case TimelineCardKind.user:
        buffer
          ..writeln('## User')
          ..writeln()
          ..writeln(card.body)
          ..writeln();
      case TimelineCardKind.assistant:
        final trust =
            card.turnIndex != null ? state.session.trustByTurn[card.turnIndex!] : null;
        buffer.writeln('## Assistant');
        if (trust != null) {
          final meta = <String>[
            if (trust.model != null) trust.model!,
            if (trust.cacheHitPercent != null)
              'cache ${trust.cacheHitPercent!.toStringAsFixed(0)}%',
            if (trust.durationMs != null)
              '${(trust.durationMs! / 1000).toStringAsFixed(1)}s',
            if (trust.snapshotId != null) 'snapshot ${trust.snapshotId}',
          ].join(' · ');
          if (meta.isNotEmpty) {
            buffer
              ..writeln()
              ..writeln('> $meta');
          }
        }
        buffer
          ..writeln()
          ..writeln(card.body)
          ..writeln();
      case TimelineCardKind.tool:
        buffer
          ..writeln('### Tool `${card.toolName ?? card.title}` (${card.toolStatus ?? ''})')
          ..writeln();
        if ((card.toolArgs ?? '').isNotEmpty) {
          buffer
            ..writeln('```')
            ..writeln(card.toolArgs)
            ..writeln('```')
            ..writeln();
        }
        if ((card.toolOutput ?? '').isNotEmpty) {
          buffer
            ..writeln('```')
            ..writeln(card.toolOutput)
            ..writeln('```')
            ..writeln();
        }
      case TimelineCardKind.reasoning:
        buffer
          ..writeln('### Reasoning')
          ..writeln()
          ..writeln(card.body)
          ..writeln();
      case TimelineCardKind.error:
      case TimelineCardKind.approval:
        buffer
          ..writeln(
            '> **${card.title}**${card.errorCode != null ? ' (`${card.errorCode}`)' : ''}: ${card.body}',
          )
          ..writeln();
      case TimelineCardKind.system:
      case TimelineCardKind.audit:
      case TimelineCardKind.plan:
        if (card.body.isNotEmpty) {
          buffer
            ..writeln('---')
            ..writeln()
            ..writeln('*${card.title}: ${card.body}*')
            ..writeln();
        }
    }
  }
  return buffer.toString();
}