part of 'workbench_bloc.dart';

extension _WorkbenchBlocJobsHandlers on WorkbenchBloc {
  Future<void> _onJobOutput(
    WorkbenchJobOutputRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      final out = await _repo.getJobOutput(sid, event.jobId);
      if (state.activeSessionId != sid) return;
      emit(state.copyWith(
        session: state.session.copyWith(
          activeJobId: event.jobId,
          activeJobOutput: out,
        ),
      ));
      _subscribeJobStream(sid, event.jobId, offset: out.nextOffset);
    } catch (e) {
      if (state.activeSessionId == sid) {
        emit(state.copyWith(errorMessage: e.toString()));
      }
    }
  }

  void _subscribeJobStream(String sessionId, String jobId, {required int offset}) {
    if (_jobStreamJobId == jobId && _jobStreamSub != null) return;
    _jobStreamSub?.cancel();
    _jobStreamJobId = jobId;
    try {
      _jobStreamSub = _repo
          .subscribeJobOutputStream(sessionId, jobId, offset: offset)
          .listen(
        (ev) {
          if (isClosed) return;
          if (ev.event == 'output') {
            final d = ev.data;
            add(WorkbenchJobOutputChunk(
              jobId: jobId,
              content: '${d['content'] ?? ''}',
              nextOffset: (d['nextOffset'] as num?)?.toInt() ?? 0,
              totalBytes: (d['totalBytes'] as num?)?.toInt() ?? 0,
              truncated: d['truncated'] == true,
              eof: d['eof'] == true,
            ));
          } else if (ev.event == 'done') {
            add(WorkbenchJobStreamEnded(jobId));
          }
        },
        onError: (_) {
          // Older host without job SSE: fall back to polling.
          if (!isClosed &&
              state.activeSessionId == sessionId &&
              state.session.activeJobId == jobId) {
            _syncJobPollTimer(sessionId, jobId);
          }
        },
        onDone: () {
          if (_jobStreamJobId == jobId) {
            _jobStreamSub = null;
            _jobStreamJobId = null;
          }
        },
      );
    } catch (e, st) {
      AppLogger.warn('jobs.stream', 'fallback to polling', error: e, stackTrace: st);
      _jobStreamSub = null;
      _jobStreamJobId = null;
      _syncJobPollTimer(sessionId, jobId);
    }
  }

  void _onJobOutputChunk(
    WorkbenchJobOutputChunk event,
    Emitter<WorkbenchState> emit,
  ) {
    if (state.session.activeJobId != event.jobId) return;
    _jobPollTimer?.cancel();
    _jobPollTimer = null;
    final prev = state.session.activeJobOutput;
    final next = JobOutputEntity(
      content: '${prev?.content ?? ''}${event.content}',
      offset: prev?.offset ?? 0,
      nextOffset: event.nextOffset,
      totalBytes: event.totalBytes > 0 ? event.totalBytes : (prev?.totalBytes ?? 0),
      truncated: (prev?.truncated ?? false) || event.truncated,
      eof: event.eof || (prev?.eof ?? false),
    );
    emit(state.copyWith(
      session: state.session.copyWith(
        activeJobOutput: next,
        jobs: [
          for (final j in state.session.jobs)
            if (j.jobId == event.jobId && event.eof && j.status == 'running')
              JobEntity(
                jobId: j.jobId,
                sessionId: j.sessionId,
                command: j.command,
                status: 'exited',
                exitCode: j.exitCode,
              )
            else
              j,
        ],
      ),
    ));
  }

  void _onJobStreamEnded(
    WorkbenchJobStreamEnded event,
    Emitter<WorkbenchState> emit,
  ) {
    if (_jobPollJobId == event.jobId) {
      _jobPollTimer?.cancel();
      _jobPollTimer = null;
      _jobPollSessionId = null;
      _jobPollJobId = null;
    }
    if (_jobStreamJobId == event.jobId) {
      _jobStreamSub?.cancel();
      _jobStreamSub = null;
      _jobStreamJobId = null;
    }
  }

  void _syncJobPollTimer(String sessionId, String jobId) {
    final isRunning =
        state.session.jobs.any((j) => j.jobId == jobId && j.status == 'running');
    if (!isRunning) {
      _jobPollTimer?.cancel();
      _jobPollTimer = null;
      _jobPollSessionId = null;
      _jobPollJobId = null;
      return;
    }
    if (_jobPollTimer != null &&
        _jobPollSessionId == sessionId &&
        _jobPollJobId == jobId) {
      return;
    }
    _jobPollTimer?.cancel();
    _jobPollSessionId = sessionId;
    _jobPollJobId = jobId;
    _jobPollTimer = Timer.periodic(const Duration(milliseconds: 600), (_) {
      if (isClosed ||
          state.activeSessionId != sessionId ||
          state.session.activeJobId != jobId) {
        _jobPollTimer?.cancel();
        _jobPollTimer = null;
        return;
      }
      final stillRunning =
          state.session.jobs.any((j) => j.jobId == jobId && j.status == 'running');
      if (!stillRunning) {
        _jobPollTimer?.cancel();
        _jobPollTimer = null;
        return;
      }
      add(WorkbenchJobOutputRequested(jobId));
    });
  }

  Future<void> _onExportSession(
    WorkbenchExportSessionRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    try {
      final content = await _repo.exportSessionJsonl(
        event.sessionId,
        format: event.format,
      );
      await File(event.outputPath).writeAsString(content, flush: true);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onJobInput(
    WorkbenchJobInputSent event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.sendJobInput(sid, event.jobId, event.data);
      final out = await _repo.getJobOutput(sid, event.jobId);
      emit(state.copyWith(
        session: state.session.copyWith(
          activeJobId: event.jobId,
          activeJobOutput: out,
        ),
      ));
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onJobKilled(
    WorkbenchJobKilled event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.killJob(sid, event.jobId);
      await _refreshSessionAuxiliary(sid, emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }
}
