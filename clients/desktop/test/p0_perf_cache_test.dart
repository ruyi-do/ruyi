import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/core/utils/code_highlighter.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/usecases/diff_parser.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/session_view_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/session_overview_panel.dart';

void main() {
  group('DiffFileSection lazy caching', () {
    test('caches addedCount, removedCount and unmodifiable numberedLines', () {
      const parser = UnifiedDiffParser();
      final sections = parser.parseSections(
        'diff --git a/lib/foo.dart b/lib/foo.dart\n'
        '--- a/lib/foo.dart\n'
        '+++ b/lib/foo.dart\n'
        '@@ -10,3 +10,4 @@\n'
        ' context\n'
        '-oldLine\n'
        '+newLine1\n'
        '+newLine2\n',
      );
      expect(sections, hasLength(1));
      final sec = sections.first;
      expect(sec.addedCount, 2);
      expect(sec.removedCount, 1);

      final firstNumbered = sec.numberedLines;
      final secondNumbered = sec.numberedLines;
      expect(identical(firstNumbered, secondNumbered), isTrue);
      expect(
        () => firstNumbered.add(firstNumbered.first),
        throwsUnsupportedError,
      );
      expect(sec.toSplitRows(), isNotEmpty);
    });
  });

  group('highlightCode cache and theme isolation', () {
    const baseStyle = TextStyle(fontSize: 13);

    setUp(clearHighlightCodeCache);

    test('highlights comments, strings, numbers and keywords and caches unmodifiable children', () {
      const code = 'const n = 42; // ok\nreturn "hi";';
      final first = highlightCode(code, palette: RuyiPalette.light, baseStyle: baseStyle);
      final second = highlightCode(code, palette: RuyiPalette.light, baseStyle: baseStyle);

      expect(first.children, isNotNull);
      expect(identical(first.children, second.children), isTrue);
      expect(
        () => first.children!.add(const TextSpan(text: 'x')),
        throwsUnsupportedError,
      );

      final children = first.children!.cast<TextSpan>();
      expect(
        children.any((s) => s.text == 'const' && s.style?.color == RuyiPalette.light.blue),
        isTrue,
      );
      expect(
        children.any((s) => s.text == '42' && s.style?.color == RuyiPalette.light.warning),
        isTrue,
      );
      expect(
        children.any((s) => s.text == '"hi"' && s.style?.color == RuyiPalette.light.diffAddedText),
        isTrue,
      );
      expect(
        children.any((s) => s.text == '// ok' && s.style?.color == RuyiPalette.light.textMuted),
        isTrue,
      );
    });

    test('isolates cache entries across light and dark palettes', () {
      const code = 'final x = 7; // note\nreturn "v";';
      final lightSpan = highlightCode(code, palette: RuyiPalette.light, baseStyle: baseStyle);
      final darkSpan = highlightCode(code, palette: RuyiPalette.dark, baseStyle: baseStyle);

      expect(identical(lightSpan.children, darkSpan.children), isFalse);
      final lightNum = lightSpan.children!
          .cast<TextSpan>()
          .firstWhere((s) => s.text == '7');
      final darkNum = darkSpan.children!
          .cast<TextSpan>()
          .firstWhere((s) => s.text == '7');
      expect(lightNum.style?.color, RuyiPalette.light.warning);
      expect(darkNum.style?.color, RuyiPalette.dark.warning);
      expect(lightNum.style?.color, isNot(darkNum.style?.color));
    });

    test('evicts least-recently-used entries beyond 256 capacity', () {
      for (var i = 0; i < 256; i++) {
        highlightCode('const v$i = $i;', palette: RuyiPalette.light, baseStyle: baseStyle);
      }
      expect(highlightCodeCacheLength, 256);

      // Touch entry 0 so entry 1 becomes the LRU victim.
      final touched0 = highlightCode('const v0 = 0;', palette: RuyiPalette.light, baseStyle: baseStyle);
      highlightCode('const v256 = 256;', palette: RuyiPalette.light, baseStyle: baseStyle);
      expect(highlightCodeCacheLength, 256);

      // Entry 0 should still be cached (same children list).
      final again0 = highlightCode('const v0 = 0;', palette: RuyiPalette.light, baseStyle: baseStyle);
      expect(identical(touched0.children, again0.children), isTrue);
    });
  });

  group('SessionOverviewContent.shouldRebuild', () {
    test('ignores streamingText, streamingReasoning and optimisticPrompt changes', () {
      const base = WorkbenchState(
        activeSessionId: 's1',
        session: SessionViewState(
          streamingText: 'hello',
          streamingReasoning: 'think',
          optimisticPrompt: 'prompt',
        ),
      );

      final textChanged = base.copyWith(
        session: base.session.copyWith(streamingText: 'hello world'),
      );
      final reasoningChanged = base.copyWith(
        session: base.session.copyWith(streamingReasoning: 'thinking more'),
      );
      final optimisticChanged = base.copyWith(
        session: base.session.copyWith(optimisticPrompt: 'another prompt'),
      );

      expect(SessionOverviewContent.shouldRebuild(base, textChanged), isFalse);
      expect(SessionOverviewContent.shouldRebuild(base, reasoningChanged), isFalse);
      expect(SessionOverviewContent.shouldRebuild(base, optimisticChanged), isFalse);
    });

    test('rebuilds when overview-dependent fields change', () {
      const base = WorkbenchState(activeSessionId: 's1');

      expect(
        SessionOverviewContent.shouldRebuild(
          base,
          base.copyWith(
            session: base.session.copyWith(
              activeDiff: const SnapshotDiffEntity(
                fromSnapshotId: 'a',
                toSnapshotId: 'b',
                paths: ['lib/foo.dart'],
                diff: '+line',
                truncated: false,
              ),
            ),
          ),
        ),
        isTrue,
      );
      expect(
        SessionOverviewContent.shouldRebuild(
          base,
          base.copyWith(
            gitStatus: const GitStatusEntity(
              isRepo: true,
              branch: 'main',
              dirty: true,
              changedCount: 1,
            ),
          ),
        ),
        isTrue,
      );
      expect(
        SessionOverviewContent.shouldRebuild(
          base,
          base.copyWith(
            session: base.session.copyWith(activeModel: 'deepseek/chat'),
          ),
        ),
        isTrue,
      );
      expect(
        SessionOverviewContent.shouldRebuild(
          base,
          base.copyWith(
            session: base.session.copyWith(turn: 2),
          ),
        ),
        isTrue,
      );
    });
  });
}
