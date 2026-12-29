import 'package:equatable/equatable.dart';

enum DiffLineKind { fileHeader, hunk, added, removed, context }

class DiffLine extends Equatable {
  const DiffLine({required this.kind, required this.text});

  final DiffLineKind kind;
  final String text;

  @override
  List<Object?> get props => [kind, text];
}

/// Parses unified diff text into styled line entries for inspection.
class UnifiedDiffParser {
  const UnifiedDiffParser();

  List<DiffLine> parse(String rawDiff) {
    if (rawDiff.trim().isEmpty) return const [];
    final lines = rawDiff.split('\n');
    final out = <DiffLine>[];
    for (final line in lines) {
      if (line.startsWith('diff --git ') ||
          line.startsWith('index ') ||
          line.startsWith('--- ') ||
          line.startsWith('+++ ')) {
        out.add(DiffLine(kind: DiffLineKind.fileHeader, text: line));
      } else if (line.startsWith('@@')) {
        out.add(DiffLine(kind: DiffLineKind.hunk, text: line));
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
}
