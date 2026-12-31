import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../bloc/inspector_tab.dart';

class InspectorTabSpec {
  const InspectorTabSpec({required this.label, required this.icon});

  final String label;
  final List<List<dynamic>> icon;
}

InspectorTabSpec inspectorTabSpec(BuildContext context, InspectorTabKind kind) {
  return switch (kind) {
    InspectorTabKind.overview => InspectorTabSpec(
        label: tr(context, en: 'New Tab', zh: '新标签页'),
        icon: RuyiIcons.codeFile,
      ),
    InspectorTabKind.review => InspectorTabSpec(
        label: tr(context, en: 'Review', zh: '审查'),
        icon: RuyiIcons.fileDiff,
      ),
    InspectorTabKind.terminal => InspectorTabSpec(
        label: tr(context, en: 'Terminal', zh: '终端'),
        icon: RuyiIcons.shell,
      ),
    InspectorTabKind.files => InspectorTabSpec(
        label: tr(context, en: 'Files', zh: '文件'),
        icon: RuyiIcons.file,
      ),
    InspectorTabKind.browser => InspectorTabSpec(
        label: tr(context, en: 'Browser', zh: '浏览器'),
        icon: RuyiIcons.browser,
      ),
  };
}
