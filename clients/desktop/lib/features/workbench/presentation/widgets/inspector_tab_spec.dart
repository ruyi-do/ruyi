import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
import '../bloc/inspector_tab.dart';

class InspectorTabSpec {
  const InspectorTabSpec({required this.label, required this.icon});

  final String label;
  final List<List<dynamic>> icon;
}

InspectorTabSpec inspectorTabSpec(BuildContext context, InspectorTabKind kind) {
  return switch (kind) {
    InspectorTabKind.overview => InspectorTabSpec(
        label: context.l10n.inspTabSpecNewTab,
        icon: RuyiIcons.codeFile,
      ),
    InspectorTabKind.review => InspectorTabSpec(
        label: context.l10n.inspTabSpecReview,
        icon: RuyiIcons.fileDiff,
      ),
    InspectorTabKind.terminal => InspectorTabSpec(
        label: context.l10n.inspTabSpecTerminal,
        icon: RuyiIcons.shell,
      ),
    InspectorTabKind.files => InspectorTabSpec(
        label: context.l10n.cmddlgFiles,
        icon: RuyiIcons.file,
      ),
    InspectorTabKind.browser => InspectorTabSpec(
        label: context.l10n.inspTabSpecBrowser,
        icon: RuyiIcons.browser,
      ),
  };
}
