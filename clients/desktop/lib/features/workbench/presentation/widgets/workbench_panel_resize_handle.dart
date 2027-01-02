import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';

class WorkbenchPanelResizeHandle extends StatefulWidget {
  const WorkbenchPanelResizeHandle({
    super.key,
    required this.tooltip,
    required this.onDrag,
    this.onDragEnd,
    this.onDoubleTap,
  });

  final String tooltip;
  final ValueChanged<double> onDrag;
  final VoidCallback? onDragEnd;
  final VoidCallback? onDoubleTap;

  @override
  State<WorkbenchPanelResizeHandle> createState() => WorkbenchPanelResizeHandleState();
}

class WorkbenchPanelResizeHandleState extends State<WorkbenchPanelResizeHandle> {
  bool _hover = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final active = _hover || _dragging;
    return Semantics(
      label: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => setState(() => _dragging = true),
          onHorizontalDragUpdate: (details) => widget.onDrag(details.delta.dx),
          onHorizontalDragEnd: (_) {
            setState(() => _dragging = false);
            widget.onDragEnd?.call();
          },
          onDoubleTap: widget.onDoubleTap,
          child: Tooltip(
            message: widget.tooltip,
            waitDuration: const Duration(milliseconds: 600),
            child: SizedBox(
              width: 6,
              child: Center(
                child: AnimatedContainer(
                  duration: RuyiMotion.effective(context, RuyiMotion.instant),
                  width: active ? 2 : 1,
                  color: active ? palette.accent : Colors.transparent,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
