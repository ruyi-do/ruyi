import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';

import 'support/fake_workbench_repo.dart';

class _FlakyCatalogRepo extends FakeWorkbenchRepo {
  _FlakyCatalogRepo({
    required super.sessions,
    this.failProviders = false,
    this.failModels = false,
    this.sessionFailuresBeforeSuccess = 0,
  });

  final bool failProviders;
  final bool failModels;
  int sessionFailuresBeforeSuccess;
  int listSessionsCalls = 0;

  @override
  Future<({String defaultModel, List<ProviderEntity> providers})>
      listProviders() async {
    if (failProviders) throw StateError('providers unavailable');
    return super.listProviders();
  }

  @override
  Future<({String defaultModel, List<ModelEntity> models})> listModels({
    String? provider,
  }) async {
    if (failModels) throw StateError('models unavailable');
    return super.listModels(provider: provider);
  }

  @override
  Future<List<SessionEntity>> listSessions() async {
    listSessionsCalls += 1;
    if (sessionFailuresBeforeSuccess > 0) {
      sessionFailuresBeforeSuccess -= 1;
      throw StateError('transient sessions error');
    }
    return super.listSessions();
  }

  @override
  Future<void> resumeSession(String sessionId) async {}
}

SessionEntity _sampleSession(String id) => SessionEntity(
      sessionId: id,
      title: 'Session $id',
      workspaceRoots: const ['/tmp/ws'],
      createdAt: 1700000000000,
      updatedAt: 1700000000000,
    );

void main() {
  test('cold start still loads sessions when provider/model catalog fails',
      () async {
    final repo = _FlakyCatalogRepo(
      sessions: [_sampleSession('ses_1')],
      failProviders: true,
      failModels: true,
    );
    final bloc = WorkbenchBloc(repository: repo);
    addTearDown(bloc.close);

    bloc.add(const WorkbenchHostConnected());
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(bloc.state.connected, isTrue);
    expect(bloc.state.sessions.map((s) => s.sessionId), ['ses_1']);
    expect(bloc.state.activeSessionId, 'ses_1');
  });

  test('cold start retries listSessions once on transient failure', () async {
    final repo = _FlakyCatalogRepo(
      sessions: [_sampleSession('ses_2')],
      sessionFailuresBeforeSuccess: 1,
    );
    final bloc = WorkbenchBloc(repository: repo);
    addTearDown(bloc.close);

    bloc.add(const WorkbenchHostConnected());
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(repo.listSessionsCalls, 2);
    expect(bloc.state.sessions.map((s) => s.sessionId), ['ses_2']);
    expect(bloc.state.activeSessionId, 'ses_2');
    expect(bloc.state.errorMessage, isNull);
  });
}
