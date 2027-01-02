import '../../domain/entities/workbench_entities.dart';

bool isStrictlyIncreasingEventSeq(List<EventEntity> events) {
  for (var i = 1; i < events.length; i++) {
    if (events[i].seq <= events[i - 1].seq) return false;
  }
  return true;
}

/// Merges two event lists in ascending `seq` order, deduplicating by `seq`
/// (with [newer] taking precedence on duplicate `seq`).
///
/// Fast path: skips map allocation and O(M log M) sorting when inputs are
/// strictly increasing and non-overlapping (`older.last.seq < newer.first.seq`).
List<EventEntity> mergeEventWindow(
  List<EventEntity> older,
  List<EventEntity> newer,
) {
  if (older.isEmpty) {
    if (isStrictlyIncreasingEventSeq(newer)) {
      return List<EventEntity>.of(newer);
    }
  } else if (newer.isEmpty) {
    if (isStrictlyIncreasingEventSeq(older)) {
      return List<EventEntity>.of(older);
    }
  } else if (older.last.seq < newer.first.seq &&
      isStrictlyIncreasingEventSeq(older) &&
      isStrictlyIncreasingEventSeq(newer)) {
    return <EventEntity>[...older, ...newer];
  }
  final bySeq = <int, EventEntity>{};
  for (final event in older) {
    bySeq[event.seq] = event;
  }
  for (final event in newer) {
    bySeq[event.seq] = event;
  }
  final seqs = bySeq.keys.toList()..sort();
  return seqs.map((seq) => bySeq[seq]!).toList();
}

Map<String, WorktreeStatusEntity> worktreesToMap(List<WorktreeStatusEntity> items) {
  final out = <String, WorktreeStatusEntity>{};
  for (final item in items) {
    if (item.exists) out[item.sessionId] = item;
  }
  return out;
}