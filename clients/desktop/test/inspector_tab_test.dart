import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/inspector_tab.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';

import 'support/fake_workbench_repo.dart';

void main() {
  group('InspectorTabKind storage', () {
    test('round-trips every tab kind via stable string key', () {
      for (final kind in InspectorTabKind.values) {
        expect(InspectorTabKind.fromStorageKey(kind.storageKey), kind);
      }
      expect(InspectorTabKind.fromStorageKey(null), isNull);
      expect(InspectorTabKind.fromStorageKey(''), isNull);
      expect(InspectorTabKind.fromStorageKey('unknown_future_tab'), isNull);
    });

    test('keeps backward-compatible integer index fallback', () {
      for (final kind in InspectorTabKind.values) {
        expect(InspectorTabKind.fromStorage(kind.index), kind);
      }
      expect(InspectorTabKind.fromStorage(null), isNull);
      expect(InspectorTabKind.fromStorage(-1), isNull);
      expect(InspectorTabKind.fromStorage(InspectorTabKind.values.length), isNull);
    });
  });

  group('WorkbenchInspectorOpenSet', () {
    test('sets inspectorOpen explicitly without toggling race', () async {
      final bloc = WorkbenchBloc(repository: FakeWorkbenchRepo());
      addTearDown(bloc.close);

      expect(bloc.state.inspectorOpen, isFalse);

      bloc.add(const WorkbenchInspectorOpenSet(true));
      bloc.add(const WorkbenchInspectorOpenSet(true));
      await pumpEventQueue();
      expect(bloc.state.inspectorOpen, isTrue);

      bloc.add(const WorkbenchInspectorOpenSet(false));
      bloc.add(const WorkbenchInspectorOpenSet(false));
      await pumpEventQueue();
      expect(bloc.state.inspectorOpen, isFalse);
    });
  });
}
