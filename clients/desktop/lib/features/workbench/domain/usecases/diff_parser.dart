import 'dart:isolate';

import 'package:equatable/equatable.dart';

enum DiffLineKind { fileHeader, hunk, added, removed, context }

class DiffLine extends Equatable {
  const DiffLine({required this.kind, required this.text});

  final DiffLineKind kind;
  final String text;

  @override
  List<Object?> get props => [kind, text];
}

class NumberedDiffLine extends Equatable {
  const NumberedDiffLine({
    required this.line,
    this.oldNumber,
    this.newNumber,
  });

  final DiffLine line;
  final int? oldNumber;
  final int? newNumber;

  @override
  List<Object?> get props => [line, oldNumber, newNumber];
}

class SplitDiffRow extends Equatable {
  const SplitDiffRow({this.left, this.right, this.isHunk = false});

  final NumberedDiffLine? left;
  final NumberedDiffLine? right;
  final bool isHunk;

  @override
  List<Object?> get props => [left, right, isHunk];
}

class DiffFileSection extends Equatable {
  DiffFileSection({required this.path, required this.lines});

  static final RegExp _hunkHeaderRe =
      RegExp(r'^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@');

  final String path;
  final List<DiffLine> lines;

  late final int addedCount =
      lines.where((l) => l.kind == DiffLineKind.added).length;
  late final int removedCount =
      lines.where((l) => l.kind == DiffLineKind.removed).length;

  late final List<NumberedDiffLine> numberedLines =
      List<NumberedDiffLine>.unmodifiable(_computeNumberedLines());

  List<NumberedDiffLine> _computeNumberedLines() {
    final out = <NumberedDiffLine>[];
    var oldNumber = 0;
    var newNumber = 0;

    for (final line in lines) {
      switch (line.kind) {
        case DiffLineKind.hunk:
          final match = _hunkHeaderRe.firstMatch(line.text);
          if (match != null) {
            oldNumber = int.tryParse(match.group(1) ?? '') ?? 0;
            newNumber = int.tryParse(match.group(2) ?? '') ?? 0;
          }
          out.add(NumberedDiffLine(line: line));
        case DiffLineKind.fileHeader:
          out.add(NumberedDiffLine(line: line));
        case DiffLineKind.removed:
          out.add(NumberedDiffLine(line: line, oldNumber: oldNumber));
          oldNumber += 1;
        case DiffLineKind.added:
          out.add(NumberedDiffLine(line: line, newNumber: newNumber));
          newNumber += 1;
        case DiffLineKind.context:
          out.add(NumberedDiffLine(
            line: line,
            oldNumber: oldNumber,
            newNumber: newNumber,
          ));
          oldNumber += 1;
          newNumber += 1;
      }
    }
    return out;
  }

  List<SplitDiffRow> toSplitRows() {
    final rows = <SplitDiffRow>[];
    final removedBuf = <NumberedDiffLine>[];
    final addedBuf = <NumberedDiffLine>[];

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

    for (final numbered in numberedLines) {
      switch (numbered.line.kind) {
        case DiffLineKind.fileHeader:
          continue;
        case DiffLineKind.hunk:
          flushPending();
          rows.add(SplitDiffRow(left: numbered, right: numbered, isHunk: true));
        case DiffLineKind.removed:
          removedBuf.add(numbered);
        case DiffLineKind.added:
          addedBuf.add(numbered);
        case DiffLineKind.context:
          flushPending();
          rows.add(SplitDiffRow(left: numbered, right: numbered));
      }
    }
    flushPending();
    return rows;
  }

  @override
  List<Object?> get props => [path, lines];
}

List<DiffFileSection> _parseSectionsInIsolate(String rawDiff) =>
    const UnifiedDiffParser().parseSections(rawDiff);

/// Parses unified diff text into typed lines and file-grouped sections.
class UnifiedDiffParser {
  const UnifiedDiffParser();

  /// Character-length threshold at or above which [parseSectionsAsync]
  /// offloads parsing to a background isolate via [Isolate.run].
  static const int asyncIsolateThreshold = 64 * 1024;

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

  /// Parses unified diff sections, offloading large diffs
  /// (`rawDiff.length >= asyncIsolateThreshold`) to a background isolate via
  /// [Isolate.run] while keeping small diffs synchronous.
  Future<List<DiffFileSection>> parseSectionsAsync(String rawDiff) {
    if (rawDiff.isEmpty || rawDiff.trim().isEmpty) {
      return Future<List<DiffFileSection>>.value(const <DiffFileSection>[]);
    }
    if (rawDiff.length < asyncIsolateThreshold) {
      return Future<List<DiffFileSection>>.value(parseSections(rawDiff));
    }
    return Isolate.run(() => _parseSectionsInIsolate(rawDiff));
  }
}
