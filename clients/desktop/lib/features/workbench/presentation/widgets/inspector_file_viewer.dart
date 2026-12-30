import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../app/di/injection.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/code_highlighter.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../domain/repositories/workbench_repository.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import 'file_preview_dialog.dart';
import 'mermaid_preview.dart';
import 'timeline_pane.dart';

class InspectorFileViewer extends StatefulWidget {
  const InspectorFileViewer({
    super.key,
    required this.workspaceRoot,
    required this.relativePath,
    required this.onBack,
  });

  final String workspaceRoot;
  final String relativePath;
  final VoidCallback onBack;

  @override
  State<InspectorFileViewer> createState() => _InspectorFileViewerState();
}

class _InspectorFileViewerState extends State<InspectorFileViewer> {
  static const int _maxTextBytes = 200 * 1024;
  static const Set<String> _imageExts = {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp'};
  static const Set<String> _tableExts = {'.csv', '.tsv'};

  final TextEditingController _editCtrl = TextEditingController();
  String? _text;
  List<List<String>>? _table;
  String? _error;
  bool _loading = true;
  bool _editing = false;
  bool _saving = false;
  bool _truncated = false;

  String get _fullPath => p.isAbsolute(widget.relativePath)
      ? widget.relativePath
      : (widget.workspaceRoot.isEmpty
          ? widget.relativePath
          : p.join(widget.workspaceRoot, widget.relativePath));

  bool get _isImage => _imageExts.contains(p.extension(_fullPath).toLowerCase());
  bool get _isTable => _tableExts.contains(p.extension(_fullPath).toLowerCase());
  bool get _isMermaid => {'.mmd', '.mermaid'}.contains(p.extension(_fullPath).toLowerCase());
  bool get _isMarkdown => {'.md', '.markdown', '.mdx'}.contains(p.extension(_fullPath).toLowerCase());

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant InspectorFileViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.relativePath != widget.relativePath ||
        oldWidget.workspaceRoot != widget.workspaceRoot) {
      _editing = false;
      _load();
    }
  }

  @override
  void dispose() {
    _editCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _text = null;
      _table = null;
      _truncated = false;
    });
    final file = File(_fullPath);
    if (!await file.exists()) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'File not found on disk';
      });
      return;
    }
    if (_isImage) {
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }
    try {
      final raf = await file.open();
      late final List<int> rawBytes;
      try {
        rawBytes = await raf.read(_maxTextBytes + 1);
      } finally {
        await raf.close();
      }
      if (!mounted) return;
      final truncated = rawBytes.length > _maxTextBytes;
      final capped = truncated ? rawBytes.sublist(0, _maxTextBytes) : rawBytes;
      final slice = utf8.decode(capped, allowMalformed: true);
      if (_isTable) {
        final delim = p.extension(_fullPath).toLowerCase() == '.tsv' ? '\t' : ',';
        final lines = slice.split('\n').where((l) => l.trim().isNotEmpty).take(200).toList();
        _table = lines
            .map((l) => l.split(delim).map((c) => c.trim()).toList(growable: false))
            .toList(growable: false);
      } else {
        _text = slice;
        _editCtrl.text = slice;
      }
      setState(() {
        _truncated = truncated;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _handleBack() async {
    if (_editing && _editCtrl.text != (_text ?? '')) {
      final discard = await showRuyiConfirmDialog(
        context,
        title: tr(context, en: 'Discard unsaved changes?', zh: '放弃未保存的改动？'),
        message: tr(
          context,
          en: 'You have unsaved edits in "${p.basename(widget.relativePath)}".',
          zh: '“${p.basename(widget.relativePath)}”中有未保存的编辑内容。',
        ),
        confirmLabel: tr(context, en: 'Discard', zh: '放弃'),
        danger: true,
      );
      if (!discard || !mounted) return;
    }
    widget.onBack();
  }

  Future<void> _save() async {
    if (_saving || _truncated) return;
    setState(() => _saving = true);
    try {
      await sl<WorkbenchRepository>().writeWorkspaceFile(
        root: widget.workspaceRoot,
        path: widget.relativePath,
        content: _editCtrl.text,
      );
      if (!mounted) return;
      setState(() {
        _text = _editCtrl.text;
        _editing = false;
        _saving = false;
      });
      RuyiToast.show(
        context,
        tr(context, en: 'File saved', zh: '文件已保存'),
        kind: RuyiToastKind.success,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      RuyiToast.show(
        context,
        tr(context, en: 'Save failed: $e', zh: '保存失败：$e'),
        kind: RuyiToastKind.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final canEdit = !_loading && _error == null && !_isImage && !_isTable && !_truncated;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: palette.bgSidebar,
          padding: const EdgeInsets.fromLTRB(4, 5, 4, 5),
          child: Row(
            children: [
              IconButton(
                tooltip: tr(context, en: 'Back to files', zh: '返回文件列表'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedArrowLeft01,
                  size: 14,
                  color: palette.textSecondary,
                ),
                onPressed: _handleBack,
              ),
              Expanded(
                child: Tooltip(
                  message: widget.relativePath,
                  child: Text(
                    p.basename(widget.relativePath),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.mono.copyWith(
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ),
              if (canEdit && !_editing)
                IconButton(
                  tooltip: tr(context, en: 'Edit inline', zh: '行内编辑'),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  padding: EdgeInsets.zero,
                  icon: HugeIcon(
                    icon: HugeIcons.strokeRoundedEdit02,
                    size: 13.5,
                    color: palette.textMuted,
                  ),
                  onPressed: () {
                    _editCtrl.text = _text ?? '';
                    setState(() => _editing = true);
                  },
                ),
              if (_editing) ...[
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: Size.zero,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  ),
                  onPressed: _saving ? null : () => setState(() => _editing = false),
                  child: Text(context.l10n.cancel, style: RuyiTextStyles.caption),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 24),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    textStyle: RuyiTextStyles.caption,
                  ),
                  onPressed: _saving ? null : _save,
                  child: Text(context.l10n.save),
                ),
              ] else ...[
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: Size.zero,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () {
                    context.read<WorkbenchBloc>().add(
                          WorkbenchDraftAppended('@${widget.relativePath} '),
                        );
                    RuyiToast.show(
                      context,
                      tr(context, en: 'Reference added to composer', zh: '已把引用添加到输入框'),
                      kind: RuyiToastKind.success,
                    );
                  },
                  child: Text(
                    tr(context, en: 'Add to chat', zh: '添加到对话'),
                    style: RuyiTextStyles.caption.copyWith(
                      fontWeight: FontWeight.w600,
                      color: palette.accent,
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: tr(context, en: 'File actions', zh: '文件操作'),
                  padding: EdgeInsets.zero,
                  iconSize: 15,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'copy',
                      child: Text(context.l10n.copy),
                    ),
                    PopupMenuItem(
                      value: 'dialog',
                      child: Text(tr(context, en: 'Open in dialog', zh: '放大预览')),
                    ),
                    PopupMenuItem(
                      value: 'editor',
                      child: Text(context.l10n.openInEditor),
                    ),
                    PopupMenuItem(
                      value: 'reveal',
                      child: Text(context.l10n.revealInFinder),
                    ),
                  ],
                  onSelected: (act) {
                    switch (act) {
                      case 'copy':
                        Clipboard.setData(ClipboardData(text: _text ?? widget.relativePath));
                        RuyiToast.show(context, context.l10n.copied, kind: RuyiToastKind.success);
                      case 'dialog':
                        showRuyiFilePreview(
                          context,
                          workspaceRoot: widget.workspaceRoot,
                          relativePath: widget.relativePath,
                        );
                      case 'editor':
                        MacosBridge.openInEditor(_fullPath);
                      case 'reveal':
                        MacosBridge.revealInFinder(_fullPath);
                    }
                  },
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(child: _buildBody(context)),
      ],
    );
  }

  Widget _buildBody(BuildContext context) {
    final palette = context.palette;
    if (_loading) {
      return const Center(
        child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(_error!, style: RuyiTextStyles.caption.copyWith(color: palette.error)),
        ),
      );
    }
    if (_editing) {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: TextField(
          controller: _editCtrl,
          expands: true,
          maxLines: null,
          minLines: null,
          textAlignVertical: TextAlignVertical.top,
          style: RuyiTextStyles.mono.copyWith(
            height: 1.45,
            color: palette.textPrimary,
          ),
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            isDense: true,
            contentPadding: EdgeInsets.all(8),
          ),
        ),
      );
    }
    if (_isImage) {
      return InteractiveViewer(
        child: Center(
          child: Image.file(
            File(_fullPath),
            fit: BoxFit.contain,
          ),
        ),
      );
    }
    if (_isTable && _table != null) {
      return SingleChildScrollView(
        scrollDirection: Axis.vertical,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(8),
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder.all(color: palette.borderHairline),
            children: [
              for (var r = 0; r < _table!.length; r++)
                TableRow(
                  decoration: r == 0 ? BoxDecoration(color: palette.bgSubtle) : null,
                  children: [
                    for (final cell in _table![r])
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                        child: Text(
                          cell,
                          style: RuyiTextStyles.mono.copyWith(
                            fontWeight: r == 0 ? FontWeight.w600 : FontWeight.w400,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      );
    }
    final text = _text ?? '';
    if (_isMermaid) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(10),
        child: MermaidPreview(source: text),
      );
    }
    if (_isMarkdown) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: SelectionArea(
          child: FormattedMarkdownBody(
            body: text,
            parseFences: true,
          ),
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SelectableText.rich(
          highlightCode(
            text,
            palette: palette,
            baseStyle: RuyiTextStyles.mono.copyWith(
              height: 1.45,
              color: palette.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
