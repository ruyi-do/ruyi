import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/usecases/diff_parser.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/session_view_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/timeline_pane.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

Widget _wrapMarkdown(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    theme: buildRuyiLightTheme(),
    home: Scaffold(
      body: SizedBox(
        width: 640,
        child: SingleChildScrollView(child: child),
      ),
    ),
  );
}

void main() {
  group('splitMarkdownBlocks', () {
    test('splits multi-paragraph prose and preserves inter-paragraph gap', () {
      const md = 'First paragraph.\n\nSecond paragraph.\n\nThird paragraph.';
      final res = splitMarkdownBlocks(md);

      expect(res.settled, hasLength(2));
      expect(res.settled[0], const MarkdownBlock.prose(text: 'First paragraph.'));
      expect(res.settled[1], const MarkdownBlock.prose(text: '\nSecond paragraph.'));
      expect(res.activeTail, const MarkdownBlock.prose(text: '\nThird paragraph.'));
      expect(res.settledEndsWithProse, isTrue);
    });

    test('settles closed backtick and tilde fenced code blocks', () {
      const md = 'Intro\n\n```dart\nfinal a = 1;\n```\n\n~~~python\nprint(2)\n~~~\n';
      final res = splitMarkdownBlocks(md);

      expect(res.settled, hasLength(3));
      expect(res.settled[0], const MarkdownBlock.prose(text: 'Intro'));
      expect(
        res.settled[1],
        const MarkdownBlock.code(lang: 'dart', text: 'final a = 1;', isClosed: true),
      );
      expect(
        res.settled[2],
        const MarkdownBlock.code(lang: 'python', text: 'print(2)', isClosed: true),
      );
      expect(res.activeTail, isNull);
    });

    test('keeps unclosed fenced code block in activeTail', () {
      const md = 'Before\n\n```dart\nfinal x = 1;\nfinal y = 2;';
      final res = splitMarkdownBlocks(md);

      expect(res.settled, hasLength(1));
      expect(res.settled[0], const MarkdownBlock.prose(text: 'Before'));
      expect(
        res.activeTail,
        const MarkdownBlock.code(
          lang: 'dart',
          text: 'final x = 1;\nfinal y = 2;',
          isClosed: false,
        ),
      );
    });

    test('keeps active table in activeTail until closed by blank line', () {
      const streamingTable = '| Name | Value |\n| --- | --- |\n| Alpha | 1 |';
      final openRes = splitMarkdownBlocks(streamingTable);
      expect(openRes.settled, isEmpty);
      expect(openRes.activeTail, const MarkdownBlock.prose(text: streamingTable));

      const settledTable = '$streamingTable\n\nAfter table.';
      final closedRes = splitMarkdownBlocks(settledTable);
      expect(closedRes.settled, hasLength(1));
      expect(closedRes.settled[0], const MarkdownBlock.prose(text: streamingTable));
      expect(closedRes.activeTail, const MarkdownBlock.prose(text: '\nAfter table.'));
    });

    test('keeps earlier settled blocks stable across incremental streaming appends', () {
      const steps = <String>[
        'Para 1',
        'Para 1\n\nPara 2',
        'Para 1\n\nPara 2\n\n```dart\nfinal a = 1;',
        'Para 1\n\nPara 2\n\n```dart\nfinal a = 1;\nfinal b = 2;\n```\n',
        'Para 1\n\nPara 2\n\n```dart\nfinal a = 1;\nfinal b = 2;\n```\n\n- item 1\n- item 2',
        'Para 1\n\nPara 2\n\n```dart\nfinal a = 1;\nfinal b = 2;\n```\n\n- item 1\n- item 2\n\n> quote',
      ];

      var settledPrefix = '';
      var endsWithProse = false;
      final incrementalSettled = <MarkdownBlock>[];

      for (final fullText in steps) {
        expect(fullText.startsWith(settledPrefix), isTrue);
        final tailRaw = fullText.substring(settledPrefix.length);
        final delta = splitMarkdownBlocks(
          tailRaw,
          parseFences: true,
          hasPriorProse: endsWithProse,
        );
        if (delta.settled.isNotEmpty) {
          incrementalSettled.addAll(delta.settled);
        }
        if (delta.settledLength > 0) {
          settledPrefix = fullText.substring(
            0,
            settledPrefix.length + delta.settledLength,
          );
          endsWithProse = delta.settledEndsWithProse;
        }

        final fullRes = splitMarkdownBlocks(fullText, parseFences: true);
        expect(incrementalSettled, equals(fullRes.settled));
        expect(delta.activeTail, equals(fullRes.activeTail));
      }

      // Earlier settled blocks remain intact at the end of streaming.
      expect(incrementalSettled, hasLength(4));
      expect(incrementalSettled[0], const MarkdownBlock.prose(text: 'Para 1'));
      expect(incrementalSettled[1], const MarkdownBlock.prose(text: '\nPara 2'));
      expect(
        incrementalSettled[2],
        const MarkdownBlock.code(
          lang: 'dart',
          text: 'final a = 1;\nfinal b = 2;',
          isClosed: true,
        ),
      );
      expect(
        incrementalSettled[3],
        const MarkdownBlock.prose(text: '- item 1\n- item 2'),
      );
    });
  });

  group('FormattedMarkdownBody rendering consistency', () {
    testWidgets('renders code blocks, lists, blockquotes, and tables consistently', (
      tester,
    ) async {
      const md = '# Summary\n\n'
          '- First bullet\n'
          '- Second bullet\n\n'
          '> Quoted insight\n\n'
          '```dart\n'
          'const answer = 42;\n'
          '```\n\n'
          '| ColA | ColB |\n'
          '| --- | --- |\n'
          '| Row1A | Row1B |\n';

      await tester.pumpWidget(
        _wrapMarkdown(
          const FormattedMarkdownBody(body: md, parseFences: true),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Summary'), findsOneWidget);
      expect(find.text('First bullet'), findsOneWidget);
      expect(find.text('Second bullet'), findsOneWidget);
      expect(find.text('Quoted insight'), findsOneWidget);
      expect(find.text('dart'), findsOneWidget);
      expect(find.byType(DataTable), findsOneWidget);
      expect(find.text('ColA'), findsOneWidget);
      expect(find.text('Row1B'), findsOneWidget);
    });

    testWidgets('streams incremental updates without losing settled blocks', (
      tester,
    ) async {
      const step1 = 'Intro paragraph\n\n```dart\nfinal v = 1;';
      const step2 = 'Intro paragraph\n\n```dart\nfinal v = 1;\n```\n\nTail text';

      await tester.pumpWidget(
        _wrapMarkdown(
          const FormattedMarkdownBody(
            key: ValueKey('streaming-md'),
            body: step1,
            parseFences: true,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Intro paragraph'), findsOneWidget);
      expect(find.text('dart'), findsOneWidget);

      await tester.pumpWidget(
        _wrapMarkdown(
          const FormattedMarkdownBody(
            key: ValueKey('streaming-md'),
            body: step2,
            parseFences: true,
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Intro paragraph'), findsOneWidget);
      expect(find.text('dart'), findsOneWidget);
      expect(find.text('Tail text'), findsOneWidget);
    });
  });

  group('TimelinePane.shouldRebuild streaming isolation', () {
    test('skips outer shell rebuild on per-token streaming deltas', () {
      const streamingBase = WorkbenchState(
        activeSessionId: 's1',
        session: SessionViewState(
          turnRunning: true,
          streamingText: 'Hello',
          streamingReasoning: 'Think 1',
        ),
      );

      final textAppended = streamingBase.copyWith(
        session: streamingBase.session.copyWith(streamingText: 'Hello world'),
      );
      final reasoningAppended = streamingBase.copyWith(
        session: streamingBase.session.copyWith(
          streamingReasoning: 'Think 1 -> Think 2',
        ),
      );

      expect(TimelinePane.shouldRebuild(streamingBase, textAppended), isFalse);
      expect(TimelinePane.shouldRebuild(streamingBase, reasoningAppended), isFalse);
    });

    test('rebuilds outer shell when streaming starts, stops, or diff changes', () {
      const idle = WorkbenchState(
        activeSessionId: 's1',
        session: SessionViewState(turnRunning: true),
      );
      final started = idle.copyWith(
        session: idle.session.copyWith(streamingText: 'First token'),
      );
      final stopped = started.copyWith(
        session: started.session.copyWith(streamingText: ''),
      );
      final diffChanged = idle.copyWith(
        session: idle.session.copyWith(
          activeDiff: const SnapshotDiffEntity(
            fromSnapshotId: 'a',
            toSnapshotId: 'b',
            paths: ['lib/a.dart'],
            diff: '+line',
            truncated: false,
          ),
        ),
      );

      expect(TimelinePane.shouldRebuild(idle, started), isTrue);
      expect(TimelinePane.shouldRebuild(started, stopped), isTrue);
      expect(TimelinePane.shouldRebuild(idle, diffChanged), isTrue);
    });
  });

  group('UnifiedDiffParser.parseSectionsAsync', () {
    const parser = UnifiedDiffParser();

    test('matches synchronous parseSections for small diffs', () async {
      const smallDiff = 'diff --git a/lib/foo.dart b/lib/foo.dart\n'
          '--- a/lib/foo.dart\n'
          '+++ b/lib/foo.dart\n'
          '@@ -1,3 +1,4 @@\n'
          ' line1\n'
          '-oldLine\n'
          '+newLine1\n'
          '+newLine2\n';

      expect(smallDiff.length, lessThan(UnifiedDiffParser.asyncIsolateThreshold));
      final syncSections = parser.parseSections(smallDiff);
      final asyncSections = await parser.parseSectionsAsync(smallDiff);

      expect(asyncSections, equals(syncSections));
      expect(asyncSections.single.addedCount, syncSections.single.addedCount);
      expect(asyncSections.single.removedCount, syncSections.single.removedCount);
      expect(
        asyncSections.single.numberedLines,
        equals(syncSections.single.numberedLines),
      );
    });

    test('matches synchronous parseSections for large diffs via Isolate.run', () async {
      final buf = StringBuffer();
      for (var fileIdx = 0; fileIdx < 12; fileIdx++) {
        buf.writeln('diff --git a/lib/file_$fileIdx.dart b/lib/file_$fileIdx.dart');
        buf.writeln('--- a/lib/file_$fileIdx.dart');
        buf.writeln('+++ b/lib/file_$fileIdx.dart');
        buf.writeln('@@ -1,100 +1,120 @@');
        for (var lineIdx = 0; lineIdx < 120; lineIdx++) {
          buf.writeln(' const contextLine_$lineIdx = "padding_text_for_large_diff_$fileIdx";');
          if (lineIdx % 3 == 0) {
            buf.writeln('-const oldValue_$lineIdx = $lineIdx;');
            buf.writeln('+const newValue_$lineIdx = ${lineIdx + 1};');
          }
        }
      }
      final largeDiff = buf.toString();
      expect(
        largeDiff.length,
        greaterThanOrEqualTo(UnifiedDiffParser.asyncIsolateThreshold),
      );

      final syncSections = parser.parseSections(largeDiff);
      final asyncSections = await parser.parseSectionsAsync(largeDiff);

      expect(asyncSections, hasLength(syncSections.length));
      expect(asyncSections, equals(syncSections));
      for (var i = 0; i < syncSections.length; i++) {
        expect(asyncSections[i].path, syncSections[i].path);
        expect(asyncSections[i].addedCount, syncSections[i].addedCount);
        expect(asyncSections[i].removedCount, syncSections[i].removedCount);
        expect(
          asyncSections[i].numberedLines,
          equals(syncSections[i].numberedLines),
        );
      }
    });

    test('returns empty list for empty diff', () async {
      expect(await parser.parseSectionsAsync(''), isEmpty);
      expect(await parser.parseSectionsAsync('   \n  '), isEmpty);
    });
  });
}
