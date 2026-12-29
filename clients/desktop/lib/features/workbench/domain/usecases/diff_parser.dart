import 'package:equatable/equatable.dart';

enum DiffLineKind { fileHeader, hunk, added, removed, context }

class DiffLine extends Equatable {
  const DiffLine({required this.kind, required this.text});

  final DiffLineKind kind;
  final String text;

  @override
  List<Object?> get props => [kind, text];
}

class SplitDiffRow extends Equatable {
  const SplitDiffRow({this.left, this.right, this.isHunk = false});

  final DiffLine? left;
  final DiffLine? right;
  final bool isHunk;

  @override
  List<Object?> get props => [left, right, isHunk];
}

class DiffFileSection extends Equatable {
  const DiffFileSection({required this.path, required this.lines});

  final String path;
  final List<DiffLine> lines;

  int get addedCount => lines.where((l) => l.kind == DiffLineKind.added).length;
  int get removedCount => lines.where((l) => l.kind == DiffLineKind.removed).length;

  List<SplitDiffRow> toSplitRows() {
    final rows = <SplitDiffRow>[];
    final removedBuf = <DiffLine>[];
    final addedBuf = <DiffLine>[];

    void flushPending() {
      final count = removedBuf.length > addedBuf.length ? removedBuf.length : addedBuf.length;
      for (var i = 0; i < count; i++) {
        rows.add(SplitDiffRow(
          left: i < removedBuf.length ? removedBuf[i] : null,
          right: i < addedBuf.length ? addedBuf[i] : null,
        ));
      }
      removedBuf.clear();
      addedBuf.clear();
    }

    for (final line in lines) {
      switch (line.kind) {
        case DiffLineKind.fileHeader:
          continue;
        case DiffLineKind.hunk:
          flushPending();
          rows.add(SplitDiffRow(left: line, right: line, isHunk: true));
        case DiffLineKind.removed:
          removedBuf.add(line);
        case DiffLineKind.added:
          addedBuf.add(line);
        case DiffLineKind.context:
          flushPending();
          rows.add(SplitDiffRow(left: line, right: line));
      }
    }
    flushPending();
    return rows;
  }

  @override
  List<Object?> get props => [path, lines];
}

/// Parses unified diff text into typed lines and file-grouped sections.
class UnifiedDiffParser {
  const UnifiedDiffParser();

  static final RegExp _diffGitHeaderRe = RegExp(r'^diff --git a/(.+?) b/(.+)$');

  List<DiffLine> parse(String rawDiff) {
    if (rawDiff.isEmpty || rawDiff.trim().isEmpty) return const [];
    final lines = rawDiff.split('\n');
    final out = <DiffLine>[];
    var inHunk = false;
    for (final rawLine in lines) {
      final line = rawLine.endsWith('\r')
          ? rawLine.substring(0, rawLine.length - 1)
          : rawLine;
      if (line.startsWith('diff --git ')) {
        inHunk = false;
        out.add(DiffLine(kind: DiffLineKind.fileHeader, text: line));
      } else if (line.startsWith('@@')) {
        inHunk = true;
        out.add(DiffLine(kind: DiffLineKind.hunk, text: line));
      } else if (!inHunk &&
          (line.startsWith('index ') ||
              line.startsWith('--- ') ||
              line.startsWith('+++ '))) {
        out.add(DiffLine(kind: DiffLineKind.fileHeader, text: line));
      } else if (line.startsWith('+')) {
        out.add(DiffLine(kind: DiffLineKind.added, text: line));
      } else if (line.startsWith('-')) {
        out.add(DiffLine(kind: DiffLineKind.removed, text: line));
      } else {
        out.add(DiffLine(kind: DiffLineKind.context, text: line));
      }
    }
    return out;
  }

  List<DiffFileSection> parseSections(String rawDiff) {
    final all = parse(rawDiff);
    if (all.isEmpty) return const [];

    final sections = <DiffFileSection>[];
    var currentPath = '';
    var currentLines = <DiffLine>[];

    void flush() {
      if (currentLines.isEmpty) return;
      sections.add(DiffFileSection(
        path: currentPath.isEmpty ? 'changes' : currentPath,
        lines: List<DiffLine>.unmodifiable(currentLines),
      ));
      currentLines = <DiffLine>[];
    }

    for (final line in all) {
      if (line.kind == DiffLineKind.fileHeader && line.text.startsWith('diff --git ')) {
        flush();
        final match = _diffGitHeaderRe.firstMatch(line.text);
        currentPath = match?.group(2) ?? line.text;
      } else if (line.kind == DiffLineKind.fileHeader &&
          line.text.startsWith('+++ ') &&
          currentPath.isEmpty) {
        final rawPath = line.text.substring(4);
        currentPath = rawPath.startsWith('b/') ? rawPath.substring(2) : rawPath;
      }
      currentLines.add(line);
    }
    flush();
    return sections;
  }
}
