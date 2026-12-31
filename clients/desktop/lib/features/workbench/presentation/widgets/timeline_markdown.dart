part of 'timeline_pane.dart';

class FormattedMarkdownBody extends StatelessWidget {
  const FormattedMarkdownBody({super.key, required this.body, required this.parseFences});

  final String body;
  final bool parseFences;

  @override
  Widget build(BuildContext context) {
    final segments = parseFences
        ? _splitCodeFences(body)
        : [(isCode: false, lang: '', text: body)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final seg in segments)
          if (seg.isCode)
            _CodeBlockCard(lang: seg.lang, text: seg.text)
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

class _CodeBlockCard extends StatefulWidget {
  const _CodeBlockCard({required this.lang, required this.text});

  final String lang;
  final String text;

  @override
  State<_CodeBlockCard> createState() => _CodeBlockCardState();
}

class _CodeBlockCardState extends State<_CodeBlockCard> {
  final ScrollController _scrollCtrl = ScrollController();
  bool _wrap = false;
  bool _hovered = false;
  bool _scrolling = false;
  bool _showLeftFade = false;
  bool _showRightFade = false;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_updateFades);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateFades());
  }

  @override
  void didUpdateWidget(covariant _CodeBlockCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _updateFades());
    }
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_updateFades);
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _updateFades() {
    if (!mounted || !_scrollCtrl.hasClients) return;
    final pos = _scrollCtrl.position;
    final left = pos.pixels > 2;
    final right = pos.maxScrollExtent > 2 && pos.pixels < pos.maxScrollExtent - 2;
    if (left != _showLeftFade || right != _showRightFade) {
      setState(() {
        _showLeftFade = left;
        _showRightFade = right;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final codeSpan = highlightCode(
      widget.text,
      palette: palette,
      baseStyle: RuyiTextStyles.mono.copyWith(
        
        height: 1.55,
        fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
        color: palette.textPrimary,
      ),
    );
    final showThumb = _hovered || _scrolling;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: palette.bgCode,
        border: Border.all(color: palette.borderHairline),
        borderRadius: BorderRadius.circular(RuyiRadius.md),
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
                  widget.lang.isEmpty ? 'code' : widget.lang,
                  style: RuyiTextStyles.caption.copyWith(
                    
                    fontWeight: FontWeight.w500,
                    fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                    color: palette.textSecondary,
                  ),
                ),
                const Spacer(),
                Tooltip(
                  message: _wrap
                      ? tr(context, en: 'Disable line wrap', zh: '关闭自动换行')
                      : tr(context, en: 'Wrap long lines', zh: '自动换行'),
                  child: Material(
                    color: _wrap ? palette.accentSoft : Colors.transparent,
                    borderRadius: BorderRadius.circular(RuyiRadius.sm),
                    child: InkWell(
                      onTap: () {
                        setState(() => _wrap = !_wrap);
                        if (!_wrap) {
                          WidgetsBinding.instance.addPostFrameCallback((_) => _updateFades());
                        }
                      },
                      borderRadius: BorderRadius.circular(RuyiRadius.sm),
                      hoverColor: palette.bgHover,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        child: Text(
                          tr(context, en: 'Wrap', zh: '换行'),
                          style: RuyiTextStyles.caption.copyWith(
                            
                            color: _wrap ? palette.accent : palette.textSecondary,
                            fontWeight: _wrap ? FontWeight.w600 : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                _CopyCodeButton(text: widget.text, label: l10n.copy),
              ],
            ),
          ),
          if (widget.lang.toLowerCase() == 'mermaid')
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: MermaidPreview(source: widget.text),
            ),
          if (_wrap)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text.rich(codeSpan, softWrap: true),
            )
          else
            MouseRegion(
              onEnter: (_) {
                setState(() => _hovered = true);
                _updateFades();
              },
              onExit: (_) => setState(() => _hovered = false),
              child: Tooltip(
                message: tr(
                  context,
                  en: 'Shift+scroll or drag the scrollbar to pan',
                  zh: 'Shift+滚轮或拖动滚动条可横向滚动',
                ),
                waitDuration: const Duration(milliseconds: 500),
                child: NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n is ScrollStartNotification || n is ScrollUpdateNotification) {
                      if (!_scrolling) setState(() => _scrolling = true);
                      _updateFades();
                    } else if (n is ScrollEndNotification) {
                      if (_scrolling) setState(() => _scrolling = false);
                      _updateFades();
                    } else if (n is ScrollMetricsNotification) {
                      WidgetsBinding.instance.addPostFrameCallback((_) => _updateFades());
                    }
                    return false;
                  },
                  child: Stack(
                    children: [
                      Scrollbar(
                        controller: _scrollCtrl,
                        thumbVisibility: showThumb,
                        interactive: true,
                        scrollbarOrientation: ScrollbarOrientation.bottom,
                        child: SingleChildScrollView(
                          controller: _scrollCtrl,
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                          child: Text.rich(codeSpan),
                        ),
                      ),
                      if (_showLeftFade)
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          child: IgnorePointer(
                            child: Container(
                              width: 24,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [
                                    palette.bgCode,
                                    palette.bgCode.withValues(alpha: 0),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (_showRightFade)
                        Positioned(
                          right: 0,
                          top: 0,
                          bottom: 0,
                          child: IgnorePointer(
                            child: Container(
                              width: 24,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerRight,
                                  end: Alignment.centerLeft,
                                  colors: [
                                    palette.bgCode,
                                    palette.bgCode.withValues(alpha: 0),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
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
        widgets.add(_MarkdownTableCard(rows: tableLines));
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
          RuyiTextStyles.title.copyWith(
            
            fontWeight: FontWeight.w600,
            height: 1.4,
            color: palette.textPrimary,
          ),
        ),
      );
    }
    if (trimmed.startsWith('## ')) {
      return Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 4),
        child: _richLine(
          palette,
          trimmed.substring(3),
          RuyiTextStyles.section.copyWith(
            
            fontWeight: FontWeight.w600,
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
          RuyiTextStyles.section.copyWith(
            
            fontWeight: FontWeight.w700,
            height: 1.3,
            color: palette.textPrimary,
          ),
        ),
      );
    }
    if (trimmed.startsWith('> ')) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.only(left: 8, top: 2, bottom: 2),
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: palette.borderStrong, width: 3)),
        ),
        child: _richLine(
          palette,
          trimmed.substring(2),
          RuyiTextStyles.body.copyWith(
            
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
              padding: const EdgeInsets.only(top: 4, right: 6),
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
                RuyiTextStyles.body.copyWith(
                  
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
              style: RuyiTextStyles.body.copyWith(
                
                height: 1.5,
                color: palette.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
            Expanded(
              child: _richLine(
                palette,
                bullet.group(2) ?? '',
                RuyiTextStyles.body.copyWith(
                  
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
              style: RuyiTextStyles.body.copyWith(
                
                height: 1.5,
                color: palette.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            Expanded(
              child: _richLine(
                palette,
                ordered.group(3) ?? '',
                RuyiTextStyles.body.copyWith(
                  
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
        RuyiTextStyles.body.copyWith(
          
          height: 1.55,
          color: palette.textPrimary,
        ),
      ),
    );
  }

  static Widget _richLine(
    RuyiPalette palette,
    String raw,
    TextStyle base, {
    bool softWrap = true,
  }) {
    if (!raw.contains('`') &&
        !raw.contains('*') &&
        !raw.contains('~') &&
        !raw.contains('[')) {
      return Text(raw, style: base, softWrap: softWrap);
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
            child: Tooltip(
              message: url,
              waitDuration: const Duration(milliseconds: 450),
              child: InkWell(
                borderRadius: RuyiRadius.radiusXs,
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
          style: RuyiTextStyles.mono.copyWith(
            fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
            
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
    return Text.rich(TextSpan(style: base, children: spans), softWrap: softWrap);
  }
}

class _MarkdownTableCard extends StatefulWidget {
  const _MarkdownTableCard({required this.rows});

  final List<String> rows;

  @override
  State<_MarkdownTableCard> createState() => _MarkdownTableCardState();
}

class _MarkdownTableCardState extends State<_MarkdownTableCard> {
  final ScrollController _scrollCtrl = ScrollController();
  bool _hovered = false;
  bool _scrolling = false;
  bool _showLeftFade = false;
  bool _showRightFade = false;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_updateFades);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateFades());
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_updateFades);
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _updateFades() {
    if (!mounted || !_scrollCtrl.hasClients) return;
    final pos = _scrollCtrl.position;
    final left = pos.pixels > 2;
    final right = pos.maxScrollExtent > 2 && pos.pixels < pos.maxScrollExtent - 2;
    if (left != _showLeftFade || right != _showRightFade) {
      setState(() {
        _showLeftFade = left;
        _showRightFade = right;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    List<String> splitRow(String raw) {
      var trimmed = raw.trim();
      if (trimmed.startsWith('|')) trimmed = trimmed.substring(1);
      if (trimmed.endsWith('|')) {
        trimmed = trimmed.substring(0, trimmed.length - 1);
      }
      return trimmed.split('|').map((c) => c.trim()).toList(growable: false);
    }

    final header = splitRow(widget.rows.first);
    final bodyRows = widget.rows.skip(1).map(splitRow).toList(growable: false);
    final showThumb = _hovered || _scrolling;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: palette.borderHairline),
        borderRadius: BorderRadius.circular(RuyiRadius.md),
      ),
      clipBehavior: Clip.antiAlias,
      child: MouseRegion(
        onEnter: (_) {
          setState(() => _hovered = true);
          _updateFades();
        },
        onExit: (_) => setState(() => _hovered = false),
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n is ScrollStartNotification || n is ScrollUpdateNotification) {
              if (!_scrolling) setState(() => _scrolling = true);
              _updateFades();
            } else if (n is ScrollEndNotification) {
              if (_scrolling) setState(() => _scrolling = false);
              _updateFades();
            } else if (n is ScrollMetricsNotification) {
              WidgetsBinding.instance.addPostFrameCallback((_) => _updateFades());
            }
            return false;
          },
          child: Stack(
            children: [
              Scrollbar(
                controller: _scrollCtrl,
                thumbVisibility: showThumb,
                interactive: true,
                scrollbarOrientation: ScrollbarOrientation.bottom,
                child: SingleChildScrollView(
                  controller: _scrollCtrl,
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    headingRowHeight: 36,
                    dataRowMinHeight: 32,
                    dataRowMaxHeight: 72,
                    horizontalMargin: 12,
                    columnSpacing: 18,
                    headingRowColor: WidgetStatePropertyAll(palette.bgSidebar),
                    columns: [
                      for (final h in header)
                        DataColumn(
                          label: Text(
                            h,
                            style: RuyiTextStyles.bodySmall.copyWith(
                              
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
                                ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 320),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 4),
                                    child: _MarkdownProse._richLine(
                                      palette,
                                      c < r.length ? r[c] : '',
                                      RuyiTextStyles.label.copyWith(
                                        
                                        height: 1.35,
                                        color: palette.textPrimary,
                                      ),
                                      softWrap: true,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              if (_showLeftFade)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: Container(
                      width: 24,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: [
                            palette.bgCanvas,
                            palette.bgCanvas.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (_showRightFade)
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: Container(
                      width: 24,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerRight,
                          end: Alignment.centerLeft,
                          colors: [
                            palette.bgCanvas,
                            palette.bgCanvas.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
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
      borderRadius: BorderRadius.circular(RuyiRadius.sm),
      child: InkWell(
        onTap: _copy,
        borderRadius: BorderRadius.circular(RuyiRadius.sm),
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
                style: RuyiTextStyles.caption.copyWith(
                  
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
