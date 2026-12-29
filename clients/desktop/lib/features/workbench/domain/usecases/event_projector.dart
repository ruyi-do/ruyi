import 'dart:convert';

import '../entities/workbench_entities.dart';

class ProjectionOutcome {
  const ProjectionOutcome({
    required this.turnRunning,
    required this.turn,
    required this.step,
    required this.preset,
    required this.approvalPolicy,
    required this.activeModel,
    required this.lastPreSnapId,
    required this.lastPreSnapSeq,
    required this.stagedRevertSeq,
    required this.newCards,
    required this.refreshAux,
    required this.notifyUser,
  });

  final bool turnRunning;
  final int turn;
  final int step;
  final String preset;
  final String approvalPolicy;
  final String activeModel;
  final String? lastPreSnapId;
  final int? lastPreSnapSeq;
  final int? stagedRevertSeq;
  final List<TimelineCard> newCards;
  final bool refreshAux;
  final bool notifyUser;
}

/// Pure deterministic event-to-view projection (zero Flutter/IO dependencies).
class EventProjector {
  const EventProjector();

  ProjectionOutcome applyBatch({
    required List<EventEntity> events,
    required int lastSeq,
    required bool turnRunning,
    required int turn,
    required int step,
    required String preset,
    required String approvalPolicy,
    required String activeModel,
    required String? lastPreSnapId,
    required int? lastPreSnapSeq,
    required int? stagedRevertSeq,
  }) {
    var nextTurnRunning = turnRunning;
    var nextTurn = turn;
    var nextStep = step;
    var nextPreset = preset;
    var nextApproval = approvalPolicy;
    var nextModel = activeModel;
    var nextPreSnapId = lastPreSnapId;
    var nextPreSnapSeq = lastPreSnapSeq;
    var nextStagedRevert = stagedRevertSeq;
    var refreshAux = false;
    var notifyUser = false;
    final cards = <TimelineCard>[];
    var cursor = lastSeq;

    for (final ev in events) {
      if (ev.seq <= cursor) continue;
      cursor = ev.seq;
      final data = ev.data;

      switch (ev.type) {
        case 'turn/start':
          nextTurnRunning = true;
          nextTurn = (data['turn'] as num?)?.toInt() ?? nextTurn;
          cards.add(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.system,
            title: 'turn/start',
            body: 'Turn $nextTurn started',
          ));
        case 'turn/end':
          nextTurnRunning = false;
          refreshAux = true;
          final reason = (data['reason'] as String?) ?? 'completed';
          cards.add(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.system,
            title: 'turn/end',
            body: reason,
          ));
        case 'step/start':
          nextStep = (data['step'] as num?)?.toInt() ?? nextStep;
        case 'user/message':
          cards.add(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.user,
            title: 'user',
            body: _extractContentText(data['content']),
          ));
        case 'assistant/message':
          final msgObj = data['message'];
          if (msgObj is Map) {
            final reasoning = _extractTypedBlocks(msgObj['content'], 'reasoning', 'thinking');
            if (reasoning.isNotEmpty) {
              cards.add(TimelineCard(
                seq: ev.seq,
                kind: TimelineCardKind.reasoning,
                title: 'reasoning',
                body: reasoning,
              ));
            }
            final text = _extractTypedBlocks(msgObj['content'], 'text', 'text');
            if (text.isNotEmpty) {
              cards.add(TimelineCard(
                seq: ev.seq,
                kind: TimelineCardKind.assistant,
                title: 'assistant',
                body: text,
              ));
            }
          }
        case 'assistant/attempt':
          cards.add(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.error,
            title: 'assistant/attempt',
            body: jsonEncode(data),
          ));
        case 'tool/call':
          final name = (data['name'] as String?) ?? 'tool';
          final args = (data['argumentsRaw'] as String?) ?? jsonEncode(data);
          cards.add(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.tool,
            title: 'tool: $name',
            body: args,
          ));
        case 'tool/result':
          cards.add(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.tool,
            title: 'tool/result',
            body: const JsonEncoder.withIndent('  ').convert(data),
          ));
        case 'policy/set':
          final key = data['key'] as String?;
          final val = data['value'] as String?;
          if (key == 'preset' && val != null && val.isNotEmpty) nextPreset = val;
          if (key == 'approval' && val != null && val.isNotEmpty) nextApproval = val;
          if (key == 'route' && val != null && val.isNotEmpty) nextModel = val;
        case 'compaction/applied':
        case 'compaction/summary':
          final strategy = (data['strategy'] as String?) ?? '';
          cards.add(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.system,
            title: 'compaction',
            body: strategy.isNotEmpty ? 'context compacted ($strategy)' : 'context compacted',
          ));
        case 'loop/tripped':
          cards.add(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.error,
            title: 'loop/tripped',
            body: '${data['rule'] ?? ''} ${data['action'] ?? ''}'.trim(),
          ));
        case 'snapshot/created':
          refreshAux = true;
          if (data['phase'] == 'pre') {
            nextPreSnapSeq = ev.seq;
            final sid = data['snapshotId'] as String?;
            if (sid != null && sid.isNotEmpty) nextPreSnapId = sid;
          }
        case 'revert/staged':
          refreshAux = true;
          nextStagedRevert = (data['targetSeq'] as num?)?.toInt();
        case 'revert/committed':
        case 'revert/cancelled':
          refreshAux = true;
          nextStagedRevert = null;
        case 'approval/asked':
          refreshAux = true;
          notifyUser = true;
          cards.add(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.approval,
            title: 'approval/asked',
            body: '${data['toolName'] ?? ''} · ${data['resource'] ?? ''}'.trim(),
          ));
        case 'approval/decided':
        case 'question/answered':
          refreshAux = true;
        case 'job/started':
          refreshAux = true;
          cards.add(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.system,
            title: 'job/started',
            body: '${data['jobId'] ?? ''} (${data['kind'] ?? 'shell'})'.trim(),
          ));
        case 'job/exited':
          refreshAux = true;
          cards.add(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.system,
            title: 'job/exited',
            body: '${data['jobId'] ?? ''} exit=${data['exitCode'] ?? '?'}'.trim(),
          ));
        case 'job/killed':
          refreshAux = true;
          cards.add(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.system,
            title: 'job/killed',
            body: (data['jobId'] as String?) ?? '',
          ));
        case 'question/asked':
          refreshAux = true;
          notifyUser = true;
          cards.add(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.system,
            title: 'question/asked',
            body: (data['prompt'] as String?) ?? jsonEncode(data),
          ));
      }
    }

    return ProjectionOutcome(
      turnRunning: nextTurnRunning,
      turn: nextTurn,
      step: nextStep,
      preset: nextPreset,
      approvalPolicy: nextApproval,
      activeModel: nextModel,
      lastPreSnapId: nextPreSnapId,
      lastPreSnapSeq: nextPreSnapSeq,
      stagedRevertSeq: nextStagedRevert,
      newCards: cards,
      refreshAux: refreshAux,
      notifyUser: notifyUser,
    );
  }

  static String _extractContentText(dynamic content) {
    if (content is String) return content;
    if (content is List) {
      final parts = <String>[];
      for (final item in content) {
        if (item is Map && item['text'] is String) {
          parts.add(item['text'] as String);
        }
      }
      return parts.join('\n');
    }
    return '';
  }

  static String _extractTypedBlocks(dynamic content, String kind, String field) {
    if (content is! List) return '';
    final parts = <String>[];
    for (final item in content) {
      if (item is Map && item['type'] == kind && item[field] is String) {
        parts.add(item[field] as String);
      }
    }
    return parts.join('\n');
  }
}
