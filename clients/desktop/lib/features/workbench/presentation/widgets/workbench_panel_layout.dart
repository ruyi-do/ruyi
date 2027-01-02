class WorkbenchPanelLayout {
  const WorkbenchPanelLayout({
    required this.sidebarOpen,
    required this.sidebarWidth,
    required this.inspectorOpen,
    required this.inspectorWidth,
  });

  static const double iconRailWidth = 52.0;
  static const double collapsedIconRailWidth = 56.0;
  static const double collapsedCanvasLeftMargin = 8.0;
  static const double resizeHandleWidth = 6.0;
  static const double canvasRightMargin = 8.0;
  // Grounded in live macOS screenshot measurements (1366x893, ZH, 1:1 px):
  // Composer Row 1 needs ~546px idle, ~584px running (+Stop), ~640px running + longer model id;
  // Row 2 needs ~519px without branch, ~584px with short branch, ~639px with feature branch.
  static const double minChatWidth = 640.0;
  static const double expandHysteresis = 24.0;

  final bool sidebarOpen;
  final double sidebarWidth;
  final bool inspectorOpen;
  final double inspectorWidth;

  /// Progressively collapses side panels to keep the center timeline/composer
  /// at least [minChatWidth] wide without crushing the panels:
  /// 1. Keep both panels if they fit.
  /// 2. Otherwise collapse the left sidebar first.
  /// 3. If the right inspector still doesn't fit, collapse it too.
  static WorkbenchPanelLayout resolve({
    required double bodyWidth,
    required bool wantSidebarOpen,
    required double desiredSidebarWidth,
    required bool wantInspectorOpen,
    required double desiredInspectorWidth,
    bool sidebarAutoCollapsed = false,
    bool inspectorAutoCollapsed = false,
  }) {
    final sidebarReserve = wantSidebarOpen ? desiredSidebarWidth + resizeHandleWidth : 0.0;
    final inspectorReserve = wantInspectorOpen ? desiredInspectorWidth : 0.0;
    final sidebarThreshold = minChatWidth + (sidebarAutoCollapsed ? expandHysteresis : 0.0);
    final inspectorThreshold = minChatWidth + (inspectorAutoCollapsed ? expandHysteresis : 0.0);

    if (sidebarReserve + inspectorReserve <= bodyWidth - sidebarThreshold - canvasRightMargin) {
      return WorkbenchPanelLayout(
        sidebarOpen: wantSidebarOpen,
        sidebarWidth: wantSidebarOpen ? desiredSidebarWidth : 0.0,
        inspectorOpen: wantInspectorOpen,
        inspectorWidth: wantInspectorOpen ? desiredInspectorWidth : 0.0,
      );
    }

    // Step 1: Close the left sidebar first to preserve the center column.
    if (inspectorReserve <= bodyWidth - inspectorThreshold - canvasRightMargin) {
      return WorkbenchPanelLayout(
        sidebarOpen: false,
        sidebarWidth: 0.0,
        inspectorOpen: wantInspectorOpen,
        inspectorWidth: wantInspectorOpen ? desiredInspectorWidth : 0.0,
      );
    }

    // Step 2: Still too narrow — close the right inspector as well.
    return const WorkbenchPanelLayout(
      sidebarOpen: false,
      sidebarWidth: 0.0,
      inspectorOpen: false,
      inspectorWidth: 0.0,
    );
  }
}
