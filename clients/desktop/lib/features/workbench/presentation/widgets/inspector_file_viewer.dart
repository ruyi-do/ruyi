import 'dart:async';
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
    this.onOpenInPreview,
  });

  final String workspaceRoot;
  final String relativePath;
  final VoidCallback onBack;
  final ValueChanged<({String path, String content})>? onOpenInPreview;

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
  bool _dirty = false;
  bool _copied = false;
  Timer? _copyTimer;

  String get _fullPath => p.isAbsolute(widget.relativePath)
      ? widget.relativePath
      : (widget.workspaceRoot.isEmpty
          ? widget.relativePath
          : p.join(widget.workspaceRoot, widget.relativePath));

  bool get _isImage => _imageExts.contains(p.extension(_fullPath).toLowerCase());
  bool get _isTable => _tableExts.contains(p.extension(_fullPath).toLowerCase());
  bool get _isMermaid => {'.mmd', '.mermaid'}.contains(p.extension(_fullPath).toLowerCase());
  bool get _isMarkdown => {'.md', '.markdown', '.mdx'}.contains(p.extension(_fullPath).toLowerCase());
  bool get _isHtml => {'.html', '.htm'}.contains(p.extension(_fullPath).toLowerCase());

  @override
  void initState() {
    super.initState();
    _editCtrl.addListener(_onEditChanged);
    _load();
  }

  void _onEditChanged() {
    if (!_editing) return;
    final nextDirty = _editCtrl.text != (_text ?? '');
    if (nextDirty != _dirty && mounted) {
      setState(() => _dirty = nextDirty);
    }
  }

  @override
  void didUpdateWidget(covariant InspectorFileViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.relativePath != widget.relativePath ||
        oldWidget.workspaceRoot != widget.workspaceRoot) {
      _editing = false;
      _dirty = false;
      _load();
    }
  }

  @override
  void dispose() {
    _copyTimer?.cancel();
    _editCtrl.removeListener(_onEditChanged);
    _editCtrl.dispose();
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

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _text = null;
      _table = null;
      _truncated = false;
      _dirty = false;
    });
    if (_isImage) {
      final file = File(_fullPath);
      if (!await file.exists()) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = tr(context, en: 'File not found on disk', zh: '磁盘上未找到该文件');
        });
        return;
      }
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }
    try {
      final result = await sl<WorkbenchRepository>().readWorkspaceFile(
        root: widget.workspaceRoot,
        path: widget.relativePath,
        maxBytes: _maxTextBytes,
      );
      if (!mounted) return;
      final slice = result.content;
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
        _truncated = result.truncated;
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
        _dirty = false;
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
    final dirName = p.dirname(widget.relativePath);
    final showParentDir = dirName.isNotEmpty && dirName != '.';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: palette.bgSidebar.withValues(alpha: 0.75),
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
          child: Row(
            children: [
              IconButton(
                tooltip: tr(context, en: 'Back to files', zh: '返回文件列表'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: RuyiIcons.chevronLeft,
                  size: 14,
                  color: palette.textSecondary,
                ),
                onPressed: _handleBack,
              ),
              const SizedBox(width: 2),
              Expanded(
                child: Tooltip(
                  message: widget.relativePath,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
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
                          if (_editing && _dirty) ...[
                            const SizedBox(width: 5),
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: palette.warning,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (showParentDir)
                        Text(
                          dirName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.caption.copyWith(
                            color: palette.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (!_editing) ...[
                IconButton(
                  tooltip: _copied ? context.l10n.copied : context.l10n.copy,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  padding: EdgeInsets.zero,
                  icon: AnimatedSwitcher(
                    duration: RuyiMotion.effective(context, RuyiMotion.instant),
                    child: HugeIcon(
                      key: ValueKey(_copied),
                      icon: _copied ? RuyiIcons.check : RuyiIcons.copy,
                      size: 13.5,
                      color: _copied ? palette.success : palette.textSecondary,
                    ),
                  ),
                  onPressed: _copyContent,
                ),
                if (canEdit)
                  IconButton(
                    tooltip: tr(context, en: 'Edit inline', zh: '行内编辑'),
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                    style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                    padding: EdgeInsets.zero,
                    icon: HugeIcon(
                      icon: RuyiIcons.edit,
                      size: 13.5,
                      color: palette.textSecondary,
                    ),
                    onPressed: () {
                      _editCtrl.text = _text ?? '';
                      setState(() {
                        _editing = true;
                        _dirty = false;
                      });
                    },
                  ),
              ],
              if (_editing) ...[
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: Size.zero,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _saving
                      ? null
                      : () => setState(() {
                            _editing = false;
                            _dirty = false;
                          }),
                  child: Text(context.l10n.cancel, style: RuyiTextStyles.caption),
                ),
                const SizedBox(width: 4),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 24),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    textStyle: RuyiTextStyles.caption.copyWith(fontWeight: FontWeight.w600),
                  ),
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? SizedBox(
                          width: 11,
                          height: 11,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            color: Theme.of(context).colorScheme.onPrimary,
                          ),
                        )
                      : Text(context.l10n.save),
                ),
              ] else ...[
                if (_isHtml && _text != null && widget.onOpenInPreview != null) ...[
                  const SizedBox(width: 2),
                  OutlinedButton(
                    key: const ValueKey('file_viewer_open_preview_btn'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 26),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      side: BorderSide(color: palette.borderHairline),
                      foregroundColor: palette.textPrimary,
                      textStyle: RuyiTextStyles.caption.copyWith(fontWeight: FontWeight.w500),
                      shape: RoundedRectangleBorder(borderRadius: RuyiRadius.radiusSm),
                    ),
                    onPressed: () => widget.onOpenInPreview!(
                      (path: widget.relativePath, content: _text!),
                    ),
                    child: Text(tr(context, en: 'Preview', zh: '预览')),
                  ),
                ],
                const SizedBox(width: 2),
                Material(
                  color: palette.accentSoft,
                  borderRadius: RuyiRadius.radiusSm,
                  child: InkWell(
                    borderRadius: RuyiRadius.radiusSm,
                    onTap: () {
                      context.read<WorkbenchBloc>().add(
                            WorkbenchDraftAppended('@${widget.relativePath} '),
                          );
                      RuyiToast.show(
                        context,
                        tr(context, en: 'Reference added to composer', zh: '已把引用添加到输入框'),
                        kind: RuyiToastKind.success,
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: Text(
                        tr(context, en: 'Add to chat', zh: '添加到对话'),
                        style: RuyiTextStyles.caption.copyWith(
                          fontWeight: FontWeight.w600,
                          color: palette.accent,
                        ),
                      ),
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: tr(context, en: 'File actions', zh: '文件操作'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  icon: HugeIcon(
                    icon: RuyiIcons.more,
                    size: 14,
                    color: palette.textSecondary,
                  ),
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
        if (_truncated)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: RuyiSpace.md, vertical: 4),
            color: palette.warningBg,
            child: Row(
              children: [
                HugeIcon(
                  icon: RuyiIcons.warning,
                  size: 13,
                  color: palette.warning,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    tr(
                      context,
                      en: 'Preview truncated at 200 KB (read-only)',
                      zh: '仅预览前 200 KB 内容（只读）',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.caption.copyWith(color: palette.warning),
                  ),
                ),
              ],
            ),
          ),
        Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.7)),
        Expanded(child: _buildBody(context)),
      ],
    );
  }

  Widget _buildBody(BuildContext context) {
    final palette = context.palette;
    if (_loading) {
      return Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2, color: palette.accent),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(RuyiSpace.lg),
          child: Container(
            padding: const EdgeInsets.all(RuyiSpace.md),
            decoration: BoxDecoration(
              color: palette.errorBg,
              borderRadius: RuyiRadius.radiusMd,
              border: Border.all(color: palette.errorBorder.withValues(alpha: 0.65)),
            ),
            child: Text(
              _error!,
              textAlign: TextAlign.center,
              style: RuyiTextStyles.caption.copyWith(color: palette.error),
            ),
          ),
        ),
      );
    }
    if (_editing) {
      return Padding(
        padding: const EdgeInsets.all(RuyiSpace.sm),
        child: Container(
          decoration: BoxDecoration(
            color: palette.bgCode,
            borderRadius: RuyiRadius.radiusMd,
            border: Border.all(color: palette.borderStrong.withValues(alpha: 0.7)),
          ),
          child: TextField(
            controller: _editCtrl,
            expands: true,
            maxLines: null,
            minLines: null,
            textAlignVertical: TextAlignVertical.top,
            style: RuyiTextStyles.mono.copyWith(
              height: 1.5,
              color: palette.textPrimary,
            ),
            decoration: const InputDecoration(
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
              isDense: true,
              contentPadding: EdgeInsets.all(RuyiSpace.md),
            ),
          ),
        ),
      );
    }
    if (_isImage) {
      return Padding(
        padding: const EdgeInsets.all(RuyiSpace.md),
        child: Container(
          decoration: BoxDecoration(
            color: palette.bgSubtle.withValues(alpha: 0.45),
            borderRadius: RuyiRadius.radiusMd,
            border: Border.all(color: palette.borderHairline.withValues(alpha: 0.8)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InteractiveViewer(
            child: Center(
              child: Image.file(
                File(_fullPath),
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      );
    }
    if (_isTable && _table != null) {
      return SingleChildScrollView(
        scrollDirection: Axis.vertical,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(RuyiSpace.md),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: RuyiRadius.radiusMd,
              border: Border.all(color: palette.borderHairline),
            ),
            clipBehavior: Clip.antiAlias,
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              border: TableBorder.symmetric(
                inside: BorderSide(color: palette.borderHairline.withValues(alpha: 0.7)),
              ),
              children: [
                for (var r = 0; r < _table!.length; r++)
                  TableRow(
                    decoration: BoxDecoration(
                      color: r == 0
                          ? palette.bgSubtle
                          : (r.isOdd ? palette.bgSidebar.withValues(alpha: 0.45) : palette.bgCanvas),
                    ),
                    children: [
                      for (final cell in _table![r])
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
        ),
      );
    }
    final text = _text ?? '';
    if (_isMermaid) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(RuyiSpace.md),
        child: MermaidPreview(source: text),
      );
    }
    if (_isMarkdown) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(RuyiSpace.md),
        child: SelectionArea(
          child: FormattedMarkdownBody(
            body: text,
            parseFences: true,
          ),
        ),
      );
    }
    return Container(
      color: palette.bgCode.withValues(alpha: 0.5),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(RuyiSpace.md),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SelectableText.rich(
            highlightCode(
              text,
              palette: palette,
              baseStyle: RuyiTextStyles.mono.copyWith(
                height: 1.5,
                color: palette.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
