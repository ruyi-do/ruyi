import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/session_view_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/utils/session_markdown_report.dart';

void main() {
  test('buildSessionMarkdownReport includes user and assistant sections', () {
    const state = WorkbenchState(
      activeSessionId: 'ses_a',
      sessions: [
        SessionEntity(
          sessionId: 'ses_a',
          workspaceRoots: const ['/tmp/ws'],
          createdAt: 1,
          updatedAt: 2,
          title: 'Demo',
        ),
      ],
      session: SessionViewState(
        activeModel: 'deepseek/deepseek-chat',
        preset: 'build',
        cards: const [
          TimelineCard(
            kind: TimelineCardKind.user,
            title: 'User',
            body: 'hello',
            seq: 1,
          ),
          TimelineCard(
            kind: TimelineCardKind.assistant,
            title: 'Assistant',
            body: 'world',
            seq: 2,
            turnIndex: 0,
          ),
        ],
      ),
    );
    final md = buildSessionMarkdownReport(state);
    expect(md, contains('# Ruyi session: Demo'));
    expect(md, contains('`ses_a`'));
    expect(md, contains('## User'));
    expect(md, contains('hello'));
    expect(md, contains('## Assistant'));
    expect(md, contains('world'));
  });

  test('buildSessionMarkdownReport returns empty without active session', () {
    expect(buildSessionMarkdownReport(const WorkbenchState()), isEmpty);
  });
}