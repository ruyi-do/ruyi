import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/code_highlighter.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../core/widgets/ruyi_dialog_controls.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import 'mermaid_preview.dart';
import 'timeline_pane.dart';

Future<void> showRuyiFilePreview(
  BuildContext context, {
  required String workspaceRoot,
  required String relativePath,
}) async {
  final fullPath = p.isAbsolute(relativePath)
      ? relativePath
      : (workspaceRoot.isEmpty ? relativePath : p.join(workspaceRoot, relativePath));
  await showDialog<void>(
    context: context,
    builder: (_) => _FilePreviewDialog(
      workspaceRoot: workspaceRoot,
      relativePath: relativePath,
      fullPath: fullPath,
    ),
  );
}

class _FilePreviewDialog extends StatefulWidget {
  const _FilePreviewDialog({
    required this.workspaceRoot,
    required this.relativePath,
    required this.fullPath,
  });

  final String workspaceRoot;
  final String relativePath;
  final String fullPath;

  @override
  State<_FilePreviewDialog> createState() => _FilePreviewDialogState();
}

class _FilePreviewDialogState extends State<_FilePreviewDialog> {
  String? _text;
  List<List<String>>? _table;
  String? _error;
  bool _loading = true;
  bool _started = false;
  bool _showRawMarkdown = false;
  bool _copied = false;
  Timer? _copyTimer;

  @override
  void dispose() {
    _copyTimer?.cancel();
    super.dispose();
  }

  void _copyContent() {
    Clipboard.setData(ClipboardData(text: _text ?? widget.relativePath));
    RuyiToast.show(context, context.l10n.copied, kind: RuyiToastKind.success);
    setState(() => _copied = true);
    _copyTimer?.cancel();
    _copyTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  static const int _maxTextBytes = 200 * 1024;
  static const Set<String> _imageExts = {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp'};
  static const Set<String> _tableExts = {'.csv', '.tsv'};

  bool get _isImage => _imageExts.contains(p.extension(widget.fullPath).toLowerCase());
  bool get _isTable => _tableExts.contains(p.extension(widget.fullPath).toLowerCase());
  bool get _isMermaid =>
      {'.mmd', '.mermaid'}.contains(p.extension(widget.fullPath).toLowerCase());
  bool get _isMarkdown =>
      {'.md', '.markdown', '.mdx'}.contains(p.extension(widget.fullPath).toLowerCase());
  bool get _isPdfOrHtml =>
      {'.pdf', '.html', '.htm'}.contains(p.extension(widget.fullPath).toLowerCase());

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  void _load() {
    if (widget.fullPath.isEmpty) {
      _loading = false;
      _error = tr(context, en: 'No file path available', zh: '没有可用的文件路径');
      return;
    }
    final file = File(widget.fullPath);
    if (!file.existsSync()) {
      _loading = false;
      _error = tr(context, en: 'File not found on disk', zh: '磁盘上不存在该文件');
      return;
    }
    if (_isImage || _isPdfOrHtml) {
      _loading = false;
      return;
    }
    try {
      final bytes = file.readAsBytesSync();
      final truncated = bytes.length > _maxTextBytes;
      final capped = truncated ? bytes.sublist(0, _maxTextBytes) : bytes;
      final slice = utf8.decode(capped, allowMalformed: true);
      _loading = false;
      if (_isTable) {
        _table = _parseTable(slice);
      } else {
        _text = truncated
            ? '$slice\n\n… ${tr(context, en: 'truncated for preview', zh: '预览已截断')}'
            : slice;
      }
    } catch (e) {
      _loading = false;
      _error = e.toString();
    }
  }

  List<List<String>> _parseTable(String raw) {
    final delim = p.extension(widget.fullPath).toLowerCase() == '.tsv' ? '\t' : ',';
    final lines = raw.split('\n').where((l) => l.trim().isNotEmpty).take(200).toList();
    return lines
        .map((l) => l.split(delim).map((c) => c.trim()).toList(growable: false))
        .toList(growable: false);
  }

  void _addToChat() {
    context.read<WorkbenchBloc>().add(
          WorkbenchDraftAppended('@${widget.relativePath} '),
        );
    Navigator.of(context).pop();
    RuyiToast.show(
      context,
      tr(context, en: 'Reference added to composer', zh: '已把引用添加到输入框'),
      kind: RuyiToastKind.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return Dialog(
      backgroundColor: palette.bgCanvas,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RuyiRadius.lg),
        side: BorderSide(color: palette.borderHairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 760,
        height: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: palette.bgSidebar.withValues(alpha: 0.65),
              child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
              child: Row(
                children: [
                  HugeIcon(icon: RuyiIcons.file, size: 16, color: palette.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Tooltip(
                      message: widget.fullPath,
                      child: Text(
                        widget.relativePath.isEmpty ? widget.fullPath : widget.relativePath,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.body.copyWith(
                          fontFamily: RuyiTextStyles.monoFamily,
                          fontFamilyFallback: RuyiTextStyles.monoFallback,
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  if (_isMarkdown && !_loading && _error == null) ...[
                    RuyiCompactSegments<bool>(
                      palette: palette,
                      value: _showRawMarkdown,
                      items: [
                        (false, null, tr(context, en: 'Preview', zh: '预览')),
                        (true, null, tr(context, en: 'Source', zh: '源码')),
                      ],
                      onChanged: (v) => setState(() => _showRawMarkdown = v),
                    ),
                    const SizedBox(width: 8),
                  ],
                  TextButton(
                    onPressed: _addToChat,
                    child: Text(tr(context, en: 'Add to chat', zh: '添加到对话')),
                  ),
                  IconButton(
                    tooltip: _copied ? l10n.copied : l10n.copy,
                    icon: AnimatedSwitcher(
                      duration: RuyiMotion.effective(context, RuyiMotion.instant),
                      child: HugeIcon(
                        key: ValueKey(_copied),
                        icon: _copied ? RuyiIcons.check : RuyiIcons.copy,
                        size: 15,
                        color: _copied ? palette.success : palette.textMuted,
                      ),
                    ),
                    onPressed: _copyContent,
                  ),
                  IconButton(
                    tooltip: l10n.openInEditor,
                    icon: HugeIcon(icon: RuyiIcons.externalLink, size: 15, color: palette.textMuted),
                    onPressed: () => MacosBridge.openInEditor(widget.fullPath),
                  ),
                  IconButton(
                    tooltip: l10n.revealInFinder,
                    icon: HugeIcon(icon: RuyiIcons.folderOpen, size: 15, color: palette.textMuted),
                    onPressed: () => MacosBridge.revealInFinder(widget.fullPath),
                  ),
                  Container(
                    width: 1,
                    height: 16,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    color: palette.borderHairline,
                  ),
                  IconButton(
                    tooltip: l10n.close,
                    icon: HugeIcon(icon: RuyiIcons.close, size: 16, color: palette.textMuted),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                      : _error != null
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    HugeIcon(icon: RuyiIcons.error, size: 28, color: palette.error),
                                    const SizedBox(height: 10),
                                    Text(
                                      _error!,
                                      textAlign: TextAlign.center,
                                      style: RuyiTextStyles.bodySmall.copyWith( color: palette.error),
                                    ),
                                    if (widget.fullPath.isNotEmpty) ...[
                                      const SizedBox(height: 12),
                                      OutlinedButton.icon(
                                        onPressed: () =>
                                            MacosBridge.revealInFinder(widget.fullPath),
                                        icon: HugeIcon(
                                          icon: RuyiIcons.folderOpen,
                                          size: 15,
                                          color: palette.textPrimary,
                                        ),
                                        label: Text(l10n.revealInFinder),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            )
                      : _isImage
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Image.file(
                                  File(widget.fullPath),
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, _, _) => Text(
                                    tr(context, en: 'Unable to decode image', zh: '无法解码图片'),
                                    style: TextStyle(color: palette.textMuted),
                                  ),
                                ),
                              ),
                            )
                          : _isPdfOrHtml
                              ? Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 52,
                                        height: 52,
                                        decoration: BoxDecoration(
                                          color: palette.bgSubtle,
                                          borderRadius: BorderRadius.circular(RuyiRadius.lg),
                                          border: Border.all(color: palette.borderHairline),
                                        ),
                                        child: Center(
                                          child: HugeIcon(
                                            icon: RuyiIcons.pdfFile,
                                            size: 26,
                                            color: palette.textMuted,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      Text(
                                        tr(
                                          context,
                                          en: 'PDF/HTML previews open in your default app.',
                                          zh: 'PDF/HTML 将在系统默认应用中打开预览。',
                                        ),
                                        style: RuyiTextStyles.bodySmall.copyWith( color: palette.textSecondary),
                                      ),
                                      const SizedBox(height: 10),
                                      FilledButton.icon(
                                        onPressed: () => MacosBridge.openExternalUrl(widget.fullPath),
                                        icon: HugeIcon(
                                          icon: RuyiIcons.externalLink,
                                          size: 15,
                                          color: Theme.of(context).colorScheme.onPrimary,
                                        ),
                                        label: Text(l10n.openInEditor),
                                      ),
                                    ],
                                  ),
                                )
                              : _isTable && _table != null
                                  ? _table!.isEmpty
                                      ? Center(
                                          child: Text(
                                            tr(context, en: 'Empty table', zh: '空表格'),
                                            style: RuyiTextStyles.bodySmall.copyWith( color: palette.textMuted),
                                          ),
                                        )
                                      : SingleChildScrollView(
                                      padding: const EdgeInsets.all(12),
                                      child: SingleChildScrollView(
                                        scrollDirection: Axis.horizontal,
                                        child: DataTable(
                                          headingRowColor: WidgetStatePropertyAll(palette.bgSidebar),
                                          dataRowMinHeight: 26,
                                          dataRowMaxHeight: 32,
                                          headingRowHeight: 30,
                                          columnSpacing: 16,
                                          columns: [
                                            for (var i = 0;
                                                i < (_table!.isEmpty ? 0 : _table!.first.length);
                                                i++)
                                              DataColumn(
                                                label: Text(
                                                  i < _table!.first.length
                                                      ? _table!.first[i]
                                                      : '',
                                                  style: RuyiTextStyles.caption.copyWith(
                                                    
                                                    fontWeight: FontWeight.w600,
                                                    color: palette.textPrimary,
                                                  ),
                                                ),
                                              ),
                                          ],
                                          rows: [
                                            for (final row in _table!.skip(1).take(199))
                                              DataRow(
                                                cells: [
                                                  for (var i = 0; i < _table!.first.length; i++)
                                                    DataCell(
                                                      Text(
                                                        i < row.length ? row[i] : '',
                                                        style: RuyiTextStyles.caption.copyWith(
                                                          
                                                          color: palette.textSecondary,
                                                        ),
                                                      ),
                                                    ),
                                                ],
                                              ),
                                          ],
                                        ),
                                      ),
                                    )
                                  : _isMermaid
                                      ? SingleChildScrollView(
                                          padding: const EdgeInsets.all(12),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              MermaidPreview(source: _text ?? ''),
                                              const SizedBox(height: 12),
                                              SelectableText(
                                                _text ?? '',
                                                style: RuyiTextStyles.caption.copyWith(
                                                  
                                                  fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                                                  color: palette.textSecondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        )
                                      : (_isMarkdown && !_showRawMarkdown)
                                          ? SingleChildScrollView(
                                              padding: const EdgeInsets.all(16),
                                              child: SelectionArea(
                                                child: FormattedMarkdownBody(
                                                  body: _text ?? '',
                                                  parseFences: true,
                                                ),
                                              ),
                                            )
                                          : SingleChildScrollView(
                                              padding: const EdgeInsets.all(12),
                                              child: SingleChildScrollView(
                                                scrollDirection: Axis.horizontal,
                                                child: Row(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      List.generate(
                                                        (_text ?? '').split('\n').length,
                                                        (i) => '${i + 1}',
                                                      ).join('\n'),
                                                      textAlign: TextAlign.right,
                                                      style: RuyiTextStyles.mono.copyWith(
                                                        height: 1.55,
                                                        color: palette.textMuted,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 10),
                                                    SelectableText.rich(
                                                      highlightCode(
                                                        _text ?? '',
                                                        palette: palette,
                                                        baseStyle: RuyiTextStyles.mono.copyWith(
                                                          height: 1.55,
                                                          color: palette.textPrimary,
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
      ),
    );
  }
}
