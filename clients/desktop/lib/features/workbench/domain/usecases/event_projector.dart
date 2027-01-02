import 'dart:collection';
import 'dart:convert';

import '../entities/workbench_entities.dart';

/// Immutable chunked list of [TimelineCard]s with O(1) append and O(1)
/// single-slot update by copying only the touched 256-entry chunk and chunk
/// spine (~3-4 KB) instead of cloning all N card pointers on every live event.
class _PersistentCardList extends ListBase<TimelineCard> {
  _PersistentCardList._(this._chunks, this._length);

  static const int _shift = 8;
  static const int _chunkSize = 1 << _shift; // 256
  static const int _mask = _chunkSize - 1;

  final List<List<TimelineCard?>> _chunks;
  final int _length;

  static _PersistentCardList fromList(List<TimelineCard> source) {
    final len = source.length;
    if (len == 0) {
      return _PersistentCardList._(const <List<TimelineCard?>>[], 0);
    }
    final numChunks = (len + _chunkSize - 1) >> _shift;
    final chunks = List<List<TimelineCard?>>.generate(numChunks, (c) {
      final start = c << _shift;
      final end = (start + _chunkSize) < len ? (start + _chunkSize) : len;
      final chunk = List<TimelineCard?>.filled(_chunkSize, null);
      for (var i = start; i < end; i++) {
        chunk[i - start] = source[i];
      }
      return chunk;
    }, growable: false);
    return _PersistentCardList._(chunks, len);
  }

  _PersistentCardBuilder mutate() => _PersistentCardBuilder(this);

  @override
  int get length => _length;

  @override
  set length(int newLength) {
    throw UnsupportedError('_PersistentCardList is immutable');
  }

  @override
  TimelineCard operator [](int index) {
    RangeError.checkValidIndex(index, this);
    return _chunks[index >> _shift][index & _mask]!;
  }

  @override
  void operator []=(int index, TimelineCard value) {
    throw UnsupportedError('_PersistentCardList is immutable');
  }
}

class _PersistentCardBuilder {
  _PersistentCardBuilder(_PersistentCardList base)
      : _chunks = List<List<TimelineCard?>>.from(base._chunks, growable: true),
        _ownedChunks = <int>{},
        _length = base._length;

  final List<List<TimelineCard?>> _chunks;
  final Set<int> _ownedChunks;
  int _length;

  int get length => _length;

  TimelineCard operator [](int index) {
    return _chunks[index >> _PersistentCardList._shift]
        [index & _PersistentCardList._mask]!;
  }

  void operator []=(int index, TimelineCard value) {
    final chunkIdx = index >> _PersistentCardList._shift;
    final slot = index & _PersistentCardList._mask;
    if (_ownedChunks.add(chunkIdx)) {
      _chunks[chunkIdx] = List<TimelineCard?>.from(_chunks[chunkIdx]);
    }
    _chunks[chunkIdx][slot] = value;
  }

  void add(TimelineCard value) {
    final chunkIdx = _length >> _PersistentCardList._shift;
    final slot = _length & _PersistentCardList._mask;
    if (chunkIdx >= _chunks.length) {
      final chunk = List<TimelineCard?>.filled(_PersistentCardList._chunkSize, null);
      chunk[0] = value;
      _chunks.add(chunk);
      _ownedChunks.add(chunkIdx);
    } else {
      if (_ownedChunks.add(chunkIdx)) {
        _chunks[chunkIdx] = List<TimelineCard?>.from(_chunks[chunkIdx]);
      }
      _chunks[chunkIdx][slot] = value;
    }
    _length++;
  }

  List<TimelineCard> toImmutable() {
    if (_chunks.isEmpty) {
      return _PersistentCardList._(const <List<TimelineCard?>>[], 0);
    }
    return _PersistentCardList._(
      List<List<TimelineCard?>>.from(_chunks, growable: false),
      _length,
    );
  }
}

/// Returns the earliest index where [next] may differ from [prev].
///
/// When both lists come from [EventProjector] ([_PersistentCardList]), this
/// scans chunk pointers in O(N/256) and inspects only the first differing
/// chunk, so live appends on 50k cards detect the exact tail in ~200 pointer
/// checks. Returns `0` when lists are unrelated or require a full rebuild.
int firstPossibleCardDiffIndex(
  List<TimelineCard> prev,
  List<TimelineCard> next,
) {
  if (identical(prev, next)) return prev.length;
  if (prev is! _PersistentCardList || next is! _PersistentCardList) return 0;
  final prevChunks = prev._chunks;
  final nextChunks = next._chunks;
  final minChunks = prevChunks.length < nextChunks.length
      ? prevChunks.length
      : nextChunks.length;
  final minLen = prev._length < next._length ? prev._length : next._length;
  for (var c = 0; c < minChunks; c++) {
    final pc = prevChunks[c];
    final nc = nextChunks[c];
    if (identical(pc, nc)) continue;
    final base = c << _PersistentCardList._shift;
    final end = (base + _PersistentCardList._chunkSize) < minLen
        ? (base + _PersistentCardList._chunkSize)
        : minLen;
    for (var i = base; i < end; i++) {
      final slot = i & _PersistentCardList._mask;
      if (!identical(pc[slot], nc[slot])) {
        return i;
      }
    }
    return end;
  }
  return minLen;
}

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
    this.trustByTurn = const {},
    this.planSteps = const [],
    this.goal,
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
  final Map<int, TurnTrustStats> trustByTurn;
  final List<PlanStep> planSteps;
  final GoalEntity? goal;
}

/// Incremental lookup index for [EventProjector.applyBatch] that avoids
/// rescanning historical [TimelineCard] lists on every appended event batch.
///
/// The index binds to the exact card list reference it was built or updated
/// against; if a caller passes a different card list (e.g. after session
/// switch, revert, fork, or event-window reset), [EventProjector.applyBatch]
/// automatically rebuilds the index in a single O(M) pass so index drift
/// cannot occur.
class EventProjectorIndex {
  final Map<String, int> callIndex = <String, int>{};
  final Set<int> runningToolIndices = <int>{};
  final Map<String, int> effectCardIndex = <String, int>{};
  final Map<String, int> approvalCardIndex = <String, int>{};
  final Map<String, int> subagentAuditIndex = <String, int>{};
  final Map<int, int> observedAuditIdxByTurn = <int, int>{};
  final Map<int, int> deniedApprovalsByTurn = <int, int>{};
  int deniedApprovalsNullTurn = 0;
  final Map<int, int> latestRequestHeaderIdxByTurn = <int, int>{};
  int latestRequestHeaderNullTurnIdx = -1;
  final Map<int, int> latestAssistantIdxByTurn = <int, int>{};
  int planCardIdx = -1;
  String? lastUserPrompt;

  List<TimelineCard>? _boundCards;
  int _boundLength = -1;
  int _rebuildCount = 0;

  /// Number of full-list index rebuilds performed by this instance.
  int get rebuildCount => _rebuildCount;

  bool isSyncedWith(List<TimelineCard> cards) {
    return _boundCards != null &&
        identical(_boundCards, cards) &&
        _boundLength == cards.length;
  }

  void bindTo(List<TimelineCard> cards) {
    _boundCards = cards;
    _boundLength = cards.length;
  }

  void clear() {
    callIndex.clear();
    runningToolIndices.clear();
    effectCardIndex.clear();
    approvalCardIndex.clear();
    subagentAuditIndex.clear();
    observedAuditIdxByTurn.clear();
    deniedApprovalsByTurn.clear();
    deniedApprovalsNullTurn = 0;
    latestRequestHeaderIdxByTurn.clear();
    latestRequestHeaderNullTurnIdx = -1;
    latestAssistantIdxByTurn.clear();
    planCardIdx = -1;
    lastUserPrompt = null;
    _boundCards = null;
    _boundLength = -1;
  }

  void rebuildFrom(List<TimelineCard> cards) {
    clear();
    _rebuildCount++;
    for (var i = 0; i < cards.length; i++) {
      indexCard(cards[i], i);
    }
    bindTo(cards);
  }

  void indexCard(TimelineCard card, int idx) {
    final cid = card.callId;
    switch (card.kind) {
      case TimelineCardKind.tool:
        if (card.toolStatus == 'running') {
          runningToolIndices.add(idx);
        }
        if (cid != null && cid.isNotEmpty) {
          callIndex[cid] = idx;
        }
      case TimelineCardKind.approval:
        if (cid != null && cid.isNotEmpty) {
          approvalCardIndex[cid] = idx;
        }
        if (card.toolStatus == 'error') {
          _adjustDeniedApproval(card.turnIndex, 1);
        }
      case TimelineCardKind.audit:
        if (card.title == 'request/header') {
          final turnIdx = card.turnIndex;
          if (turnIdx != null) {
            latestRequestHeaderIdxByTurn[turnIdx] = idx;
          } else {
            latestRequestHeaderNullTurnIdx = idx;
          }
        } else if (card.title == 'fs/observed') {
          final turnIdx = card.turnIndex;
          if (turnIdx != null) {
            observedAuditIdxByTurn.putIfAbsent(turnIdx, () => idx);
          }
        } else {
          if (cid != null && cid.isNotEmpty) {
            effectCardIndex[cid] = idx;
          }
          if (card.title == 'subagent') {
            final meta = card.meta;
            if (meta != null && meta.startsWith('subagent:')) {
              subagentAuditIndex.putIfAbsent(
                meta.substring('subagent:'.length),
                () => idx,
              );
            }
          }
        }
      case TimelineCardKind.plan:
        if (planCardIdx < 0) {
          planCardIdx = idx;
        }
      case TimelineCardKind.user:
        final raw = (card.rawPrompt != null && card.rawPrompt!.isNotEmpty)
            ? card.rawPrompt!
            : card.body;
        if (raw.trim().isNotEmpty) {
          lastUserPrompt = raw;
        }
      case TimelineCardKind.system:
        break;
      case TimelineCardKind.assistant:
        final turnIdx = card.turnIndex;
        if (turnIdx != null) {
          latestAssistantIdxByTurn[turnIdx] = idx;
        }
      case TimelineCardKind.reasoning:
      case TimelineCardKind.error:
        break;
    }
  }

  void updateApprovalStatus({
    required int? turnIndex,
    required String? previousStatus,
    required String newStatus,
  }) {
    final wasError = previousStatus == 'error';
    final isError = newStatus == 'error';
    if (wasError == isError) return;
    _adjustDeniedApproval(turnIndex, isError ? 1 : -1);
  }

  int deniedApprovalsForTurn(int turnIdx) {
    return (deniedApprovalsByTurn[turnIdx] ?? 0) + deniedApprovalsNullTurn;
  }

  int latestRequestHeaderIdxForTurn(int turnIdx) {
    final byTurn = latestRequestHeaderIdxByTurn[turnIdx] ?? -1;
    return byTurn >= latestRequestHeaderNullTurnIdx
        ? byTurn
        : latestRequestHeaderNullTurnIdx;
  }

  void _adjustDeniedApproval(int? turnIndex, int delta) {
    if (turnIndex == null) {
      deniedApprovalsNullTurn = (deniedApprovalsNullTurn + delta).clamp(
        0,
        1 << 30,
      );
    } else {
      final next = (deniedApprovalsByTurn[turnIndex] ?? 0) + delta;
      if (next <= 0) {
        deniedApprovalsByTurn.remove(turnIndex);
      } else {
        deniedApprovalsByTurn[turnIndex] = next;
      }
    }
  }
}

/// Pure deterministic event-to-view projection (zero Flutter/IO dependencies).
///
/// Trust-by-turn map is keyed by kernel turn number (`turn/start.data.turn`,
/// 1-based in the kernel). `startsSeries` reflects whether any request/header
/// in the turn started a new cache series; `seriesReason` preserves the most
/// recent series-switch reason. `revertTargetSeq` equals the turn's first event
/// seq (`startSeq`) so rollback targets revert before the turn's work.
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
    Map<int, TurnTrustStats> existingTrustByTurn = const {},
    List<PlanStep> existingPlanSteps = const [],
    GoalEntity? existingGoal,
    EventProjectorIndex? index,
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
    var nextPlanSteps = List<PlanStep>.from(existingPlanSteps);
    var nextGoal = existingGoal;
    var refreshAux = false;
    var notifyUser = false;
    final added = <TimelineCard>[];
    final baseCards = existingCards is _PersistentCardList
        ? existingCards
        : _PersistentCardList.fromList(existingCards);
    final merged = baseCards.mutate();
    final idxState = index ?? EventProjectorIndex();
    if (!idxState.isSyncedWith(existingCards)) {
      idxState.clear();
      idxState._rebuildCount++;
      for (var i = 0; i < merged.length; i++) {
        idxState.indexCard(merged[i], i);
      }
    }
    final callIndex = idxState.callIndex;
    final runningToolIndices = idxState.runningToolIndices;
    final effectCardIndex = idxState.effectCardIndex;
    final approvalCardIndex = idxState.approvalCardIndex;
    final subagentAuditIndex = idxState.subagentAuditIndex;
    final observedAuditIdxByTurn = idxState.observedAuditIdxByTurn;

    final nextTrust = <int, TurnTrustStats>{...existingTrustByTurn};
    final turnStartTimes = <int, int>{};
    final toolCallTimes = <String, int>{};
    final effectStartTimes = <String, int>{};
    final effectKinds = <String, String>{};
    final lastEffectUsageSig = <int, String>{};
    final observedPathsByTurn = <int, Set<String>>{};
    final baseObservedCounts = <int, int>{};

    TurnTrustStats trustFor(int turnIdx) =>
        nextTrust[turnIdx] ?? TurnTrustStats(turnIndex: turnIdx);

    void putTrust(int turnIdx, TurnTrustStats stats) {
      nextTrust[turnIdx] = stats;
    }

    void appendCard(TimelineCard card) {
      added.add(card);
      final idx = merged.length;
      merged.add(card);
      idxState.indexCard(card, idx);
    }

    void upsertAuditByEffectId(TimelineCard card) {
      final key = card.callId ?? 'seq:${card.seq}';
      final idx = effectCardIndex[key];
      if (idx != null) {
        merged[idx] = card.copyWith(seq: merged[idx].seq);
        added.removeWhere((c) => c.seq == merged[idx].seq && c.callId == key);
        return;
      }
      effectCardIndex[key] = merged.length;
      appendCard(card);
    }

    String appendTraceLine(String? current, String line) {
      if (current == null || current.isEmpty) return line;
      return '$current\n$line';
    }

    void appendSubagentTrace({
      required String parentCallId,
      required String taskId,
      required int turnIdx,
      required int seq,
      required String line,
      String? auditStatus,
    }) {
      final parentIdx = callIndex[parentCallId];
      if (parentIdx != null && parentIdx < merged.length) {
        final prev = merged[parentIdx];
        merged[parentIdx] = prev.copyWith(
          subagentTrace: appendTraceLine(prev.subagentTrace, line),
          endSeq: seq,
        );
        return;
      }
      final cardKey = parentCallId.isNotEmpty ? parentCallId : taskId;
      if (cardKey.isEmpty) return;
      final idx = subagentAuditIndex[cardKey];
      if (idx != null && idx < merged.length) {
        final prev = merged[idx];
        merged[idx] = prev.copyWith(
          body: appendTraceLine(prev.body, line),
          subagentTrace: appendTraceLine(prev.subagentTrace, line),
          toolStatus: auditStatus ?? prev.toolStatus,
          endSeq: seq,
        );
        return;
      }
      subagentAuditIndex[cardKey] = merged.length;
      appendCard(
        TimelineCard(
          seq: seq,
          endSeq: seq,
          turnIndex: turnIdx,
          kind: TimelineCardKind.audit,
          title: 'subagent',
          body: line,
          subagentTrace: line,
          toolName: 'subagent',
          toolStatus: auditStatus,
          meta: 'subagent:$cardKey',
        ),
      );
    }

    String? findLastUserPrompt() => idxState.lastUserPrompt;

    var cursor = lastSeq;

    for (final ev in events) {
      if (ev.seq <= cursor) continue;
      cursor = ev.seq;
      final data = ev.data;

      switch (ev.type) {
        case 'turn/start':
          nextTurnRunning = true;
          nextTurn = (data['turn'] as num?)?.toInt() ?? (nextTurn + 1);
          turnStartTimes[nextTurn] = ev.time;
          final existingT = trustFor(nextTurn);
          putTrust(
            nextTurn,
            existingT.copyWith(
              startSeq: ev.seq,
              revertTargetSeq: ev.seq,
              endSeq: ev.seq,
            ),
          );
          appendCard(
            TimelineCard(
              seq: ev.seq,
              endSeq: ev.seq,
              turnIndex: nextTurn,
              kind: TimelineCardKind.system,
              title: 'turn/start',
              body: 'Turn $nextTurn started',
            ),
          );
        case 'turn/end':
        case 'turn/abort':
        case 'turn/aborted':
        case 'turn/cancel':
        case 'turn/cancelled':
        case 'turn/interrupted':
          nextTurnRunning = false;
          refreshAux = true;
          final endedTurn = (data['turn'] as num?)?.toInt() ?? nextTurn;
          final isAbort =
              ev.type != 'turn/end' ||
              (data['reason'] as String?) == 'interrupted' ||
              (data['reason'] as String?) == 'cancelled';
          final reason =
              (data['reason'] as String?) ??
              (isAbort ? 'interrupted' : 'completed');
          // Tools that never produced a result must never be reported as ok.
          if (runningToolIndices.isNotEmpty) {
            for (final i in runningToolIndices) {
              final prev = merged[i];
              merged[i] = prev.copyWith(
                toolStatus: 'interrupted',
                toolOutput:
                    prev.toolOutput ??
                    'Tool call interrupted before a result was received.',
              );
            }
            runningToolIndices.clear();
          }
          final prevTrust = trustFor(endedTurn);
          final startMs = turnStartTimes[endedTurn];
          final explicitDur = (data['durationMs'] as num?)?.toInt();
          final wallDur = (startMs != null && ev.time >= startMs)
              ? ev.time - startMs
              : null;
          putTrust(
            endedTurn,
            prevTrust.copyWith(
              durationMs: explicitDur ?? wallDur ?? prevTrust.durationMs,
              endSeq: ev.seq,
              endedAtMs: ev.time > 0 ? ev.time : prevTrust.endedAtMs,
              verifyStatus: reason == 'verify_failed'
                  ? 'failed'
                  : prevTrust.verifyStatus,
            ),
          );
          final deniedApprovals = idxState.deniedApprovalsForTurn(endedTurn);
          if (deniedApprovals > 0 &&
              (nextApproval == 'never' || deniedApprovals >= 2)) {
            appendCard(
              TimelineCard(
                seq: ev.seq,
                endSeq: ev.seq,
                turnIndex: endedTurn,
                kind: TimelineCardKind.error,
                title: 'approval_blocked',
                body:
                    'approval_blocked:${nextApproval.isEmpty ? 'ask' : nextApproval}:$deniedApprovals',
                errorCode: 'APPROVAL_BLOCKED',
                rawPrompt: findLastUserPrompt(),
              ),
            );
          }
          if (reason == 'verify_failed') {
            appendCard(
              TimelineCard(
                seq: ev.seq,
                endSeq: ev.seq,
                turnIndex: endedTurn,
                kind: TimelineCardKind.error,
                title: 'verify_failed',
                body: 'Verification failed after retry budget was exhausted; this turn was not marked completed.',
                errorCode: 'VERIFY_FAILED',
                rawPrompt: findLastUserPrompt(),
              ),
            );
          }
          appendCard(
            TimelineCard(
              seq: ev.seq,
              endSeq: ev.seq,
              turnIndex: endedTurn,
              kind: TimelineCardKind.system,
              title: ev.type == 'turn/end' ? 'turn/end' : ev.type,
              body: reason,
              meta: nextPreSnapId != null ? 'snap:$nextPreSnapId' : null,
            ),
          );
        case 'step/start':
          nextStep = (data['step'] as num?)?.toInt() ?? nextStep;
          if (data['turn'] is num) {
            nextTurn = (data['turn'] as num).toInt();
          }
        case 'request/header':
          final startsSeries = data['startsSeries'] == true;
          final reason = data['reason'] as String?;
          final changeReason = (data['changeReason'] as String?)?.trim();
          final headerMap = data['header'] is Map
              ? Map<String, dynamic>.from(data['header'] as Map)
              : null;
          final configMap = headerMap?['config'] is Map
              ? Map<String, dynamic>.from(headerMap!['config'] as Map)
              : null;
          final headerModel =
              (data['model'] as String?) ?? (configMap?['model'] as String?);
          final turnIdx = (data['turn'] as num?)?.toInt() ?? nextTurn;
          final prevT = trustFor(turnIdx);
          final resolvedSeriesReason =
              (changeReason != null && changeReason.isNotEmpty)
              ? changeReason
              : (reason ?? 'series');
          putTrust(
            turnIdx,
            prevT.copyWith(
              model: (headerModel != null && headerModel.isNotEmpty)
                  ? headerModel
                  : prevT.model,
              seriesReason: (startsSeries && resolvedSeriesReason.isNotEmpty)
                  ? resolvedSeriesReason
                  : (prevT.seriesReason ?? resolvedSeriesReason),
              startsSeries: prevT.startsSeries || startsSeries,
            ),
          );
          if (startsSeries) {
            final seriesId =
                (data['seriesId'] as String?) ??
                (headerMap?['headerId'] as String?) ??
                '';
            final label = seriesId.isNotEmpty && data['seriesId'] != null
                ? 'cache series $seriesId ($resolvedSeriesReason)'
                : 'cache series reset ($resolvedSeriesReason)';
            appendCard(
              TimelineCard(
                seq: ev.seq,
                endSeq: ev.seq,
                turnIndex: turnIdx,
                kind: TimelineCardKind.audit,
                title: 'request/header',
                body: label,
                model: headerModel,
                seriesReason: resolvedSeriesReason,
              ),
            );
          }
        case 'user/message':
          final display = data['displayText'];
          final textVal = data['text'];
          final contentText = _extractContentText(data['content']);
          final nestedMsg = data['message'] is Map
              ? _extractContentText((data['message'] as Map)['content'])
              : '';
          final body = display is String
              ? display
              : (textVal is String
                    ? textVal
                    : (contentText.isNotEmpty ? contentText : nestedMsg));
          final turnIdx = (data['turn'] as num?)?.toInt() ?? nextTurn;
          final imgs = data['imagePaths'] is List
              ? (data['imagePaths'] as List).map((e) => '$e').toList()
              : null;
          // Multimodal attachment blocks carry a light blobHash reference.
          final blobRefs = _extractAttachmentBlobs(data['content']);
          final source = data['source'];
          final sourceKind = source is Map ? source['kind'] : null;
          if (sourceKind == 'policy-notice') {
            appendCard(
              TimelineCard(
                seq: ev.seq,
                endSeq: ev.seq,
                turnIndex: turnIdx,
                kind: TimelineCardKind.system,
                title: 'policy-notice',
                body: body,
              ),
            );
          } else if (sourceKind == 'plan-approve') {
            appendCard(
              TimelineCard(
                seq: ev.seq,
                endSeq: ev.seq,
                turnIndex: turnIdx,
                kind: TimelineCardKind.system,
                title: 'plan-approved',
                body: '',
              ),
            );
          } else {
            appendCard(
              TimelineCard(
                seq: ev.seq,
                endSeq: ev.seq,
                turnIndex: turnIdx,
                kind: TimelineCardKind.user,
                title: 'user',
                body: body,
                rawPrompt: body,
                imagePaths: imgs,
                attachmentBlobs: blobRefs.isEmpty ? null : blobRefs,
              ),
            );
          }
        case 'assistant/message':
          refreshAux = true;
          final turnIdx = (data['turn'] as num?)?.toInt() ?? nextTurn;
          final msgObj = data['message'];
          String? msgModel;
          if (msgObj is Map && msgObj['model'] is String) {
            msgModel = msgObj['model'] as String;
          }
          final usage = data['usage'] is Map
              ? Map<String, dynamic>.from(data['usage'] as Map)
              : null;
          var cardInTokens =
              (usage?['inputTokens'] as num?)?.toInt() ??
              (usage?['input'] as num?)?.toInt();
          var cardOutTokens =
              (usage?['outputTokens'] as num?)?.toInt() ??
              (usage?['output'] as num?)?.toInt();
          var cardCacheTokens =
              (usage?['cacheReadTokens'] as num?)?.toInt() ??
              (usage?['cacheRead'] as num?)?.toInt();
          final cardDur =
              (usage?['durationMs'] as num?)?.toInt() ??
              (data['durationMs'] as num?)?.toInt();
          final costMap = data['cost'] is Map ? data['cost'] as Map : null;
          final costUsd =
              (data['costUsd'] as num?)?.toDouble() ??
              (usage?['costUsd'] as num?)?.toDouble() ??
              (costMap?['totalUsd'] as num?)?.toDouble();

          final prevT = trustFor(turnIdx);
          var nextIn = prevT.inputTokens;
          var nextOut = prevT.outputTokens;
          var nextCache = prevT.cacheReadTokens;
          var nextDur = prevT.durationMs;

          if (usage != null) {
            final usageSig = '$cardInTokens:$cardOutTokens:$cardCacheTokens';
            final dupFromEffect =
                lastEffectUsageSig.remove(turnIdx) == usageSig;
            if (!dupFromEffect) {
              if (cardInTokens != null) nextIn = (nextIn ?? 0) + cardInTokens;
              if (cardOutTokens != null) {
                nextOut = (nextOut ?? 0) + cardOutTokens;
              }
              if (cardCacheTokens != null) {
                nextCache = (nextCache ?? 0) + cardCacheTokens;
              }
              if (cardDur != null) nextDur = (nextDur ?? 0) + cardDur;
            }
          }
          final effectiveModel = (msgModel != null && msgModel.isNotEmpty)
              ? msgModel
              : (prevT.model ?? (nextModel.isNotEmpty ? nextModel : null));
          final totalIn = nextIn ?? 0;
          final cacheKnown = nextCache != null;
          final hitPct = cacheKnown && totalIn > 0
              ? ((nextCache / totalIn) * 100).clamp(0.0, 100.0)
              : null;

          putTrust(
            turnIdx,
            prevT.copyWith(
              model: effectiveModel,
              inputTokens: nextIn,
              outputTokens: nextOut,
              cacheReadTokens: nextCache,
              cacheHitPercent: hitPct ?? prevT.cacheHitPercent,
              durationMs: nextDur,
              costUsd: costUsd ?? prevT.costUsd,
              endSeq: ev.seq,
            ),
          );
          if (usage != null && cardInTokens != null && cardInTokens > 0) {
            final headerIdx = idxState.latestRequestHeaderIdxForTurn(turnIdx);
            if (headerIdx >= 0 && headerIdx < merged.length) {
              final candidate = merged[headerIdx];
              if (candidate.inputTokens == null) {
                final firstCachePct = cardCacheTokens != null
                    ? ((cardCacheTokens / cardInTokens) * 100).clamp(0.0, 100.0)
                    : null;
                merged[headerIdx] = candidate.copyWith(
                  inputTokens: cardInTokens,
                  outputTokens: cardOutTokens,
                  cacheReadTokens: cardCacheTokens,
                  cacheHitPercent: firstCachePct,
                  durationMs: cardDur,
                );
              }
            }
          }

          final promptForTurn = findLastUserPrompt();
          final effectiveCache = usage != null
              ? (nextCache)
              : prevT.cacheReadTokens;

          void appendAssistant(TimelineCard card) {
            appendCard(
              card.copyWith(
                turnIndex: turnIdx,
                model: effectiveModel,
                inputTokens: cardInTokens ?? nextIn,
                outputTokens: cardOutTokens ?? nextOut,
                cacheReadTokens: cardCacheTokens ?? effectiveCache,
                cacheHitPercent: hitPct,
                durationMs: cardDur,
                costUsd: costUsd,
                snapshotId: nextPreSnapId,
                seriesReason: prevT.seriesReason,
                rawPrompt: promptForTurn,
              ),
            );
          }

          if (msgObj is Map) {
            final content = msgObj['content'];
            if (content is String && content.isNotEmpty) {
              appendAssistant(
                TimelineCard(
                  seq: ev.seq,
                  endSeq: ev.seq,
                  kind: TimelineCardKind.assistant,
                  title: 'assistant',
                  body: content,
                ),
              );
            } else {
              final reasoning = _extractTypedBlocks(
                content,
                'reasoning',
                'thinking',
              );
              if (reasoning.isNotEmpty) {
                appendAssistant(
                  TimelineCard(
                    seq: ev.seq,
                    endSeq: ev.seq,
                    kind: TimelineCardKind.reasoning,
                    title: 'reasoning',
                    body: reasoning,
                  ),
                );
              }
              final text = _extractTypedBlocks(content, 'text', 'text');
              if (text.isNotEmpty) {
                appendAssistant(
                  TimelineCard(
                    seq: ev.seq,
                    endSeq: ev.seq,
                    kind: TimelineCardKind.assistant,
                    title: 'assistant',
                    body: text,
                  ),
                );
              }
            }
          } else if (data['content'] is String &&
              (data['content'] as String).isNotEmpty) {
            appendAssistant(
              TimelineCard(
                seq: ev.seq,
                endSeq: ev.seq,
                kind: TimelineCardKind.assistant,
                title: 'assistant',
                body: data['content'] as String,
              ),
            );
          } else if (usage != null) {
            // Token-only update still attaches metrics to the latest assistant card
            // of this turn if present so Trust Bar fields stay current.
            final assistantIdx = idxState.latestAssistantIdxByTurn[turnIdx];
            if (assistantIdx != null && assistantIdx < merged.length) {
              merged[assistantIdx] = merged[assistantIdx].copyWith(
                inputTokens: nextIn,
                outputTokens: nextOut,
                cacheReadTokens: nextCache,
                cacheHitPercent: hitPct,
                durationMs: nextDur,
                endSeq: ev.seq,
              );
            }
          }
          cardInTokens = null;
          cardOutTokens = null;
          cardCacheTokens = null;
        case 'assistant/attempt':
          final failure = data['failure'];
          final code = failure is Map ? failure['code'] as String? : null;
          appendCard(
            TimelineCard(
              seq: ev.seq,
              endSeq: ev.seq,
              turnIndex: (data['turn'] as num?)?.toInt() ?? nextTurn,
              kind: TimelineCardKind.error,
              title: 'assistant/attempt',
              body: _formatAttemptFailure(data),
              errorCode: code,
              rawPrompt: findLastUserPrompt(),
            ),
          );
        case 'tool/call':
          final name = (data['name'] as String?) ?? 'tool';
          final args = (data['argumentsRaw'] as String?) ?? jsonEncode(data);
          final callId = _extractCallId(data);
          final turnIdx = (data['turn'] as num?)?.toInt() ?? nextTurn;
          if (callId != null) toolCallTimes[callId] = ev.time;
          appendCard(
            TimelineCard(
              seq: ev.seq,
              endSeq: ev.seq,
              turnIndex: turnIdx,
              kind: TimelineCardKind.tool,
              title: 'tool: $name',
              body: args,
              callId: callId,
              toolName: name,
              toolArgs: args,
              toolStatus: 'running',
              meta: _summarizeToolArgs(name, args),
            ),
          );
        case 'tool/result':
          final msg = data['message'];
          final isErr =
              (msg is Map && msg['isError'] == true) ||
              (data['message'] is Map &&
                  (data['message'] as Map)['isError'] == true) ||
              data['isError'] == true ||
              data['error'] != null;
          final text = msg is Map ? _extractContentText(msg['content']) : '';
          final resultBody = text.isNotEmpty
              ? text
              : const JsonEncoder.withIndent('  ').convert(data);
          final callId =
              _extractCallId(data) ??
              (msg is Map
                  ? _extractCallId(Map<String, dynamic>.from(msg))
                  : null);
          final existingIdx = callId != null ? callIndex[callId] : null;
          final durMs =
              (data['durationMs'] as num?)?.toInt() ??
              (msg is Map ? (msg['durationMs'] as num?)?.toInt() : null) ??
              (callId != null &&
                      toolCallTimes.containsKey(callId) &&
                      ev.time >= toolCallTimes[callId]!
                  ? ev.time - toolCallTimes[callId]!
                  : null);
          if (existingIdx != null) {
            final prev = merged[existingIdx];
            merged[existingIdx] = prev.copyWith(
              toolOutput: resultBody,
              toolStatus: isErr ? 'error' : 'ok',
              body: resultBody,
              durationMs: durMs,
              endSeq: ev.seq,
            );
            runningToolIndices.remove(existingIdx);
          } else {
            appendCard(
              TimelineCard(
                seq: ev.seq,
                endSeq: ev.seq,
                turnIndex: (data['turn'] as num?)?.toInt() ?? nextTurn,
                kind: TimelineCardKind.tool,
                title: isErr ? 'tool/result (error)' : 'tool/result',
                body: resultBody,
                callId: callId,
                toolOutput: resultBody,
                toolStatus: isErr ? 'error' : 'ok',
                durationMs: durMs,
              ),
            );
          }
        case 'subagent/started':
          final parentCallId = (data['parentCallId'] as String?) ?? '';
          final taskId = (data['taskId'] as String?) ?? '';
          final mode = (data['mode'] as String?) ?? 'read';
          final maxSteps = (data['maxSteps'] as num?)?.toInt();
          final task = _shortProjectionText(
            ((data['task'] as String?) ?? '').trim().replaceAll('\n', ' '),
            180,
          );
          final turnIdx = (data['turn'] as num?)?.toInt() ?? nextTurn;
          final details = <String>[
            mode,
            if (maxSteps != null) 'max $maxSteps',
          ].join(' · ');
          appendSubagentTrace(
            parentCallId: parentCallId,
            taskId: taskId,
            turnIdx: turnIdx,
            seq: ev.seq,
            line:
                '↳ subagent started ($details)'
                '${task.isNotEmpty ? ': $task' : ''}',
          );
        case 'subagent/step':
          final parentCallId = (data['parentCallId'] as String?) ?? '';
          final taskId = (data['taskId'] as String?) ?? '';
          final childStep = (data['step'] as num?)?.toInt();
          final finishReason = (data['finishReason'] as String?) ?? '';
          final toolCount = (data['toolCallCount'] as num?)?.toInt() ?? 0;
          final text = _shortProjectionText(
            ((data['text'] as String?) ?? '').trim().replaceAll('\n', ' '),
            200,
          );
          final turnIdx = (data['turn'] as num?)?.toInt() ?? nextTurn;
          final parts = <String>[
            'step ${childStep ?? '?'}',
            if (finishReason.isNotEmpty) finishReason,
            if (toolCount > 0) '$toolCount tool${toolCount == 1 ? '' : 's'}',
            if (text.isNotEmpty) text,
          ];
          appendSubagentTrace(
            parentCallId: parentCallId,
            taskId: taskId,
            turnIdx: turnIdx,
            seq: ev.seq,
            line: '  ${parts.join(' · ')}',
          );
        case 'subagent/tool-call':
          final parentCallId = (data['parentCallId'] as String?) ?? '';
          final taskId = (data['taskId'] as String?) ?? '';
          final childStep = (data['step'] as num?)?.toInt();
          final name = (data['name'] as String?) ?? 'tool';
          final argumentsRaw = (data['argumentsRaw'] as String?) ?? '';
          final summary = _summarizeToolArgs(name, argumentsRaw);
          final turnIdx = (data['turn'] as num?)?.toInt() ?? nextTurn;
          appendSubagentTrace(
            parentCallId: parentCallId,
            taskId: taskId,
            turnIdx: turnIdx,
            seq: ev.seq,
            line:
                '  ${childStep ?? '?'} → $name'
                '${summary != null ? ' ($summary)' : ''}',
          );
        case 'subagent/tool-result':
          final parentCallId = (data['parentCallId'] as String?) ?? '';
          final taskId = (data['taskId'] as String?) ?? '';
          final childStep = (data['step'] as num?)?.toInt();
          final name = (data['name'] as String?) ?? 'tool';
          final isOk = data['ok'] == true;
          final failureCode = (data['failureCode'] as String?) ?? '';
          final text = _shortProjectionText(
            ((data['text'] as String?) ?? '').trim().replaceAll('\n', ' '),
            200,
          );
          final turnIdx = (data['turn'] as num?)?.toInt() ?? nextTurn;
          final status = isOk
              ? 'ok'
              : 'error${failureCode.isNotEmpty ? ' [$failureCode]' : ''}';
          appendSubagentTrace(
            parentCallId: parentCallId,
            taskId: taskId,
            turnIdx: turnIdx,
            seq: ev.seq,
            line:
                '  ${childStep ?? '?'} ← $name $status'
                '${text.isNotEmpty ? ': $text' : ''}',
          );
        case 'subagent/completed':
          final parentCallId = (data['parentCallId'] as String?) ?? '';
          final taskId = (data['taskId'] as String?) ?? '';
          final mode = (data['mode'] as String?) ?? '';
          final isOk = data['ok'] == true;
          final code = (data['code'] as String?) ?? '';
          final steps = (data['steps'] as num?)?.toInt();
          final summary = _shortProjectionText(
            ((data['summary'] as String?) ?? '').trim().replaceAll('\n', ' '),
            200,
          );
          final turnIdx = (data['turn'] as num?)?.toInt() ?? nextTurn;
          final parts = <String>[
            'subagent ${isOk ? 'completed' : 'failed'}',
            if (mode.isNotEmpty) mode,
            if (steps != null) '$steps step${steps == 1 ? '' : 's'}',
            if (!isOk && code.isNotEmpty) code,
          ];
          appendSubagentTrace(
            parentCallId: parentCallId,
            taskId: taskId,
            turnIdx: turnIdx,
            seq: ev.seq,
            line:
                '  ${isOk ? '✓' : '✗'} ${parts.join(' · ')}'
                '${summary.isNotEmpty ? '\n    $summary' : ''}',
            auditStatus: isOk ? 'ok' : 'error',
          );
        case 'effect/intent':
          final effectId =
              (data['effectId'] as String?) ??
              (data['id'] as String?) ??
              'effect-${ev.seq}';
          final kind = (data['kind'] as String?) ?? 'Effect';
          effectKinds[effectId] = kind;
          effectStartTimes[effectId] = ev.time;
          final cap = data['capability'] is Map
              ? Map<String, dynamic>.from(data['capability'] as Map)
              : null;
          final resource =
              (cap?['resource'] as String?) ??
              (cap?['target'] as String?) ??
              (data['resource'] as String?) ??
              '';
          final capKind = (cap?['kind'] as String?) ?? '';
          final isWrite = cap?['write'] == true;
          final mode = (data['mode'] as String?) ?? '';
          final toolCallId = data['callId'] as String?;
          final summaryParts = <String>[
            if (capKind.isNotEmpty) capKind,
            if (resource.isNotEmpty) resource,
            if (isWrite)
              'write'
            else if (cap != null && kind != 'LLMCall')
              'read',
            if (mode.isNotEmpty) mode,
          ];
          final summaryBody = summaryParts.isNotEmpty
              ? summaryParts.join(' · ')
              : (toolCallId != null ? 'call: $toolCallId' : kind);
          final turnIdx = (data['turn'] as num?)?.toInt() ?? nextTurn;
          putTrust(
            turnIdx,
            trustFor(turnIdx).copyWith(
              effectCount: trustFor(turnIdx).effectCount + 1,
              endSeq: ev.seq,
            ),
          );
          upsertAuditByEffectId(
            TimelineCard(
              seq: ev.seq,
              endSeq: ev.seq,
              turnIndex: turnIdx,
              kind: TimelineCardKind.audit,
              title: 'effect/$kind',
              body: summaryBody,
              callId: effectId,
              toolName: kind,
              toolArgs: cap != null ? jsonEncode(cap) : null,
              toolStatus: 'running',
              meta: toolCallId != null ? 'toolCall:$toolCallId' : resource,
            ),
          );
        case 'effect/outcome':
          final effectId = (data['effectId'] as String?) ?? '';
          final rawStatus = (data['status'] as String?) ?? 'ok';
          final status = switch (rawStatus) {
            'ok' || 'simulated' || 'replayed' => 'ok',
            'error' || 'failed' => 'error',
            'interrupted' ||
            'cancelled' ||
            'aborted' ||
            'not_applied' => 'interrupted',
            _ => 'ok',
          };
          final errMap = data['error'] is Map
              ? Map<String, dynamic>.from(data['error'] as Map)
              : null;
          final errCode = errMap?['code'] as String?;
          final errMsg = errMap?['message'] as String?;
          final kind =
              effectKinds[effectId] ?? (data['kind'] as String?) ?? 'Effect';
          final usage = data['usage'] is Map
              ? Map<String, dynamic>.from(data['usage'] as Map)
              : null;
          final outDur =
              (data['durationMs'] as num?)?.toInt() ??
              (usage?['durationMs'] as num?)?.toInt() ??
              (effectStartTimes.containsKey(effectId) &&
                      ev.time >= effectStartTimes[effectId]!
                  ? ev.time - effectStartTimes[effectId]!
                  : null);
          if (usage != null) {
            final turnIdx = (data['turn'] as num?)?.toInt() ?? nextTurn;
            final inT = (usage['inputTokens'] as num?)?.toInt();
            final outT = (usage['outputTokens'] as num?)?.toInt();
            final crT = (usage['cacheReadTokens'] as num?)?.toInt();
            final prevT = trustFor(turnIdx);
            final nextIn = inT != null
                ? (prevT.inputTokens ?? 0) + inT
                : prevT.inputTokens;
            final nextOut = outT != null
                ? (prevT.outputTokens ?? 0) + outT
                : prevT.outputTokens;
            final nextCache = crT != null
                ? (prevT.cacheReadTokens ?? 0) + crT
                : prevT.cacheReadTokens;
            final hitPct = (nextIn ?? 0) > 0
                ? (((nextCache ?? 0) / nextIn!) * 100).clamp(0.0, 100.0)
                : null;
            putTrust(
              turnIdx,
              prevT.copyWith(
                inputTokens: nextIn,
                outputTokens: nextOut,
                cacheReadTokens: nextCache,
                cacheHitPercent: hitPct ?? prevT.cacheHitPercent,
                endSeq: ev.seq,
              ),
            );
            lastEffectUsageSig[turnIdx] = '$inT:$outT:$crT';
          }
          if (effectId.isNotEmpty) {
            final turnIdx = (data['turn'] as num?)?.toInt() ?? nextTurn;
            if (effectId.startsWith('eff_verify_')) {
              final prevT = trustFor(turnIdx);
              if (status == 'ok') {
                putTrust(turnIdx, prevT.copyWith(verifyStatus: 'passed'));
              } else if (errCode == 'VERIFY_FAILED' ||
                  errCode == 'VERIFY_TIMEOUT') {
                putTrust(turnIdx, prevT.copyWith(verifyStatus: 'failed'));
              }
            } else if (status == 'ok' &&
                (kind == 'FsWrite' || kind == 'FsPatch' || kind == 'FsEdit')) {
              final prevT = trustFor(turnIdx);
              if (prevT.verifyStatus == 'passed') {
                putTrust(turnIdx, prevT.copyWith(verifyStatus: 'stale'));
              }
            }
            final outcomeLine = errMsg != null && errMsg.isNotEmpty
                ? '$rawStatus: $errMsg'
                : (rawStatus == 'ok' ? 'ok' : rawStatus);
            final idx = effectCardIndex[effectId];
            if (idx != null) {
              final prev = merged[idx];
              merged[idx] = prev.copyWith(
                body: '${prev.body}\n→ $outcomeLine',
                toolStatus: status,
                toolOutput: outcomeLine,
                durationMs: outDur,
                errorCode: errCode,
                endSeq: ev.seq,
              );
            } else {
              effectCardIndex[effectId] = merged.length;
              appendCard(
                TimelineCard(
                  seq: ev.seq,
                  endSeq: ev.seq,
                  turnIndex: turnIdx,
                  kind: TimelineCardKind.audit,
                  title: 'effect/$kind',
                  body: outcomeLine,
                  callId: effectId,
                  toolName: kind,
                  toolStatus: status,
                  toolOutput: outcomeLine,
                  durationMs: outDur,
                  errorCode: errCode,
                ),
              );
            }
          }
        case 'fs/observed':
          final turnIdx = (data['turn'] as num?)?.toInt() ?? nextTurn;
          final paths = observedPathsByTurn.putIfAbsent(
            turnIdx,
            () => <String>{},
          );
          baseObservedCounts.putIfAbsent(
            turnIdx,
            () => trustFor(turnIdx).observedFileCount,
          );
          final singlePath =
              data['path'] as String? ?? data['resource'] as String?;
          if (singlePath != null && singlePath.isNotEmpty) {
            paths.add(singlePath);
          }
          for (final listKey in ['paths', 'files']) {
            final rawList = data[listKey];
            if (rawList is List) {
              for (final p in rawList) {
                if (p is String && p.isNotEmpty) paths.add(p);
              }
            }
          }
          if (paths.isEmpty ||
              (singlePath == null &&
                  data['paths'] == null &&
                  data['files'] == null)) {
            paths.add('seq:${ev.seq}');
          }
          final count = baseObservedCounts[turnIdx]! + paths.length;
          putTrust(
            turnIdx,
            trustFor(turnIdx)
                .copyWith(observedFileCount: count, endSeq: ev.seq),
          );
          final sample = paths.take(3).join(', ');
          final summaryBody =
              '$count file${count == 1 ? '' : 's'} observed'
              '${sample.isNotEmpty ? ' ($sample${paths.length > 3 ? ', …' : ''})' : ''}';
          final obsIdx = observedAuditIdxByTurn[turnIdx];
          if (obsIdx != null &&
              obsIdx < merged.length &&
              merged[obsIdx].title == 'fs/observed') {
            merged[obsIdx] = merged[obsIdx].copyWith(
              body: summaryBody,
              endSeq: ev.seq,
            );
          } else {
            observedAuditIdxByTurn[turnIdx] = merged.length;
            appendCard(
              TimelineCard(
                seq: ev.seq,
                endSeq: ev.seq,
                turnIndex: turnIdx,
                kind: TimelineCardKind.audit,
                title: 'fs/observed',
                body: summaryBody,
                toolStatus: 'ok',
                meta: 'fs-observed-turn-$turnIdx',
              ),
            );
          }
        case 'control/applied':
          final control = (data['control'] as String?) ?? 'control';
          final outcome = (data['outcome'] as String?) ?? '';
          final presetVal = data['preset'] as String?;
          final approvalVal = data['approval'] as String?;
          final routeVal =
              (data['route'] as String?) ?? (data['model'] as String?);
          if (presetVal != null && presetVal.isNotEmpty) nextPreset = presetVal;
          if (approvalVal != null && approvalVal.isNotEmpty) {
            nextApproval = approvalVal;
          }
          if (routeVal != null && routeVal.isNotEmpty) nextModel = routeVal;
          final details = <String>[
            if (presetVal != null && presetVal.isNotEmpty) 'preset=$presetVal',
            if (approvalVal != null && approvalVal.isNotEmpty)
              'approval=$approvalVal',
            if (routeVal != null && routeVal.isNotEmpty) 'route=$routeVal',
          ];
          final summary = [
            '$control applied${outcome.isNotEmpty ? ': $outcome' : ''}',
            if (details.isNotEmpty) details.join(' · '),
          ].join(' — ');
          appendCard(
            TimelineCard(
              seq: ev.seq,
              endSeq: ev.seq,
              turnIndex: (data['turn'] as num?)?.toInt() ?? nextTurn,
              kind: TimelineCardKind.system,
              title: 'control/applied',
              body: summary,
              meta: (presetVal != null && presetVal.isNotEmpty)
                  ? presetVal
                  : (data['mode'] as String?) ?? control,
            ),
          );
        case 'policy/set':
          refreshAux = true;
          final key = data['key'] as String?;
          final val = data['value'] as String?;
          if (key == 'preset' && val != null && val.isNotEmpty) {
            nextPreset = val;
          }
          if (key == 'approval' && val != null && val.isNotEmpty) {
            nextApproval = val;
          }
          if (key == 'route' && val != null && val.isNotEmpty) nextModel = val;
        case 'permission/rule-added':
        case 'permission/rule-removed':
          refreshAux = true;
        case 'compaction/applied':
        case 'compaction/summary':
          final strategy = (data['strategy'] as String?) ?? '';
          final fallbackReason =
              (data['fallbackReason'] as String?)?.trim() ?? '';
          final replacedRaw = data['replacedSeqs'];
          final replacedCount = replacedRaw is List ? replacedRaw.length : 0;
          final beforeTokens = (data['beforeTokens'] as num?)?.toInt();
          final windowTokens = (data['contextWindow'] as num?)?.toInt();
          final usedModel = (data['usedModel'] as String?)?.trim() ?? '';
          final durationMs = (data['durationMs'] as num?)?.toInt();
          final compactionSummary = (data['summary'] as String?)?.trim() ?? '';
          final details = <String>[
            if (beforeTokens != null &&
                beforeTokens > 0 &&
                windowTokens != null &&
                windowTokens > 0)
              '${_formatCompactTokens(beforeTokens)}/${_formatCompactTokens(windowTokens)} tok',
            if (replacedCount > 0) '$replacedCount entries',
            if (durationMs != null && durationMs > 0)
              durationMs < 1000
                  ? '${durationMs}ms'
                  : '${(durationMs / 1000).toStringAsFixed(1)}s',
            if (usedModel.isNotEmpty) usedModel,
            if (fallbackReason.isNotEmpty)
              'fallback ${_shortProjectionText(fallbackReason, 90)}',
          ];
          final strategySuffix = strategy.isEmpty ? '' : ' ($strategy)';
          final detailsSuffix = details.isEmpty
              ? ''
              : ' · ${details.join(' · ')}';
          appendCard(
            TimelineCard(
              seq: ev.seq,
              endSeq: ev.seq,
              turnIndex: (data['turn'] as num?)?.toInt() ?? nextTurn,
              kind: TimelineCardKind.system,
              title: 'compaction',
              body: 'context compacted$strategySuffix$detailsSuffix',
              compactionSummary: compactionSummary.isEmpty
                  ? null
                  : compactionSummary,
            ),
          );
        case 'loop/tripped':
          final rule = (data['rule'] as String?)?.trim() ?? '';
          final detail = (data['detail'] as String?)?.trim() ?? '';
          final action = (data['action'] as String?)?.trim() ?? '';
          appendCard(
            TimelineCard(
              seq: ev.seq,
              endSeq: ev.seq,
              turnIndex: (data['turn'] as num?)?.toInt() ?? nextTurn,
              kind: TimelineCardKind.error,
              title: 'loop/tripped',
              body: detail.isNotEmpty ? detail : '$rule $action'.trim(),
              errorCode: rule.isEmpty ? null : rule,
              meta: action.isEmpty ? null : action,
              rawPrompt: findLastUserPrompt(),
            ),
          );
        case 'snapshot/created':
          refreshAux = true;
          if (data['phase'] == 'pre') {
            nextPreSnapSeq = ev.seq;
            final sid = data['snapshotId'] as String?;
            if (sid != null && sid.isNotEmpty) {
              nextPreSnapId = sid;
              final turnIdx =
                  (data['turn'] as num?)?.toInt() ??
                  (nextTurn > 0 ? nextTurn : 0);
              putTrust(turnIdx, trustFor(turnIdx).copyWith(snapshotId: sid));
            }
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
          final aid = data['approvalId'] as String?;
          final toolLabel =
              ((data['toolName'] as String?) ??
                      (data['action'] as String?) ??
                      (data['kind'] as String?) ??
                      '')
                  .trim();
          final resourceLabel = ((data['resource'] as String?) ?? '').trim();
          final approvalBody = [
            if (toolLabel.isNotEmpty) toolLabel,
            if (resourceLabel.isNotEmpty) resourceLabel,
          ].join(' · ');
          final card = TimelineCard(
            seq: ev.seq,
            endSeq: ev.seq,
            turnIndex: (data['turn'] as num?)?.toInt() ?? nextTurn,
            kind: TimelineCardKind.approval,
            title: 'approval/asked',
            body: approvalBody,
            callId: aid,
            toolStatus: 'pending',
          );
          if (aid != null && aid.isNotEmpty) {
            approvalCardIndex[aid] = merged.length;
          }
          appendCard(card);
        case 'approval/decided':
          refreshAux = true;
          final aid = data['approvalId'] as String?;
          final outcome = (data['outcome'] as String?) ?? '';
          if (aid != null && aid.isNotEmpty) {
            final idx = approvalCardIndex[aid];
            if (idx != null && idx < merged.length) {
              final prev = merged[idx];
              final resolvedStatus = outcome == 'allowed-once'
                  ? 'ok'
                  : outcome == 'rejected'
                  ? 'error'
                  : 'interrupted';
              idxState.updateApprovalStatus(
                turnIndex: prev.turnIndex,
                previousStatus: prev.toolStatus,
                newStatus: resolvedStatus,
              );
              merged[idx] = prev.copyWith(
                toolStatus: resolvedStatus,
                meta: outcome,
                endSeq: ev.seq,
              );
            }
          }
        case 'question/answered':
          refreshAux = true;
        case 'job/started':
          refreshAux = true;
          appendCard(
            TimelineCard(
              seq: ev.seq,
              endSeq: ev.seq,
              kind: TimelineCardKind.system,
              title: 'job/started',
              body: '${data['jobId'] ?? ''} (${data['kind'] ?? 'shell'})'
                  .trim(),
            ),
          );
        case 'job/exited':
          refreshAux = true;
          appendCard(
            TimelineCard(
              seq: ev.seq,
              endSeq: ev.seq,
              kind: TimelineCardKind.system,
              title: 'job/exited',
              body: '${data['jobId'] ?? ''} exit=${data['exitCode'] ?? '?'}'
                  .trim(),
            ),
          );
        case 'job/killed':
          refreshAux = true;
          appendCard(
            TimelineCard(
              seq: ev.seq,
              endSeq: ev.seq,
              kind: TimelineCardKind.system,
              title: 'job/killed',
              body: (data['jobId'] as String?) ?? '',
            ),
          );
        case 'question/asked':
          refreshAux = true;
          notifyUser = true;
          appendCard(
            TimelineCard(
              seq: ev.seq,
              endSeq: ev.seq,
              kind: TimelineCardKind.system,
              title: 'question/asked',
              body: _extractQuestionPrompt(data),
            ),
          );
        case 'todo/write':
        case 'todo/updated':
        case 'plan/updated':
          final rawList =
              (data['todos'] as List?) ??
              (data['items'] as List?) ??
              (data['steps'] as List?);
          if (rawList != null) {
            nextPlanSteps = rawList
                .whereType<Map<Object?, Object?>>()
                .map((m) => PlanStep.fromMap(Map<String, dynamic>.from(m)))
                .where((s) => s.title.isNotEmpty)
                .toList(growable: false);
            final explanation = ((data['explanation'] as String?) ?? '').trim();
            final done = nextPlanSteps.where((s) => s.isDone).length;
            final total = nextPlanSteps.length;
            final bodyLines = nextPlanSteps
                .map(
                  (s) =>
                      '- [${s.isDone ? 'x' : (s.status == 'in_progress' ? '>' : ' ')}] ${s.title}',
                )
                .join('\n');
            final planCard = TimelineCard(
              seq: ev.seq,
              endSeq: ev.seq,
              turnIndex: (data['turn'] as num?)?.toInt() ?? nextTurn,
              kind: TimelineCardKind.plan,
              title: 'Plan ($done/$total)',
              body: bodyLines,
              meta: explanation.isEmpty ? null : explanation,
            );
            if (idxState.planCardIdx >= 0 &&
                idxState.planCardIdx < merged.length) {
              final existingPlan = merged[idxState.planCardIdx];
              merged[idxState.planCardIdx] = planCard.copyWith(
                seq: existingPlan.seq,
              );
            } else {
              idxState.planCardIdx = merged.length;
              appendCard(planCard);
            }
          }
        case 'goal/updated':
          final goalText = ((data['goal'] as String?) ?? '').trim();
          final active = data['active'] == true;
          final paused = data['paused'] == true;
          final rounds =
              (data['rounds'] as num?)?.toInt() ?? nextGoal?.rounds ?? 0;
          final maxRounds =
              (data['maxRounds'] as num?)?.toInt() ?? nextGoal?.maxRounds ?? 0;
          final turnIdx = (data['turn'] as num?)?.toInt() ?? nextTurn;
          if (!active && goalText.isEmpty) {
            nextGoal = null;
          } else {
            nextGoal = GoalEntity(
              text: goalText,
              active: active,
              paused: paused,
              rounds: rounds,
              maxRounds: maxRounds,
              turn: turnIdx,
            );
          }
      }

      // Keep per-turn seq bounds current for Fork upToSeq and rollback targets.
      final touchTurn = (data['turn'] as num?)?.toInt() ?? nextTurn;
      if (touchTurn != 0 || nextTrust.containsKey(touchTurn)) {
        final t = trustFor(touchTurn);
        putTrust(
          touchTurn,
          t.copyWith(
            startSeq: t.startSeq ?? ev.seq,
            revertTargetSeq: t.revertTargetSeq ?? ev.seq,
            endSeq: ev.seq,
          ),
        );
      }
    }

    final finalCards = merged.toImmutable();
    idxState.bindTo(finalCards);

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
      updatedCards: finalCards,
      refreshAux: refreshAux,
      notifyUser: notifyUser,
      trustByTurn: nextTrust,
      planSteps: nextPlanSteps,
      goal: nextGoal,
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
        for (final key in [
          'path',
          'file',
          'command',
          'cmd',
          'query',
          'url',
          'name',
        ]) {
          final v = decoded[key];
          if (v is String && v.trim().isNotEmpty) {
            final clean = v.trim().replaceAll('\n', ' ');
            return clean.length > 64 ? '${clean.substring(0, 61)}...' : clean;
          }
        }
      }
    } catch (_) {
      // Non-JSON or unexpected tool args payload; omit summary subtitle.
    }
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

  static String _formatCompactTokens(int value) {
    if (value >= 1000000) {
      final millions = value / 1000000;
      return '${millions == millions.roundToDouble() ? millions.toStringAsFixed(0) : millions.toStringAsFixed(1)}M';
    }
    if (value >= 1000) {
      final thousands = value / 1000;
      return '${thousands == thousands.roundToDouble() ? thousands.toStringAsFixed(0) : thousands.toStringAsFixed(1)}k';
    }
    return '$value';
  }

  static String _shortProjectionText(String value, int maxChars) {
    final normalized = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.length <= maxChars) {
      return normalized;
    }
    return '${normalized.substring(0, maxChars - 1)}…';
  }

  static String _extractQuestionPrompt(Map<String, dynamic> data) {
    final direct = (data['prompt'] as String?) ?? (data['question'] as String?);
    if (direct != null && direct.trim().isNotEmpty) return direct.trim();
    final rawQuestions = data['questions'];
    if (rawQuestions is List &&
        rawQuestions.isNotEmpty &&
        rawQuestions.first is Map) {
      final q = rawQuestions.first as Map;
      final hdr = (q['header'] as String?)?.trim() ?? '';
      final body =
          ((q['question'] as String?) ?? (q['prompt'] as String?) ?? '').trim();
      if (hdr.isNotEmpty && body.isNotEmpty) return '$hdr: $body';
      if (body.isNotEmpty) return body;
      if (hdr.isNotEmpty) return hdr;
    }
    return jsonEncode(data);
  }

  /// Returns the blobHash of each image_url/file content block on a message.
  static List<String> _extractAttachmentBlobs(dynamic content) {
    if (content is! List) return const <String>[];
    final out = <String>[];
    for (final item in content) {
      if (item is Map &&
          item['blobHash'] is String &&
          '${item['blobHash']}'.isNotEmpty) {
        out.add(item['blobHash'] as String);
      }
    }
    return out;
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

  static String _extractTypedBlocks(
    dynamic content,
    String kind,
    String field,
  ) {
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
