part of 'timeline_pane.dart';

enum MarkdownBlockKind { prose, code }

class MarkdownBlock {
  const MarkdownBlock.prose({required this.text})
      : kind = MarkdownBlockKind.prose,
        lang = '',
        isClosed = true;

  const MarkdownBlock.code({
    required this.lang,
    required this.text,
    this.isClosed = true,
  }) : kind = MarkdownBlockKind.code;

  final MarkdownBlockKind kind;
  final String lang;
  final String text;
  final bool isClosed;

  bool get isCode => kind == MarkdownBlockKind.code;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MarkdownBlock &&
          kind == other.kind &&
          lang == other.lang &&
          text == other.text &&
          isClosed == other.isClosed;

  @override
  int get hashCode => Object.hash(kind, lang, text, isClosed);
}

class MarkdownSplitResult {
  const MarkdownSplitResult({
    required this.settled,
    required this.activeTail,
    required this.settledLength,
    required this.settledEndsWithProse,
  });

  final List<MarkdownBlock> settled;
  final MarkdownBlock? activeTail;
  final int settledLength;
  final bool settledEndsWithProse;
}

final RegExp _openFenceRe = RegExp(r'^(`{3,}|~{3,})(.*)$');

bool _isClosingFence(String trimmedLeft, String fenceChar, int fenceLen) {
  if (trimmedLeft.length < fenceLen) return false;
  var count = 0;
  while (count < trimmedLeft.length && trimmedLeft[count] == fenceChar) {
    count++;
  }
  if (count < fenceLen) return false;
  for (var i = count; i < trimmedLeft.length; i++) {
    final code = trimmedLeft.codeUnitAt(i);
    if (code != 0x20 && code != 0x09) return false;
  }
  return true;
}

/// Splits Markdown [raw] into immutable [MarkdownSplitResult.settled] blocks
/// and a trailing [MarkdownSplitResult.activeTail] block so streaming updates
/// can incrementally parse only the unclosed tail without re-scanning earlier
/// settled blocks.
MarkdownSplitResult splitMarkdownBlocks(
  String raw, {
  bool parseFences = true,
  bool hasPriorProse = false,
}) {
  if (raw.isEmpty) {
    return MarkdownSplitResult(
      settled: const <MarkdownBlock>[],
      activeTail: null,
      settledLength: 0,
      settledEndsWithProse: hasPriorProse,
    );
  }

  final settled = <MarkdownBlock>[];
  final proseBuf = StringBuffer();
  final codeBuf = StringBuffer();

  var settledLength = 0;
  var priorProse = hasPriorProse;
  var inCode = false;
  var fenceChar = '';
  var fenceLen = 0;
  var codeLang = '';
  var codeHasLine = false;
  var proseHasContent = false;
  var pendingBlankLines = 0;

  var pos = 0;
  final len = raw.length;
  while (pos < len) {
    final nl = raw.indexOf('\n', pos);
    final lineEnd = nl == -1 ? len : nl;
    final nextPos = nl == -1 ? len : nl + 1;
    final rawLine = raw.substring(pos, lineEnd);
    final line = rawLine.endsWith('\r')
        ? rawLine.substring(0, rawLine.length - 1)
        : rawLine;
    final trimmedLeft = line.trimLeft();

    if (inCode) {
      if (_isClosingFence(trimmedLeft, fenceChar, fenceLen)) {
        settled.add(MarkdownBlock.code(
          lang: codeLang,
          text: codeBuf.toString().trimRight(),
          isClosed: true,
        ));
        settledLength = nextPos;
        priorProse = false;
        inCode = false;
        fenceChar = '';
        fenceLen = 0;
        codeLang = '';
        codeBuf.clear();
        codeHasLine = false;
        pendingBlankLines = 0;
      } else {
        if (codeHasLine) codeBuf.write('\n');
        codeBuf.write(line);
        codeHasLine = true;
      }
      pos = nextPos;
      continue;
    }

    if (parseFences) {
      final openMatch = _openFenceRe.firstMatch(trimmedLeft);
      if (openMatch != null) {
        final marker = openMatch.group(1)!;
        final info = openMatch.group(2)!;
        if (marker[0] == '~' || !info.contains('`')) {
          if (proseHasContent) {
            settled.add(MarkdownBlock.prose(
              text: proseBuf.toString().trimRight(),
            ));
            proseBuf.clear();
            proseHasContent = false;
            priorProse = true;
          }
          settledLength = pos;
          pendingBlankLines = 0;
          inCode = true;
          fenceChar = marker[0];
          fenceLen = marker.length;
          codeLang = info.trim();
          codeBuf.clear();
          codeHasLine = false;
          pos = nextPos;
          continue;
        }
      }
    }

    if (line.trim().isEmpty) {
      if (proseHasContent) {
        settled.add(MarkdownBlock.prose(
          text: proseBuf.toString().trimRight(),
        ));
        proseBuf.clear();
        proseHasContent = false;
        settledLength = pos;
        priorProse = true;
        pendingBlankLines = 1;
      } else {
        pendingBlankLines += 1;
      }
      pos = nextPos;
      continue;
    }

    if (!proseHasContent) {
      if (priorProse && pendingBlankLines > 0) {
        for (var i = 0; i < pendingBlankLines; i++) {
          proseBuf.write('\n');
        }
      }
      pendingBlankLines = 0;
      proseHasContent = true;
      proseBuf.write(line);
    } else {
      proseBuf.write('\n');
      proseBuf.write(line);
    }
    pos = nextPos;
  }

  MarkdownBlock? activeTail;
  if (inCode) {
    activeTail = MarkdownBlock.code(
      lang: codeLang,
      text: codeBuf.toString().trimRight(),
      isClosed: false,
    );
  } else if (proseHasContent) {
    activeTail = MarkdownBlock.prose(
      text: proseBuf.toString().trimRight(),
    );
  }

  return MarkdownSplitResult(
    settled: List<MarkdownBlock>.unmodifiable(settled),
    activeTail: activeTail,
    settledLength: settledLength,
    settledEndsWithProse: priorProse,
  );
}

Widget _buildMarkdownBlockWidget(MarkdownBlock block, {Key? key}) {
  if (block.isCode) {
    return _CodeBlockCard(key: key, lang: block.lang, text: block.text);
  }
  if (block.text.trim().isEmpty) {
    return SizedBox.shrink(key: key);
  }
  return _MarkdownProse(key: key, text: block.text);
}

class FormattedMarkdownBody extends StatefulWidget {
  const FormattedMarkdownBody({
    super.key,
    required this.body,
    required this.parseFences,
  });

  final String body;
  final bool parseFences;

  @override
  State<FormattedMarkdownBody> createState() => _FormattedMarkdownBodyState();
}

class _FormattedMarkdownBodyState extends State<FormattedMarkdownBody> {
  String _lastBody = '';
  bool _lastParseFences = true;
  bool _initialized = false;
  String _settledPrefix = '';
  bool _settledEndsWithProse = false;
  List<MarkdownBlock> _settledBlocks = <MarkdownBlock>[];
  MarkdownBlock? _activeTail;

  @override
  void initState() {
    super.initState();
    _syncBlocks();
  }

  @override
  void didUpdateWidget(covariant FormattedMarkdownBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.body != widget.body ||
        oldWidget.parseFences != widget.parseFences) {
      _syncBlocks();
    }
  }

  void _syncBlocks() {
    if (_initialized &&
        widget.body == _lastBody &&
        widget.parseFences == _lastParseFences) {
      return;
    }

    if (_initialized &&
        widget.parseFences == _lastParseFences &&
        _settledPrefix.isNotEmpty &&
        widget.body.length >= _settledPrefix.length &&
        widget.body.startsWith(_settledPrefix)) {
      final tailRaw = widget.body.substring(_settledPrefix.length);
      final delta = splitMarkdownBlocks(
        tailRaw,
        parseFences: widget.parseFences,
        hasPriorProse: _settledEndsWithProse,
      );
      if (delta.settled.isNotEmpty) {
        _settledBlocks.addAll(delta.settled);
      }
      if (delta.settledLength > 0) {
        _settledPrefix = widget.body.substring(
          0,
          _settledPrefix.length + delta.settledLength,
        );
        _settledEndsWithProse = delta.settledEndsWithProse;
      }
      _activeTail = delta.activeTail;
    } else {
      final res = splitMarkdownBlocks(
        widget.body,
        parseFences: widget.parseFences,
      );
      _settledBlocks = List<MarkdownBlock>.of(res.settled);
      _settledPrefix = res.settledLength > 0
          ? widget.body.substring(0, res.settledLength)
          : '';
      _settledEndsWithProse = res.settledEndsWithProse;
      _activeTail = res.activeTail;
    }

    _lastBody = widget.body;
    _lastParseFences = widget.parseFences;
    _initialized = true;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < _settledBlocks.length; i++)
          _MemoizedMarkdownBlock(
            key: ValueKey('md-settled-$i'),
            block: _settledBlocks[i],
          ),
        if (_activeTail != null)
          _buildMarkdownBlockWidget(
            _activeTail!,
            key: const ValueKey('md-tail'),
          ),
      ],
    );
  }
}

class _MemoizedMarkdownBlock extends StatefulWidget {
  const _MemoizedMarkdownBlock({super.key, required this.block});

  final MarkdownBlock block;

  @override
  State<_MemoizedMarkdownBlock> createState() => _MemoizedMarkdownBlockState();
}

class _MemoizedMarkdownBlockState extends State<_MemoizedMarkdownBlock> {
  MarkdownBlock? _cachedBlock;
  RuyiPalette? _cachedPalette;
  Locale? _cachedLocale;
  Widget? _cachedChild;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final locale = Localizations.maybeLocaleOf(context);
    if (_cachedChild == null ||
        _cachedBlock != widget.block ||
        _cachedPalette != palette ||
        _cachedLocale != locale) {
      _cachedBlock = widget.block;
      _cachedPalette = palette;
      _cachedLocale = locale;
      _cachedChild = _buildMarkdownBlockWidget(widget.block);
    }
    return _cachedChild!;
  }
}

class _CodeBlockCard extends StatefulWidget {
  const _CodeBlockCard({super.key, required this.lang, required this.text});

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
  const _MarkdownProse({super.key, required this.text});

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
