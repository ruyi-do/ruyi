import 'dart:async';

import 'package:flutter/scheduler.dart';

import '../../domain/entities/workbench_entities.dart';

class SessionEventConnection {
  SessionEventConnection({
    required this.subscribe,
    required this.latestSeq,
    required this.canReconnect,
    required this.onEvents,
    required this.onDeltas,
    required this.onError,
    this.frameAligned = true,
  });

  /// Short coalescing window before latching onto the next VSync BeginFrame.
  /// Keeps high-frequency streaming deltas aligned to display refresh (60Hz/120Hz)
  /// while still batching bursts that arrive within the same frame window.
  static const Duration _frameCoalesceWindow = Duration(milliseconds: 8);

  /// Fallback batching window when no Flutter [SchedulerBinding] is active
  /// (e.g. pure Dart unit tests).
  static const Duration _fallbackBatchWindow = Duration(milliseconds: 16);

  final Stream<EventEntity> Function(String sessionId, int afterSeq) subscribe;
  final int Function(String sessionId) latestSeq;
  final bool Function(String sessionId) canReconnect;
  final void Function(String sessionId, List<EventEntity> events) onEvents;
  final void Function(
      String sessionId,
      String textDelta,
      String reasoningDelta,
    ) onDeltas;
  final void Function(String sessionId, Object error) onError;
  final bool frameAligned;

  StreamSubscription<EventEntity>? _subscription;
  Timer? _batchTimer;
  int? _frameCallbackId;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  int _generation = 0;
  String? _sessionId;
  final List<EventEntity> _pendingEvents = <EventEntity>[];
  final StringBuffer _pendingTextDelta = StringBuffer();
  final StringBuffer _pendingReasoningDelta = StringBuffer();

  String? get sessionId => _sessionId;

  static SchedulerBinding? _maybeSchedulerBinding() {
    try {
      return SchedulerBinding.instance;
    } on Object catch (_) {
      return null;
    }
  }

  void _cancelPendingFlush() {
    _batchTimer?.cancel();
    _batchTimer = null;
    final frameId = _frameCallbackId;
    if (frameId != null) {
      _frameCallbackId = null;
      _maybeSchedulerBinding()?.cancelFrameCallbackWithId(frameId);
    }
  }

  void _scheduleFlush(String sessionId, int generation) {
    if (_batchTimer != null || _frameCallbackId != null) return;
    final binding = frameAligned ? _maybeSchedulerBinding() : null;
    if (binding != null) {
      _batchTimer = Timer(_frameCoalesceWindow, () {
        _batchTimer = null;
        if (generation != _generation || _sessionId != sessionId) return;
        _frameCallbackId = binding.scheduleFrameCallback((_) {
          _frameCallbackId = null;
          _flushBatch(sessionId, generation);
        });
      });
      return;
    }
    _batchTimer = Timer(
      _fallbackBatchWindow,
      () => _flushBatch(sessionId, generation),
    );
  }

  void connect(String sessionId, {required int afterSeq}) {
    _generation++;
    _cancelPendingFlush();
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    _pendingEvents.clear();
    _pendingTextDelta.clear();
    _pendingReasoningDelta.clear();
    _sessionId = sessionId;
    _open(sessionId, afterSeq, _generation);
  }

  Future<void> disconnect() async {
    _generation++;
    _sessionId = null;
    _cancelPendingFlush();
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    _pendingEvents.clear();
    _pendingTextDelta.clear();
    _pendingReasoningDelta.clear();
    final subscription = _subscription;
    _subscription = null;
    unawaited(subscription?.cancel());
  }

  void scheduleReconnect(String sessionId) {
    if (_sessionId != sessionId || _reconnectTimer != null) return;
    if (!canReconnect(sessionId)) return;
    final delaySecs = (1 << _reconnectAttempts.clamp(0, 4)).clamp(1, 15);
    _reconnectAttempts = (_reconnectAttempts + 1).clamp(0, 10);
    _reconnectTimer = Timer(Duration(seconds: delaySecs), () {
      _reconnectTimer = null;
      if (_sessionId != sessionId || !canReconnect(sessionId)) return;
      _open(sessionId, latestSeq(sessionId), _generation);
    });
  }

  void _open(String sessionId, int afterSeq, int generation) {
    final previous = _subscription;
    _subscription = null;
    unawaited(previous?.cancel());
    _subscription = subscribe(sessionId, afterSeq).listen(
      (event) => _onEvent(sessionId, generation, event),
      onError: (Object error) {
        if (generation != _generation || _sessionId != sessionId) return;
        onError(sessionId, error);
      },
      onDone: () {
        if (generation != _generation || _sessionId != sessionId) return;
        _flushBatch(sessionId, generation);
        if (canReconnect(sessionId)) {
          scheduleReconnect(sessionId);
        }
      },
    );
  }

  void _onEvent(String sessionId, int generation, EventEntity event) {
    if (generation != _generation || _sessionId != sessionId) return;
    _reconnectAttempts = 0;
    if (event.type == 'stream.delta') {
      final kind = event.data['type'] as String? ?? '';
      final text = event.data['text'] as String? ?? '';
      if (text.isNotEmpty) {
        if (kind == 'reasoning-delta') {
          _pendingReasoningDelta.write(text);
        } else {
          _pendingTextDelta.write(text);
        }
        _scheduleFlush(sessionId, generation);
      }
      return;
    }
    _pendingEvents.add(event);
    _scheduleFlush(sessionId, generation);
  }

  void _flushBatch(String sessionId, int generation) {
    _cancelPendingFlush();
    if (generation != _generation || _sessionId != sessionId) {
      _pendingEvents.clear();
      _pendingTextDelta.clear();
      _pendingReasoningDelta.clear();
      return;
    }
    if (_pendingTextDelta.isNotEmpty || _pendingReasoningDelta.isNotEmpty) {
      final text = _pendingTextDelta.toString();
      final reasoning = _pendingReasoningDelta.toString();
      _pendingTextDelta.clear();
      _pendingReasoningDelta.clear();
      onDeltas(sessionId, text, reasoning);
    }
    if (_pendingEvents.isNotEmpty) {
      final events = List<EventEntity>.from(_pendingEvents);
      _pendingEvents.clear();
      onEvents(sessionId, events);
    }
  }
}
