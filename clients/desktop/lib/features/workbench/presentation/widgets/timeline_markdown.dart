part of 'timeline_pane.dart';

class FormattedMarkdownBody extends StatelessWidget {
  const FormattedMarkdownBody({super.key, required this.body, required this.parseFences});

  final String body;
  final bool parseFences;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final segments = parseFences
        ? _splitCodeFences(body)
        : [(isCode: false, lang: '', text: body)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final seg in segments)
          if (seg.isCode)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(
                color: palette.bgCode,
                border: Border.all(color: palette.borderHairline),
                borderRadius: BorderRadius.circular(10),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: palette.bgSubtle.withValues(alpha: 0.55),
                      border: Border(
                        bottom: BorderSide(color: palette.borderHairline),
                      ),
                    ),
                    child: Row(
                      children: [
                        Text(
                          seg.lang.isEmpty ? 'code' : seg.lang,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            fontFamily: 'Menlo',
                            color: palette.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        _CopyCodeButton(text: seg.text, label: l10n.copy),
                      ],
                    ),
                  ),
                  if (seg.lang.toLowerCase() == 'mermaid')
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
                      child: MermaidPreview(source: seg.text),
                    ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.all(12),
                    child: Text.rich(
                      highlightCode(
                        seg.text,
                        palette: palette,
                        baseStyle: TextStyle(
                          fontSize: 12,
                          height: 1.55,
                          fontFamily: 'Menlo',
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (seg.text.trim().isNotEmpty)
            _MarkdownProse(text: seg.text),
      ],
    );
  }

  static List<({bool isCode, String lang, String text})> _splitCodeFences(String raw) {
    final lines = raw.split('\n');
    final out = <({bool isCode, String lang, String text})>[];
    final buf = StringBuffer();
    var inCode = false;
    var lang = '';

    void flushText() {
      if (buf.isEmpty) return;
      out.add((isCode: false, lang: '', text: buf.toString().trimRight()));
      buf.clear();
    }

    void flushCode() {
      out.add((isCode: true, lang: lang, text: buf.toString().trimRight()));
      buf.clear();
    }

    for (final line in lines) {
      final trimmed = line.trimLeft();
      if (trimmed.startsWith('```')) {
        if (!inCode) {
          flushText();
          inCode = true;
          lang = trimmed.substring(3).trim();
        } else {
          flushCode();
          inCode = false;
          lang = '';
        }
        continue;
      }
      if (buf.isNotEmpty) buf.write('\n');
      buf.write(line);
    }
    if (inCode) {
      flushCode();
    } else {
      flushText();
    }
    return out;
  }
}

class _MarkdownProse extends StatelessWidget {
  const _MarkdownProse({required this.text});

  final String text;

  static final RegExp _orderedListRe = RegExp(r'^(\s*)(\d+)\.\s+(.*)$');
  static final RegExp _taskListRe = RegExp(r'^(\s*)[-*+]\s+\[([ xX])\]\s+(.*)$');
  static final RegExp _bulletListRe = RegExp(r'^(\s*)[-*+]\s+(.*)$');
  static final RegExp _hrRe = RegExp(r'^\s*([-*_])\1{2,}\s*$');
  static final RegExp _inlineRe = RegExp(
    r'(\[[^\]]+\]\([^)\s]+\)|\*\*[^*]+\*\*|~~[^~]+~~|`[^`]+`|\*[^*]+\*)',
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final lines = text.split('\n');
    final widgets = <Widget>[];
    var i = 0;
    while (i < lines.length) {
      final line = lines[i].trimRight();
      // Detect simple GFM pipe tables.
      if (line.contains('|') &&
          i + 1 < lines.length &&
          lines[i + 1].contains('|') &&
          lines[i + 1].contains('---')) {
        final tableLines = <String>[line];
        i += 2; // skip separator row
        while (i < lines.length && lines[i].contains('|')) {
          tableLines.add(lines[i].trimRight());
          i++;
        }
        widgets.add(_buildTable(palette, tableLines));
        continue;
      }
      widgets.add(_buildLine(palette, line));
      i++;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: widgets,
    );
  }

  Widget _buildTable(RuyiPalette palette, List<String> rows) {
    List<String> splitRow(String raw) {
      var trimmed = raw.trim();
      if (trimmed.startsWith('|')) trimmed = trimmed.substring(1);
      if (trimmed.endsWith('|')) {
        trimmed = trimmed.substring(0, trimmed.length - 1);
      }
      return trimmed.split('|').map((c) => c.trim()).toList(growable: false);
    }

    final header = splitRow(rows.first);
    final bodyRows = rows.skip(1).map(splitRow).toList(growable: false);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: palette.borderHairline),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 34,
          dataRowMinHeight: 30,
          dataRowMaxHeight: 52,
          horizontalMargin: 12,
          columnSpacing: 18,
          headingRowColor: WidgetStatePropertyAll(palette.bgSidebar),
          columns: [
            for (final h in header)
              DataColumn(
                label: Text(
                  h,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
              ),
          ],
          rows: [
            for (final r in bodyRows)
              DataRow(
                cells: [
                  for (var c = 0; c < header.length; c++)
                    DataCell(
                      _richLine(
                        palette,
                        c < r.length ? r[c] : '',
                        TextStyle(fontSize: 12, color: palette.textPrimary),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLine(RuyiPalette palette, String line) {
    final trimmed = line.trimRight();
    if (trimmed.trim().isEmpty) {
      return const SizedBox(height: 6);
    }
    if (_hrRe.hasMatch(trimmed)) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Divider(height: 1, color: palette.borderHairline),
      );
    }
    if (trimmed.startsWith('### ')) {
      return Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: _richLine(
          palette,
          trimmed.substring(4),
          TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            height: 1.4,
            color: palette.textPrimary,
          ),
        ),
      );
    }
    if (trimmed.startsWith('## ')) {
      return Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 3),
        child: _richLine(
          palette,
          trimmed.substring(3),
          TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            height: 1.35,
            color: palette.textPrimary,
          ),
        ),
      );
    }
    if (trimmed.startsWith('# ')) {
      return Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 4),
        child: _richLine(
          palette,
          trimmed.substring(2),
          TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            height: 1.3,
            color: palette.textPrimary,
          ),
        ),
      );
    }
    if (trimmed.startsWith('> ')) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.only(left: 10, top: 2, bottom: 2),
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: palette.borderStrong, width: 3)),
        ),
        child: _richLine(
          palette,
          trimmed.substring(2),
          TextStyle(
            fontSize: 13,
            height: 1.5,
            color: palette.textSecondary,
          ),
        ),
      );
    }
    final task = _taskListRe.firstMatch(trimmed);
    if (task != null) {
      final indent = (task.group(1)?.length ?? 0) * 6.0;
      final checked = (task.group(2) ?? '').toLowerCase() == 'x';
      return Padding(
        padding: EdgeInsets.only(left: 6 + indent, top: 1.5, bottom: 1.5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 3, right: 6),
              child: HugeIcon(
                icon: checked
                    ? RuyiIcons.checkSquare
                    : RuyiIcons.square,
                size: 14.5,
                color: checked ? palette.success : palette.textMuted,
              ),
            ),
            Expanded(
              child: _richLine(
                palette,
                task.group(3) ?? '',
                TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: checked ? palette.textMuted : palette.textPrimary,
                  decoration: checked ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
          ],
        ),
      );
    }
    final bullet = _bulletListRe.firstMatch(trimmed);
    if (bullet != null) {
      final indent = (bullet.group(1)?.length ?? 0) * 6.0;
      return Padding(
        padding: EdgeInsets.only(left: 6 + indent, top: 1.5, bottom: 1.5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '• ',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: palette.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
            Expanded(
              child: _richLine(
                palette,
                bullet.group(2) ?? '',
                TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
        ),
      );
    }
    final ordered = _orderedListRe.firstMatch(trimmed);
    if (ordered != null) {
      final indent = (ordered.group(1)?.length ?? 0) * 6.0;
      return Padding(
        padding: EdgeInsets.only(left: 6 + indent, top: 1.5, bottom: 1.5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${ordered.group(2)}. ',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: palette.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            Expanded(
              child: _richLine(
                palette,
                ordered.group(3) ?? '',
                TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: _richLine(
        palette,
        trimmed,
        TextStyle(
          fontSize: 13.5,
          height: 1.55,
          color: palette.textPrimary,
        ),
      ),
    );
  }

  Widget _richLine(RuyiPalette palette, String raw, TextStyle base) {
    if (!raw.contains('`') &&
        !raw.contains('*') &&
        !raw.contains('~') &&
        !raw.contains('[')) {
      return Text(raw, style: base);
    }
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final m in _inlineRe.allMatches(raw)) {
      if (m.start > cursor) {
        spans.add(TextSpan(text: raw.substring(cursor, m.start)));
      }
      final tok = m.group(0)!;
      if (tok.startsWith('[')) {
        final closeBracket = tok.indexOf('](');
        if (closeBracket > 1 && tok.endsWith(')')) {
          final label = tok.substring(1, closeBracket);
          final url = tok.substring(closeBracket + 2, tok.length - 1);
          spans.add(WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: InkWell(
              onTap: () => MacosBridge.openUrl(url),
              child: Text(
                label,
                style: base.copyWith(
                  color: palette.blue,
                  decoration: TextDecoration.underline,
                  decorationColor: palette.blue.withValues(alpha: 0.6),
                ),
              ),
            ),
          ));
        } else {
          spans.add(TextSpan(text: tok));
        }
      } else if (tok.startsWith('**') && tok.endsWith('**') && tok.length > 4) {
        spans.add(TextSpan(
          text: tok.substring(2, tok.length - 2),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ));
      } else if (tok.startsWith('~~') && tok.endsWith('~~') && tok.length > 4) {
        spans.add(TextSpan(
          text: tok.substring(2, tok.length - 2),
          style: const TextStyle(decoration: TextDecoration.lineThrough),
        ));
      } else if (tok.startsWith('`') && tok.endsWith('`') && tok.length > 2) {
        spans.add(TextSpan(
          text: tok.substring(1, tok.length - 1),
          style: TextStyle(
            fontFamily: 'Menlo',
            fontSize: 12,
            backgroundColor: palette.bgSubtle,
            color: palette.textPrimary,
          ),
        ));
      } else if (tok.startsWith('*') && tok.endsWith('*') && tok.length > 2) {
        spans.add(TextSpan(
          text: tok.substring(1, tok.length - 1),
          style: const TextStyle(fontStyle: FontStyle.italic),
        ));
      } else {
        spans.add(TextSpan(text: tok));
      }
      cursor = m.end;
    }
    if (cursor < raw.length) {
      spans.add(TextSpan(text: raw.substring(cursor)));
    }
    return Text.rich(TextSpan(style: base, children: spans));
  }
}

class _CopyCodeButton extends StatefulWidget {
  const _CopyCodeButton({required this.text, required this.label});

  final String text;
  final String label;

  @override
  State<_CopyCodeButton> createState() => _CopyCodeButtonState();
}

class _CopyCodeButtonState extends State<_CopyCodeButton> {
  bool _copied = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _copy() {
    Clipboard.setData(ClipboardData(text: widget.text));
    setState(() => _copied = true);
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(5),
      child: InkWell(
        onTap: _copy,
        borderRadius: BorderRadius.circular(5),
        hoverColor: palette.bgHover,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              HugeIcon(
                icon: _copied
                    ? RuyiIcons.check
                    : RuyiIcons.copy,
                size: 12,
                color: _copied ? palette.success : palette.textSecondary,
              ),
              const SizedBox(width: 4),
              Text(
                _copied ? tr(context, en: 'Copied', zh: '已复制') : widget.label,
                style: TextStyle(
                  fontSize: 11,
                  color: _copied ? palette.success : palette.textSecondary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
