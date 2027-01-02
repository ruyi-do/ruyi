import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../app/di/injection.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/ansi_parser.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../../core/utils/code_highlighter.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../core/widgets/ruyi_dialog_controls.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../data/services/review_comments_store.dart';
import '../../domain/entities/workbench_entities.dart';
import '../../domain/repositories/workbench_repository.dart';
import '../../domain/usecases/diff_parser.dart';
import '../bloc/inspector_tab.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';
import 'file_preview_dialog.dart';
import 'inspector_empty_state.dart';
import 'inspector_file_viewer.dart';
import 'inspector_preview_tab.dart';
import 'inspector_tab_spec.dart';
import 'inspector_terminal_tab.dart';
import 'session_overview_panel.dart';

export 'inspector_empty_state.dart';

part 'inspector/review_tab.dart';
part 'inspector/review_tab_widgets.dart';
part 'inspector/files_tab.dart';
part 'inspector/jobs_tab.dart';

class _InspectorOpenTab {
  const _InspectorOpenTab({required this.id, required this.kind});

  final int id;
  final InspectorTabKind kind;
}

class InspectorPane extends StatefulWidget {
  const InspectorPane({
    super.key,
    required this.selectedTab,
    required this.onSelectTab,
    this.onClose,
    this.width = 330,
  });

  final InspectorTabKind selectedTab;
  final ValueChanged<InspectorTabKind> onSelectTab;
  final VoidCallback? onClose;
  final double width;

  @override
  State<InspectorPane> createState() => _InspectorPaneState();
}

class _InspectorPaneState extends State<InspectorPane> {
  int _nextId = 2;
  late List<_InspectorOpenTab> _tabs;
  late int _activeTabId;
  final Set<InspectorTabKind> _mountedKinds = <InspectorTabKind>{};
  String? _pendingOpenFile;
  int _pendingOpenFileSeq = 0;
  String? _pendingPreviewPath;
  String? _pendingPreviewHtml;
  int _pendingPreviewSeq = 0;

  @override
  void initState() {
    super.initState();
    final initialKind = widget.selectedTab;
    _tabs = [_InspectorOpenTab(id: 1, kind: initialKind)];
    _activeTabId = 1;
    _mountedKinds.add(initialKind);
  }

  @override
  void didUpdateWidget(covariant InspectorPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedTab != widget.selectedTab) {
      _activateOrOpenKind(widget.selectedTab);
    }
  }

  void _activateOrOpenKind(InspectorTabKind kind) {
    final existingIdx = _tabs.indexWhere((t) => t.kind == kind);
    if (existingIdx != -1) {
      setState(() => _activeTabId = _tabs[existingIdx].id);
      return;
    }
    final activeIdx = _tabs.indexWhere((t) => t.id == _activeTabId);
    if (activeIdx != -1 && _tabs[activeIdx].kind == InspectorTabKind.overview) {
      final replaced = _InspectorOpenTab(id: _tabs[activeIdx].id, kind: kind);
      setState(() {
        _tabs[activeIdx] = replaced;
      });
      return;
    }
    final added = _InspectorOpenTab(id: _nextId++, kind: kind);
    setState(() {
      _tabs.add(added);
      _activeTabId = added.id;
    });
  }

  void _addNewTab() {
    final added = _InspectorOpenTab(id: _nextId++, kind: InspectorTabKind.overview);
    setState(() {
      _tabs.add(added);
      _activeTabId = added.id;
    });
    widget.onSelectTab(InspectorTabKind.overview);
  }

  void _selectOpenTab(_InspectorOpenTab tab) {
    setState(() => _activeTabId = tab.id);
    if (widget.selectedTab != tab.kind) {
      widget.onSelectTab(tab.kind);
    }
  }

  void _closeTab(_InspectorOpenTab tab) {
    if (_tabs.length <= 1) {
      if (widget.onClose != null) {
        widget.onClose!();
      } else {
        context.read<WorkbenchBloc>().add(const WorkbenchInspectorToggled());
      }
      return;
    }
    final idx = _tabs.indexWhere((t) => t.id == tab.id);
    if (idx == -1) return;
    setState(() {
      _tabs.removeAt(idx);
      if (_activeTabId == tab.id) {
        final nextIdx = idx >= _tabs.length ? _tabs.length - 1 : idx;
        final next = _tabs[nextIdx];
        _activeTabId = next.id;
        widget.onSelectTab(next.kind);
      }
    });
  }

  void _openFromLauncher(InspectorTabKind kind) {
    final activeIdx = _tabs.indexWhere((t) => t.id == _activeTabId);
    if (activeIdx != -1 && _tabs[activeIdx].kind == InspectorTabKind.overview) {
      final existingIdx = _tabs.indexWhere((t) => t.kind == kind);
      if (existingIdx != -1) {
        setState(() {
          _tabs.removeAt(activeIdx);
          _activeTabId = _tabs.firstWhere((t) => t.kind == kind).id;
        });
      } else {
        setState(() {
          _tabs[activeIdx] = _InspectorOpenTab(id: _tabs[activeIdx].id, kind: kind);
        });
      }
      widget.onSelectTab(kind);
      return;
    }
    widget.onSelectTab(kind);
    _activateOrOpenKind(kind);
  }

  void _openFileInFilesTab(String relativePath) {
    if (relativePath.isEmpty) return;
    setState(() {
      _pendingOpenFile = relativePath;
      _pendingOpenFileSeq++;
    });
    _openFromLauncher(InspectorTabKind.files);
  }

  void _openHtmlInPreview(({String path, String content}) request) {
    setState(() {
      _pendingPreviewPath = request.path;
      _pendingPreviewHtml = request.content;
      _pendingPreviewSeq++;
      _mountedKinds.add(InspectorTabKind.browser);
    });
    _openFromLauncher(InspectorTabKind.browser);
  }

  Widget _buildTab(InspectorTabKind kind) {
    return switch (kind) {
      InspectorTabKind.overview => SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: RuyiSpace.sm),
          child: SessionOverviewContent(
            showHeader: false,
            onSelectTab: _openFromLauncher,
          ),
        ),
      InspectorTabKind.review => _DiffInspector(
          onOpenFile: _openFileInFilesTab,
        ),
      InspectorTabKind.terminal => _mountedKinds.contains(InspectorTabKind.terminal)
          ? InspectorTerminalTab(
              jobsBuilder: (_) => const _JobsInspector(),
            )
          : const SizedBox.shrink(),
      InspectorTabKind.files => _FilesInspector(
          openFileRequest: _pendingOpenFile,
          openFileSeq: _pendingOpenFileSeq,
          onOpenInPreview: _openHtmlInPreview,
        ),
      InspectorTabKind.browser => _mountedKinds.contains(InspectorTabKind.browser)
          ? InspectorPreviewTab(
              htmlRequestPath: _pendingPreviewPath,
              htmlRequestContent: _pendingPreviewHtml,
              htmlRequestSeq: _pendingPreviewSeq,
            )
          : const SizedBox.shrink(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final activeTab = _tabs.firstWhere(
      (t) => t.id == _activeTabId,
      orElse: () => _tabs.first,
    );
    final activeKind = activeTab.kind;

    return SizedBox(
      width: widget.width,
      child: Material(
        color: palette.bgCanvas,
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: palette.borderHairline.withValues(alpha: 0.75),
              ),
            ),
          ),
          child: Column(
            children: [
              // Multi-tab strip with "+" button matching Alma-style secondary pane.
              Container(
                height: 40,
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 0),
                color: palette.bgSidebar.withValues(alpha: 0.75),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final tab in _tabs) ...[
                              _InspectorTabPill(
                                key: ValueKey('inspector_open_tab_${tab.id}'),
                                icon: inspectorTabSpec(context, tab.kind).icon,
                                label: inspectorTabSpec(context, tab.kind).label,
                                selected: tab.id == activeTab.id,
                                onTap: () => _selectOpenTab(tab),
                                onClose: () => _closeTab(tab),
                              ),
                              const SizedBox(width: 4),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    _NewTabButton(
                      key: const ValueKey('inspector_new_tab_btn'),
                      tooltip: context.l10n.inspShellNewTab,
                      onTap: _addNewTab,
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.7)),
              Expanded(
                child: Builder(
                  builder: (_) {
                    _mountedKinds.add(activeKind);
                    return IndexedStack(
                      index: activeKind.index,
                      children: [
                        for (final kind in InspectorTabKind.values) _buildTab(kind),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InspectorTabPill extends StatefulWidget {
  const _InspectorTabPill({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.onClose,
  });

  final List<List<dynamic>> icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  State<_InspectorTabPill> createState() => _InspectorTabPillState();
}

class _InspectorTabPillState extends State<_InspectorTabPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final bg = widget.selected
        ? palette.bgCanvas
        : (_hovered ? palette.bgHover.withValues(alpha: 0.55) : Colors.transparent);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: RuyiMotion.effective(context, RuyiMotion.instant),
          height: 32,
          constraints: const BoxConstraints(minWidth: 88, maxWidth: 180),
          padding: const EdgeInsets.fromLTRB(8, 0, 6, 0),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: RuyiRadius.radiusMd,
            border: widget.selected
                ? Border.all(color: palette.borderHairline.withValues(alpha: 0.9))
                : null,
            boxShadow: widget.selected ? context.tokens.elevationLow : null,
          ),
          child: Tooltip(
            message: widget.label,
            waitDuration: const Duration(milliseconds: 500),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                HugeIcon(
                  icon: widget.icon,
                  size: 14,
                  color: widget.selected ? palette.accent : palette.textMuted,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.caption.copyWith(
                      color: widget.selected ? palette.textPrimary : palette.textSecondary,
                      fontWeight: widget.selected ? FontWeight.w500 : FontWeight.w400,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                AnimatedOpacity(
                  duration: RuyiMotion.effective(context, RuyiMotion.instant),
                  opacity: (widget.selected || _hovered) ? 1.0 : 0.0,
                  child: Semantics(
                    button: true,
                    label: context.l10n.inspShellCloseTab,
                    child: Tooltip(
                      message: context.l10n.inspShellCloseTab,
                      waitDuration: const Duration(milliseconds: 450),
                      child: InkWell(
                        borderRadius: RuyiRadius.radiusXs,
                        hoverColor: palette.bgHover,
                        onTap: widget.onClose,
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: HugeIcon(
                            icon: RuyiIcons.close,
                            size: 12,
                            color: palette.textMuted,
                          ),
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
    );
  }
}

class _NewTabButton extends StatefulWidget {
  const _NewTabButton({
    super.key,
    required this.tooltip,
    required this.onTap,
  });

  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_NewTabButton> createState() => _NewTabButtonState();
}

class _NewTabButtonState extends State<_NewTabButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
          child: AnimatedContainer(
            duration: RuyiMotion.effective(context, RuyiMotion.instant),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: _hovered
                  ? palette.bgHover.withValues(alpha: 0.7)
                  : palette.bgSubtle.withValues(alpha: 0.65),
              borderRadius: RuyiRadius.radiusMd,
              border: Border.all(
                color: palette.borderHairline.withValues(alpha: 0.75),
              ),
            ),
            alignment: Alignment.center,
            child: HugeIcon(
              icon: RuyiIcons.plus,
              size: 14,
              color: _hovered ? palette.textPrimary : palette.textSecondary,
            ),
          ),
        ),
      ),
    ),
    );
  }
}

class _InspectorSectionCard extends StatelessWidget {
  const _InspectorSectionCard({
    required this.child,
    this.padding = const EdgeInsets.all(RuyiSpace.md),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: palette.bgSubtle.withValues(alpha: 0.45),
        borderRadius: RuyiRadius.radiusLg,
        border: Border.all(
          color: palette.borderHairline.withValues(alpha: 0.8),
        ),
      ),
      child: child,
    );
  }
}
