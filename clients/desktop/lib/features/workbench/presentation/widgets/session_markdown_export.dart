import '../../../../core/theme/ruyi_theme.dart';
import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../utils/session_markdown_report.dart';
import '../bloc/workbench_bloc.dart';

Future<void> exportActiveSessionMarkdown(BuildContext context) async {
  final wb = context.read<WorkbenchBloc>();
  final state = wb.state;
  final sid = state.activeSessionId;
  if (sid == null) {
    RuyiToast.show(
      context,
      context.l10n.sessionMarkdownExportSelectASessionFirst,
      kind: RuyiToastKind.warning,
    );
    return;
  }
  final outPath = await MacosBridge.saveFile(suggestedName: '$sid.md');
  if (outPath == null || outPath.isEmpty || !context.mounted) return;
  final markdown = buildSessionMarkdownReport(state);
  try {
    await File(outPath).writeAsString(markdown, flush: true);
    if (!context.mounted) return;
    RuyiToast.show(
      context,
      context.l10n.sessionMarkdownExportSessionReportExportedToMark,
      kind: RuyiToastKind.success,
    );
  } catch (e) {
    if (!context.mounted) return;
    RuyiToast.show(context, e.toString(), kind: RuyiToastKind.error);
  }
}