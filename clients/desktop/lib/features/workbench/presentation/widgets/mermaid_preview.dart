import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';

class MermaidNode {
  const MermaidNode({required this.id, required this.label});

  final String id;
  final String label;
}

class MermaidEdge {
  const MermaidEdge({required this.from, required this.to, this.label = ''});

  final String from;
  final String to;
  final String label;
}

class MermaidGraph {
  const MermaidGraph({
    required this.direction,
    required this.nodes,
    required this.edges,
    required this.ranks,
    this.parsed = true,
  });

  final String direction;
  final Map<String, MermaidNode> nodes;
  final List<MermaidEdge> edges;
  final List<List<String>> ranks;
  final bool parsed;
}

final RegExp _nodeToken = RegExp(
  r'([A-Za-z0-9_]+)(?:\s*(?:\[([^\]]*)\]|\(([^)]*)\)|\{([^}]*)\}))?',
);

MermaidGraph parseMermaidFlowchart(String source) {
  var direction = 'TD';
  var sawHeader = false;
  var unsupported = false;
  final nodes = <String, MermaidNode>{};
  final edges = <MermaidEdge>[];

  void touch(String id, String? label) {
    final existing = nodes[id];
    final nextLabel = (label != null && label.trim().isNotEmpty)
        ? label.trim()
        : (existing?.label ?? id);
    nodes[id] = MermaidNode(id: id, label: nextLabel);
  }

  for (final raw in source.split('\n')) {
    var line = raw.trim();
    if (line.isEmpty || line.startsWith('%%')) continue;
    if (line.endsWith(';')) line = line.substring(0, line.length - 1).trim();
    final lower = line.toLowerCase();
    if (!sawHeader && (lower.startsWith('flowchart') || lower.startsWith('graph'))) {
      sawHeader = true;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length > 1) {
        final dir = parts[1].toUpperCase();
        direction = dir == 'LR' || dir == 'RL' ? 'LR' : 'TD';
      }
      continue;
    }
    if (lower.startsWith('flowchart') ||
        lower.startsWith('graph ')) {
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length > 1) {
        final dir = parts[1].toUpperCase();
        direction = dir == 'LR' || dir == 'RL' ? 'LR' : 'TD';
      }
      continue;
    }
    if (RegExp(r'^(subgraph|end|classDef|class |style |linkStyle|click |direction )')
        .hasMatch(line)) {
      continue;
    }
    if (lower.startsWith('sequencediagram') ||
        lower.startsWith('gantt') ||
        lower.startsWith('statediagram') ||
        lower.startsWith('classdiagram') ||
        lower.startsWith('erdiagram') ||
        lower.startsWith('pie')) {
      unsupported = true;
      break;
    }
    var scanLine = line;
    for (final m in RegExp(r'--\s+([^->]+?)\s+-->').allMatches(line).toList().reversed) {
      final start = m.start + 2;
      final end = m.end - 3;
      if (end > start) {
        scanLine = scanLine.replaceRange(start, end, ' ' * (end - start));
      }
    }
    final matches = _nodeToken.allMatches(scanLine).toList();
    if (matches.isEmpty) continue;
    final tokens = <({String id, String? label, int start, int end})>[];
    for (final m in matches) {
      // Skip tokens inside edge labels like `-->|yes|`.
      if ((m.start > 0 && line[m.start - 1] == '|') ||
          (m.end < line.length && line[m.end] == '|')) {
        continue;
      }
      final id = m.group(1)!;
      if (const {'flowchart', 'graph'}.contains(id.toLowerCase())) continue;
      String? label;
      if (m.group(2) != null) {
        label = m.group(2)!.replaceAll('"', '').trim();
      } else if (m.group(3) != null) {
        label = m.group(3)!.replaceAll('"', '').trim();
      } else if (m.group(4) != null) {
        label = m.group(4)!.replaceAll('"', '').trim();
      }
      tokens.add((id: id, label: label, start: m.start, end: m.end));
    }
    if (tokens.isEmpty) continue;
    if (tokens.length == 1) {
      if (tokens.first.label != null && tokens.first.label!.isNotEmpty) {
        touch(tokens.first.id, tokens.first.label);
      }
      continue;
    }
    touch(tokens.first.id, tokens.first.label);
    for (var i = 0; i + 1 < tokens.length; i++) {
      final a = tokens[i];
      final b = tokens[i + 1];
      final slice = line.substring(a.end, b.start);
      final isArrow = RegExp(r'(-{2,}>?|={2,}>?|-\.-+>?|--+>\|?|--\s+\S+\s+-->)')
          .hasMatch(slice.trim());
      if (!isArrow) continue;
      touch(b.id, b.label);
      var edgeLabel = '';
      final pipe = RegExp(r'\|([^|]*)\|').firstMatch(slice);
      if (pipe != null) {
        edgeLabel = pipe.group(1)!.trim();
      } else {
        final dashed = RegExp(r'--\s+([^->]+?)\s+-->').firstMatch(slice);
        if (dashed != null) edgeLabel = dashed.group(1)!.trim();
      }
      edges.add(MermaidEdge(from: a.id, to: b.id, label: edgeLabel));
    }
  }

  if (unsupported || nodes.isEmpty) {
    return MermaidGraph(
      direction: direction,
      nodes: const {},
      edges: const [],
      ranks: const [],
      parsed: false,
    );
  }

  // Longest-path layering from roots (handles simple DAGs; cycles are bounded).
  final rank = <String, int>{for (final id in nodes.keys) id: 0};
  for (var iter = 0; iter < nodes.length && iter < 64; iter++) {
    var changed = false;
    for (final e in edges) {
      if (!nodes.containsKey(e.from) || !nodes.containsKey(e.to)) continue;
      final candidate = (rank[e.from] ?? 0) + 1;
      if (candidate > (rank[e.to] ?? 0)) {
        rank[e.to] = candidate;
        changed = true;
      }
    }
    if (!changed) break;
  }
  final maxRank = rank.values.fold<int>(0, (a, b) => a > b ? a : b);
  final ranks = <List<String>>[
    for (var r = 0; r <= maxRank; r++)
      [
        for (final id in nodes.keys)
          if (rank[id] == r) id,
      ],
  ];
  return MermaidGraph(
    direction: direction,
    nodes: nodes,
    edges: edges,
    ranks: ranks,
    parsed: !unsupported || nodes.isNotEmpty,
  );
}

/// Lightweight native preview for Mermaid flowcharts (TD/TB/LR subset).
class MermaidPreview extends StatelessWidget {
  const MermaidPreview({super.key, required this.source});

  final String source;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final graph = parseMermaidFlowchart(source);
    if (!graph.parsed) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: palette.bgSidebar,
          borderRadius: BorderRadius.circular(RuyiRadius.md),
          border: Border.all(color: palette.borderHairline),
        ),
        child: Text(
          tr(
            context,
            en: 'Mermaid preview supports flowchart/graph diagrams. Showing source only.',
            zh: 'Mermaid 预览支持 flowchart/graph 流程图，当前仅显示源码。',
          ),
          style: RuyiTextStyles.caption.copyWith( color: palette.textMuted),
        ),
      );
    }

    Widget nodeBox(String id) {
      final node = graph.nodes[id]!;
      return Semantics(
        label: node.label,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: palette.accentSoft,
            borderRadius: BorderRadius.circular(RuyiRadius.md),
            border: Border.all(color: palette.accent.withValues(alpha: 0.45)),
            boxShadow: context.tokens.elevationLow,
          ),
          child: Text(
            node.label,
            style: RuyiTextStyles.caption.copyWith(
              
              fontWeight: FontWeight.w500,
              color: palette.textPrimary,
            ),
          ),
        ),
      );
    }

    String edgeLabelsBetween(int fromRank) {
      return graph.edges
          .where((e) =>
              e.label.isNotEmpty &&
              graph.ranks.indexWhere((r) => r.contains(e.from)) == fromRank &&
              graph.ranks.indexWhere((r) => r.contains(e.to)) == fromRank + 1)
          .map((e) => e.label)
          .toSet()
          .join(' · ');
    }

    final children = <Widget>[];
    if (graph.direction == 'LR') {
      final cols = <Widget>[];
      for (var i = 0; i < graph.ranks.length; i++) {
        if (i > 0) {
          final labels = edgeLabelsBetween(i - 1);
          cols.add(Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              HugeIcon(icon: RuyiIcons.chevronRight, size: 15, color: palette.textMuted),
              if (labels.isNotEmpty)
                Text(
                  labels,
                  style: RuyiTextStyles.micro.copyWith( color: palette.textMuted),
                ),
            ],
          ));
        }
        cols.add(Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final id in graph.ranks[i])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: nodeBox(id),
              ),
          ],
        ));
      }
      children.add(SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: cols,
        ),
      ));
    } else {
      for (var i = 0; i < graph.ranks.length; i++) {
        if (i > 0) {
          final labels = edgeLabelsBetween(i - 1);
          children.add(Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              HugeIcon(icon: RuyiIcons.arrowDown, size: 15, color: palette.textMuted),
              if (labels.isNotEmpty)
                Text(
                  labels,
                  style: RuyiTextStyles.micro.copyWith( color: palette.textMuted),
                ),
            ],
          ));
        }
        children.add(Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [for (final id in graph.ranks[i]) nodeBox(id)],
        ));
      }
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: palette.bgSidebar,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        border: Border.all(color: palette.borderHairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HugeIcon(icon: RuyiIcons.gitBranch, size: 13, color: palette.accent),
              const SizedBox(width: 5),
              Text(
                tr(context, en: 'Mermaid flowchart preview', zh: 'Mermaid 流程图预览'),
                style: RuyiTextStyles.micro.copyWith(
                  
                  fontWeight: FontWeight.w600,
                  color: palette.textSecondary,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
                decoration: BoxDecoration(
                  color: palette.bgCanvas,
                  borderRadius: BorderRadius.circular(RuyiRadius.xs),
                  border: Border.all(color: palette.borderHairline),
                ),
                child: Text(
                  graph.direction,
                  style: RuyiTextStyles.micro.copyWith(
                    
                    fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final child in children) ...[
            Center(child: child),
            const SizedBox(height: 4),
          ],
        ],
      ),
    );
  }
}
