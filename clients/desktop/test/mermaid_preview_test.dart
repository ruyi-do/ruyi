import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/file_preview_dialog.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/mermaid_preview.dart';

Widget _wrap(Widget child) {
  return MaterialApp(
    theme: buildRuyiLightTheme(),
    home: Scaffold(body: child),
  );
}

void main() {
  group('parseMermaidFlowchart', () {
    test('parses flowchart TD with nodes, labels, and ranks', () {
      final graph = parseMermaidFlowchart('''
flowchart TD
  A[Start] --> B{Decision}
  B -->|yes| C(Done)
  B -->|no| D["Retry"]
''');

      expect(graph.parsed, isTrue);
      expect(graph.direction, 'TD');
      expect(graph.nodes.keys, containsAll(['A', 'B', 'C', 'D']));
      expect(graph.nodes['A']!.label, 'Start');
      expect(graph.nodes['B']!.label, 'Decision');
      expect(graph.nodes['C']!.label, 'Done');
      expect(graph.nodes['D']!.label, 'Retry');
      expect(graph.edges.length, 3);
      expect(graph.edges[1].label, 'yes');
      expect(graph.edges[2].label, 'no');
      expect(graph.ranks.length, 3);
      expect(graph.ranks[0], ['A']);
      expect(graph.ranks[1], ['B']);
      expect(graph.ranks[2], containsAll(['C', 'D']));
    });

    test('parses graph LR with inline edge label syntax', () {
      final graph = parseMermaidFlowchart('''
graph LR
  %% comment line
  S[Source] -- ok --> T[Target];
  T ==> E[End]
''');

      expect(graph.parsed, isTrue);
      expect(graph.direction, 'LR');
      expect(graph.nodes['S']!.label, 'Source');
      expect(graph.nodes['T']!.label, 'Target');
      expect(graph.nodes['E']!.label, 'End');
      expect(graph.edges.length, 2);
      expect(graph.edges.first.label, 'ok');
      expect(graph.ranks.length, 3);
    });

    test('marks unsupported diagram types as not parsed', () {
      for (final src in [
        'sequenceDiagram\n  A->>B: hello',
        'classDiagram\n  class A',
        'stateDiagram-v2\n  [*] --> A',
        'erDiagram\n  USER ||--o{ ORDER : places',
        'gantt\n  title Demo',
        'pie\n  "A" : 10',
      ]) {
        final graph = parseMermaidFlowchart(src);
        expect(graph.parsed, isFalse, reason: 'Expected unsupported: $src');
      }
    });
  });

  group('MermaidPreview widget', () {
    testWidgets('renders TD flowchart nodes and direction badge', (tester) async {
      await tester.pumpWidget(_wrap(
        const MermaidPreview(
          source: 'flowchart TD\nA[Input] --> B[Output]',
        ),
      ));

      expect(find.text('Input'), findsOneWidget);
      expect(find.text('Output'), findsOneWidget);
      expect(find.text('TD'), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is HugeIcon && w.icon == HugeIcons.strokeRoundedArrowDown02),
        findsOneWidget,
      );
    });

    testWidgets('renders LR flowchart with horizontal arrow', (tester) async {
      await tester.pumpWidget(_wrap(
        const MermaidPreview(
          source: 'graph LR\nA[Left] -->|go| B[Right]',
        ),
      ));

      expect(find.text('Left'), findsOneWidget);
      expect(find.text('Right'), findsOneWidget);
      expect(find.text('go'), findsOneWidget);
      expect(find.text('LR'), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is HugeIcon && w.icon == HugeIcons.strokeRoundedArrowRight01),
        findsOneWidget,
      );
    });

    testWidgets('shows fallback text for unsupported diagram', (tester) async {
      await tester.pumpWidget(_wrap(
        const MermaidPreview(source: 'sequenceDiagram\nA->>B: hi'),
      ));

      expect(find.textContaining('flowchart/graph'), findsOneWidget);
    });
  });

  group('showRuyiFilePreview', () {
    testWidgets('previews .mmd file using MermaidPreview', (tester) async {
      final dir = Directory.systemTemp.createTempSync('ruyi_mmd_preview_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/flow.mmd')
        .writeAsStringSync('flowchart TD\nA[Plan] --> B[Ship]');

      await tester.pumpWidget(_wrap(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showRuyiFilePreview(
              context,
              workspaceRoot: dir.path,
              relativePath: 'flow.mmd',
            ),
            child: const Text('Open'),
          ),
        ),
      ));

      await tester.tap(find.text('Open'));
      for (var i = 0; i < 20 && find.byType(MermaidPreview).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
      }

      expect(find.byType(MermaidPreview), findsOneWidget);
      expect(find.text('Plan'), findsOneWidget);
      expect(find.text('Ship'), findsOneWidget);
    });

    testWidgets('shows error when file does not exist', (tester) async {
      await tester.pumpWidget(_wrap(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showRuyiFilePreview(
              context,
              workspaceRoot: '/tmp',
              relativePath: 'nonexistent_ruyi_test_file.mmd',
            ),
            child: const Text('Open'),
          ),
        ),
      ));

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.textContaining('not found'), findsOneWidget);
    });

    testWidgets('previews .csv file as a table', (tester) async {
      final dir = Directory.systemTemp.createTempSync('ruyi_csv_preview_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/data.csv').writeAsStringSync('Name,Score\nAlice,95\nBob,88');

      await tester.pumpWidget(_wrap(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showRuyiFilePreview(
              context,
              workspaceRoot: dir.path,
              relativePath: 'data.csv',
            ),
            child: const Text('Open'),
          ),
        ),
      ));

      await tester.tap(find.text('Open'));
      for (var i = 0; i < 20 && find.text('Alice').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
      }

      expect(find.text('Name'), findsOneWidget);
      expect(find.text('Score'), findsOneWidget);
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('95'), findsOneWidget);
    });

    testWidgets('previews plain text file content', (tester) async {
      final dir = Directory.systemTemp.createTempSync('ruyi_txt_preview_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/notes.txt').writeAsStringSync('hello ruyi preview');

      await tester.pumpWidget(_wrap(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showRuyiFilePreview(
              context,
              workspaceRoot: dir.path,
              relativePath: 'notes.txt',
            ),
            child: const Text('Open'),
          ),
        ),
      ));

      await tester.tap(find.text('Open'));
      for (var i = 0; i < 20 && find.text('hello ruyi preview').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
      }

      expect(find.text('hello ruyi preview'), findsOneWidget);
    });

    testWidgets('previews empty .csv file without crashing', (tester) async {
      final dir = Directory.systemTemp.createTempSync('ruyi_empty_csv_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/empty.csv').writeAsStringSync('   \n');

      await tester.pumpWidget(_wrap(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showRuyiFilePreview(
              context,
              workspaceRoot: dir.path,
              relativePath: 'empty.csv',
            ),
            child: const Text('Open'),
          ),
        ),
      ));

      await tester.tap(find.text('Open'));
      for (var i = 0; i < 20 && find.text('Empty table').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
      }

      expect(find.text('Empty table'), findsOneWidget);
    });

    testWidgets('previews .tsv file using tab delimiter', (tester) async {
      final dir = Directory.systemTemp.createTempSync('ruyi_tsv_preview_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/data.tsv').writeAsStringSync('Key\tValue\nmode\tdry-run');

      await tester.pumpWidget(_wrap(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showRuyiFilePreview(
              context,
              workspaceRoot: dir.path,
              relativePath: 'data.tsv',
            ),
            child: const Text('Open'),
          ),
        ),
      ));

      await tester.tap(find.text('Open'));
      for (var i = 0; i < 20 && find.text('dry-run').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
      }

      expect(find.text('Key'), findsOneWidget);
      expect(find.text('Value'), findsOneWidget);
      expect(find.text('mode'), findsOneWidget);
      expect(find.text('dry-run'), findsOneWidget);
    });

    testWidgets('shows open-in-default-app prompt for .pdf files', (tester) async {
      final dir = Directory.systemTemp.createTempSync('ruyi_pdf_preview_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/report.pdf').writeAsBytesSync(const [0x25, 0x50, 0x44, 0x46]);

      await tester.pumpWidget(_wrap(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showRuyiFilePreview(
              context,
              workspaceRoot: dir.path,
              relativePath: 'report.pdf',
            ),
            child: const Text('Open'),
          ),
        ),
      ));

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.textContaining('PDF/HTML'), findsOneWidget);
    });
  });
}
