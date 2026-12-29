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
    required this.updatedCards,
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
  final List<TimelineCard> updatedCards;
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
    List<TimelineCard> existingCards = const [],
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
    final added = <TimelineCard>[];
    final merged = List<TimelineCard>.from(existingCards);
    final callIndex = <String, int>{};
    for (var i = 0; i < merged.length; i++) {
      final cid = merged[i].callId;
      if (cid != null && cid.isNotEmpty && merged[i].kind == TimelineCardKind.tool) {
        callIndex[cid] = i;
      }
    }
    var cursor = lastSeq;

    void appendCard(TimelineCard card) {
      added.add(card);
      final idx = merged.length;
      merged.add(card);
      final cid = card.callId;
      if (cid != null && cid.isNotEmpty && card.kind == TimelineCardKind.tool) {
        callIndex[cid] = idx;
      }
    }

    for (final ev in events) {
      if (ev.seq <= cursor) continue;
      cursor = ev.seq;
      final data = ev.data;

      switch (ev.type) {
        case 'turn/start':
          nextTurnRunning = true;
          nextTurn = (data['turn'] as num?)?.toInt() ?? nextTurn;
          appendCard(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.system,
            title: 'turn/start',
            body: 'Turn $nextTurn started',
          ));
        case 'turn/end':
          nextTurnRunning = false;
          refreshAux = true;
          final reason = (data['reason'] as String?) ?? 'completed';
          // Mark any still-running tool cards as finished when turn ends.
          for (var i = 0; i < merged.length; i++) {
            if (merged[i].kind == TimelineCardKind.tool &&
                merged[i].toolStatus == 'running') {
              merged[i] = merged[i].copyWith(toolStatus: 'ok');
            }
          }
          appendCard(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.system,
            title: 'turn/end',
            body: reason,
            meta: nextPreSnapId != null ? 'snap:$nextPreSnapId' : null,
          ));
        case 'step/start':
          nextStep = (data['step'] as num?)?.toInt() ?? nextStep;
        case 'request/header':
          final startsSeries = data['startsSeries'] == true;
          if (startsSeries) {
            final reason = (data['reason'] as String?) ?? 'series';
            final seriesId = (data['seriesId'] as String?) ?? '';
            final label = seriesId.isNotEmpty
                ? 'cache series $seriesId ($reason)'
                : 'cache series reset ($reason)';
            appendCard(TimelineCard(
              seq: ev.seq,
              kind: TimelineCardKind.system,
              title: 'request/header',
              body: label,
            ));
          }
        case 'user/message':
          appendCard(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.user,
            title: 'user',
            body: _extractContentText(data['content']),
          ));
        case 'assistant/message':
          refreshAux = true;
          final msgObj = data['message'];
          if (msgObj is Map) {
            final content = msgObj['content'];
            if (content is String && content.isNotEmpty) {
              appendCard(TimelineCard(
                seq: ev.seq,
                kind: TimelineCardKind.assistant,
                title: 'assistant',
                body: content,
              ));
            } else {
              final reasoning = _extractTypedBlocks(content, 'reasoning', 'thinking');
              if (reasoning.isNotEmpty) {
                appendCard(TimelineCard(
                  seq: ev.seq,
                  kind: TimelineCardKind.reasoning,
                  title: 'reasoning',
                  body: reasoning,
                ));
              }
              final text = _extractTypedBlocks(content, 'text', 'text');
              if (text.isNotEmpty) {
                appendCard(TimelineCard(
                  seq: ev.seq,
                  kind: TimelineCardKind.assistant,
                  title: 'assistant',
                  body: text,
                ));
              }
            }
          } else if (data['content'] is String && (data['content'] as String).isNotEmpty) {
            appendCard(TimelineCard(
              seq: ev.seq,
              kind: TimelineCardKind.assistant,
              title: 'assistant',
              body: data['content'] as String,
            ));
          }
        case 'assistant/attempt':
          appendCard(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.error,
            title: 'assistant/attempt',
            body: _formatAttemptFailure(data),
          ));
        case 'tool/call':
          final name = (data['name'] as String?) ?? 'tool';
          final args = (data['argumentsRaw'] as String?) ?? jsonEncode(data);
          final callId = _extractCallId(data);
          appendCard(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.tool,
            title: 'tool: $name',
            body: args,
            callId: callId,
            toolName: name,
            toolArgs: args,
            toolStatus: 'running',
            meta: _summarizeToolArgs(name, args),
          ));
        case 'tool/result':
          final msg = data['message'];
          final isErr = (msg is Map && msg['isError'] == true) || data['error'] != null;
          final text = msg is Map ? _extractContentText(msg['content']) : '';
          final resultBody = text.isNotEmpty
              ? text
              : const JsonEncoder.withIndent('  ').convert(data);
          final callId = _extractCallId(data) ??
              (msg is Map ? _extractCallId(Map<String, dynamic>.from(msg)) : null);
          final existingIdx = callId != null ? callIndex[callId] : null;
          if (existingIdx != null) {
            final prev = merged[existingIdx];
            merged[existingIdx] = prev.copyWith(
              toolOutput: resultBody,
              toolStatus: isErr ? 'error' : 'ok',
              body: resultBody,
            );
          } else {
            appendCard(TimelineCard(
              seq: ev.seq,
              kind: TimelineCardKind.tool,
              title: isErr ? 'tool/result (error)' : 'tool/result',
              body: resultBody,
              callId: callId,
              toolOutput: resultBody,
              toolStatus: isErr ? 'error' : 'ok',
            ));
          }
        case 'policy/set':
          refreshAux = true;
          final key = data['key'] as String?;
          final val = data['value'] as String?;
          if (key == 'preset' && val != null && val.isNotEmpty) nextPreset = val;
          if (key == 'approval' && val != null && val.isNotEmpty) nextApproval = val;
          if (key == 'route' && val != null && val.isNotEmpty) nextModel = val;
        case 'permission/rule-added':
        case 'permission/rule-removed':
          refreshAux = true;
        case 'compaction/applied':
        case 'compaction/summary':
          final strategy = (data['strategy'] as String?) ?? '';
          appendCard(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.system,
            title: 'compaction',
            body: strategy.isNotEmpty ? 'context compacted ($strategy)' : 'context compacted',
          ));
        case 'loop/tripped':
          appendCard(TimelineCard(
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
          appendCard(TimelineCard(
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
          appendCard(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.system,
            title: 'job/started',
            body: '${data['jobId'] ?? ''} (${data['kind'] ?? 'shell'})'.trim(),
          ));
        case 'job/exited':
          refreshAux = true;
          appendCard(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.system,
            title: 'job/exited',
            body: '${data['jobId'] ?? ''} exit=${data['exitCode'] ?? '?'}'.trim(),
          ));
        case 'job/killed':
          refreshAux = true;
          appendCard(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.system,
            title: 'job/killed',
            body: (data['jobId'] as String?) ?? '',
          ));
        case 'question/asked':
          refreshAux = true;
          notifyUser = true;
          appendCard(TimelineCard(
            seq: ev.seq,
            kind: TimelineCardKind.system,
            title: 'question/asked',
            body: _extractQuestionPrompt(data),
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
      newCards: added,
      updatedCards: merged,
      refreshAux: refreshAux,
      notifyUser: notifyUser,
    );
  }

  static String? _extractCallId(Map<String, dynamic> data) {
    final direct = data['callId'] ?? data['toolCallId'] ?? data['tool_call_id'];
    if (direct is String && direct.trim().isNotEmpty) return direct.trim();
    return null;
  }

  static String? _summarizeToolArgs(String name, String rawArgs) {
    if (rawArgs.isEmpty) return null;
    try {
      final decoded = jsonDecode(rawArgs);
      if (decoded is Map) {
        for (final key in ['path', 'file', 'command', 'cmd', 'query', 'url', 'name']) {
          final v = decoded[key];
          if (v is String && v.trim().isNotEmpty) {
            final clean = v.trim().replaceAll('\n', ' ');
            return clean.length > 64 ? '${clean.substring(0, 61)}...' : clean;
          }
        }
      }
    } catch (_) {}
    return null;
  }

  static String _formatAttemptFailure(Map<String, dynamic> data) {
    final failure = data['failure'];
    if (failure is Map) {
      final code = (failure['code'] as String?)?.trim() ?? '';
      final msg = (failure['message'] as String?)?.trim() ?? '';
      if (code.isNotEmpty && msg.isNotEmpty) return '$code: $msg';
      if (msg.isNotEmpty) return msg;
      if (code.isNotEmpty) return code;
    }
    return jsonEncode(data);
  }

  static String _extractQuestionPrompt(Map<String, dynamic> data) {
    final direct = (data['prompt'] as String?) ?? (data['question'] as String?);
    if (direct != null && direct.trim().isNotEmpty) return direct.trim();
    final rawQuestions = data['questions'];
    if (rawQuestions is List && rawQuestions.isNotEmpty && rawQuestions.first is Map) {
      final q = rawQuestions.first as Map;
      final hdr = (q['header'] as String?)?.trim() ?? '';
      final body = ((q['question'] as String?) ?? (q['prompt'] as String?) ?? '').trim();
      if (hdr.isNotEmpty && body.isNotEmpty) return '$hdr: $body';
      if (body.isNotEmpty) return body;
      if (hdr.isNotEmpty) return hdr;
    }
    return jsonEncode(data);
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
