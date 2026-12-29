import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../../host_connection/presentation/bloc/host_event.dart';
import '../../domain/entities/workbench_entities.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';

class ComposerBar extends StatelessWidget {
  const ComposerBar({
    super.key,
    required this.promptController,
    required this.delivery,
    required this.onDeliveryChanged,
    required this.onSubmit,
  });

  final TextEditingController promptController;
  final String delivery;
  final ValueChanged<String> onDeliveryChanged;
  final VoidCallback onSubmit;

  static String formatCompactTokens(int tokens) {
    if (tokens >= 1000000) {
      return '${(tokens / 1000000).toStringAsFixed(1)}M';
    }
    if (tokens >= 1000) {
      return '${(tokens / 1000).toStringAsFixed(1)}K';
    }
    return '$tokens';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (pState, nState) =>
          pState.connected != nState.connected ||
          pState.activeSessionId != nState.activeSessionId ||
          pState.turnRunning != nState.turnRunning ||
          pState.turn != nState.turn ||
          pState.step != nState.step ||
          pState.preset != nState.preset ||
          pState.approvalPolicy != nState.approvalPolicy ||
          pState.models != nState.models ||
          pState.activeModel != nState.activeModel ||
          pState.metrics != nState.metrics,
      builder: (context, state) {
        final hostState = context.watch<HostBloc>().state;
        final workspaceRoot = hostState.workspaceRoot;
        final wsName = p.basename(workspaceRoot).isEmpty
            ? workspaceRoot
            : p.basename(workspaceRoot);

        ModelEntity? currentModel;
        for (final m in state.models) {
          if (m.id == state.activeModel) {
            currentModel = m;
            break;
          }
        }
        final contextLimit = (currentModel != null && currentModel.contextLimit > 0)
            ? currentModel.contextLimit
            : 128000;
        final metrics = state.metrics;
        final contextTokens = (metrics?.contextTokens ?? 0) > 0
            ? metrics!.contextTokens
            : (metrics?.inputTokens ?? 0);
        final usageRatio = (contextTokens / contextLimit).clamp(0.0, 1.0);
        final usagePct = (usageRatio * 100).round();
        final turnsCount = (metrics?.turns ?? 0) > state.turn ? metrics!.turns : state.turn;
        final stepsCount = (metrics?.steps ?? 0) > state.step ? metrics!.steps : state.step;
        final tpsValue = metrics?.tps ?? 0.0;
        final tpsText = tpsValue > 0
            ? '${tpsValue >= 100 ? tpsValue.round() : tpsValue.toStringAsFixed(1)} tok/s'
            : '-- tok/s';
        final totalTokensText = '${formatCompactTokens(metrics?.totalTokens ?? 0)} tok';
        final cacheHitPct = ((metrics?.cacheHitRate ?? 0.0) * 100).round();

        return Container(
          color: palette.bgCanvas,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: palette.bgCanvas,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: palette.borderStrong),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x0A000000),
                          blurRadius: 12,
                          offset: Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                          child: CallbackShortcuts(
                            bindings: <ShortcutActivator, VoidCallback>{
                              const SingleActivator(LogicalKeyboardKey.enter, meta: true):
                                  onSubmit,
                            },
                            child: TextField(
                              controller: promptController,
                              minLines: 2,
                              maxLines: 6,
                              style: TextStyle(
                                fontSize: 13.5,
                                height: 1.45,
                                color: palette.textPrimary,
                              ),
                              decoration: InputDecoration(
                                hintText: l10n.composerHint,
                                hintStyle: TextStyle(
                                  fontSize: 13.5,
                                  color: palette.textMuted,
                                ),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                isDense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    Wrap(
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      spacing: 4,
                                      runSpacing: 4,
                                      children: [
                                        PopupMenuButton<String>(
                                          tooltip: l10n.quickActions,
                                          enabled: state.connected,
                                          padding: EdgeInsets.zero,
                                          style: IconButton.styleFrom(
                                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                            minimumSize: const Size(28, 28),
                                            padding: EdgeInsets.zero,
                                          ),
                                          icon: Icon(
                                            Icons.add_circle_outline,
                                            size: 18,
                                            color: palette.textSecondary,
                                          ),
                                          constraints: const BoxConstraints(
                                            minWidth: 28,
                                            minHeight: 28,
                                          ),
                                          onSelected: (act) async {
                                            final wb = context.read<WorkbenchBloc>();
                                            if (act == 'open_ws') {
                                              final picked = await MacosBridge.pickDirectory(
                                                initialPath: workspaceRoot,
                                              );
                                              if (picked != null &&
                                                  picked.isNotEmpty &&
                                                  context.mounted) {
                                                context
                                                    .read<HostBloc>()
                                                    .add(HostWorkspacePicked(picked));
                                              }
                                            } else {
                                              wb.add(
                                                WorkbenchCreateSessionRequested(
                                                  workspaceRoot: workspaceRoot,
                                                  mode: act,
                                                ),
                                              );
                                            }
                                          },
                                          itemBuilder: (_) => [
                                            PopupMenuItem(
                                              value: 'real',
                                              child: Text(l10n.newRealSession),
                                            ),
                                            PopupMenuItem(
                                              value: 'dry-run',
                                              child: Text(l10n.newDryRunSession),
                                            ),
                                            const PopupMenuDivider(),
                                            PopupMenuItem(
                                              value: 'open_ws',
                                              child: Text(l10n.openWorkspace),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(width: 4),
                                        PopupMenuButton<String>(
                                          tooltip: l10n.presetAndPolicy,
                                          enabled: state.activeSessionId != null,
                                          onSelected: (val) {
                                            final wb = context.read<WorkbenchBloc>();
                                            if (val == 'preset:build') {
                                              wb.add(const WorkbenchPresetChanged('build'));
                                            } else if (val == 'preset:plan') {
                                              wb.add(const WorkbenchPresetChanged('plan'));
                                            } else if (val == 'approval:ask') {
                                              wb.add(
                                                const WorkbenchApprovalPolicyChanged('ask'),
                                              );
                                            } else if (val == 'approval:never') {
                                              wb.add(
                                                const WorkbenchApprovalPolicyChanged('never'),
                                              );
                                            }
                                          },
                                          itemBuilder: (_) => [
                                            PopupMenuItem(
                                              value: 'preset:build',
                                              child: Text(
                                                'Preset: build${state.preset == 'build' ? ' ✓' : ''}',
                                              ),
                                            ),
                                            PopupMenuItem(
                                              value: 'preset:plan',
                                              child: Text(
                                                'Preset: plan${state.preset == 'plan' ? ' ✓' : ''}',
                                              ),
                                            ),
                                            const PopupMenuDivider(),
                                            PopupMenuItem(
                                              value: 'approval:ask',
                                              child: Text(
                                                'Approval: ask${state.approvalPolicy == 'ask' ? ' ✓' : ''}',
                                              ),
                                            ),
                                            PopupMenuItem(
                                              value: 'approval:never',
                                              child: Text(
                                                'Approval: never${state.approvalPolicy == 'never' ? ' ✓' : ''}',
                                              ),
                                            ),
                                          ],
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: palette.bgSidebar,
                                              borderRadius: BorderRadius.circular(8),
                                              border: Border.all(
                                                color: palette.borderHairline,
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.shield_outlined,
                                                  size: 13,
                                                  color: palette.textSecondary,
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  '${state.preset} · ${state.approvalPolicy}',
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    color: palette.textSecondary,
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                                Icon(
                                                  Icons.keyboard_arrow_down,
                                                  size: 14,
                                                  color: palette.textMuted,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        PopupMenuButton<String>(
                                          tooltip: l10n.promptDelivery,
                                          onSelected: onDeliveryChanged,
                                          itemBuilder: (_) => [
                                            PopupMenuItem(
                                              value: 'steer',
                                              child: Text(
                                                'steer${delivery == 'steer' ? ' ✓' : ''}',
                                              ),
                                            ),
                                            PopupMenuItem(
                                              value: 'queue',
                                              child: Text(
                                                'queue${delivery == 'queue' ? ' ✓' : ''}',
                                              ),
                                            ),
                                          ],
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 4,
                                              vertical: 4,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  delivery,
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    color: palette.textSecondary,
                                                  ),
                                                ),
                                                Icon(
                                                  Icons.keyboard_arrow_down,
                                                  size: 14,
                                                  color: palette.textMuted,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (state.models.isNotEmpty)
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(maxWidth: 220),
                                        child: PopupMenuButton<String>(
                                          tooltip: l10n.selectModel,
                                          onSelected: (val) => context
                                              .read<WorkbenchBloc>()
                                              .add(WorkbenchModelChanged(val)),
                                          itemBuilder: (_) => [
                                            for (final m in state.models)
                                              PopupMenuItem(
                                                value: m.id,
                                                child: Text(
                                                  m.id ==
                                                          (state.models.any((e) => e.id == state.activeModel)
                                                              ? state.activeModel
                                                              : state.models.first.id)
                                                      ? '${m.id} ✓'
                                                      : m.id,
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                          ],
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 4,
                                              vertical: 4,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    state.models.any((m) => m.id == state.activeModel)
                                                        ? state.activeModel
                                                        : state.models.first.id,
                                                    overflow: TextOverflow.ellipsis,
                                                    maxLines: 1,
                                                    style: TextStyle(
                                                      fontSize: 11.5,
                                                      color: palette.textSecondary,
                                                      fontWeight: FontWeight.w500,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 2),
                                                Icon(
                                                  Icons.keyboard_arrow_down,
                                                  size: 14,
                                                  color: palette.textMuted,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      )
                                    else if (state.activeModel.isNotEmpty)
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(maxWidth: 220),
                                        child: Padding(
                                          padding: const EdgeInsets.only(right: 4),
                                          child: Text(
                                            state.activeModel,
                                            overflow: TextOverflow.ellipsis,
                                            maxLines: 1,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: palette.textMuted,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              if (state.turnRunning) ...[
                                Tooltip(
                                  message: l10n.stopTurn,
                                  child: InkWell(
                                    onTap: () => context
                                        .read<WorkbenchBloc>()
                                        .add(const WorkbenchInterruptRequested()),
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      width: 30,
                                      height: 30,
                                      decoration: BoxDecoration(
                                        color: palette.error,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Icon(
                                        Icons.stop_rounded,
                                        size: 17,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Tooltip(
                                message: l10n.sendShortcut,
                                child: InkWell(
                                  onTap: state.activeSessionId == null ? null : onSubmit,
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    width: 30,
                                    height: 30,
                                    decoration: BoxDecoration(
                                      color: state.activeSessionId == null
                                          ? palette.bgSubtle
                                          : palette.accent,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Icon(
                                      Icons.arrow_upward_rounded,
                                      size: 17,
                                      color: state.activeSessionId == null
                                          ? palette.textMuted
                                          : Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                    child: SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                hostState.endpoint?.managed == false
                                    ? Icons.cloud_outlined
                                    : Icons.computer_outlined,
                                size: 12,
                                color: palette.textMuted,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                hostState.isConnected
                                    ? (hostState.endpoint?.managed == false
                                        ? l10n.remoteLabel
                                        : l10n.localLabel)
                                    : l10n.offlineLabel,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: palette.textSecondary,
                                ),
                              ),
                              const SizedBox(width: 10),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 160),
                                child: InkWell(
                                  onTap: () async {
                                    final picked = await MacosBridge.pickDirectory(
                                      initialPath: workspaceRoot,
                                    );
                                    if (picked != null && picked.isNotEmpty && context.mounted) {
                                      context.read<HostBloc>().add(HostWorkspacePicked(picked));
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(4),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.folder_outlined,
                                        size: 12,
                                        color: palette.textMuted,
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          wsName,
                                          overflow: TextOverflow.ellipsis,
                                          maxLines: 1,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: palette.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Tooltip(
                            message: metrics == null
                                ? 'Context window limit: ${formatCompactTokens(contextLimit)} tok'
                                : 'Turns: $turnsCount · Steps: $stepsCount · $tpsText\nIn: ${metrics.inputTokens} · Out: ${metrics.outputTokens} · Cache: ${metrics.cacheReadTokens} ($cacheHitPct%)\nContext: $contextTokens / $contextLimit ($usagePct%) · Cost: \$${metrics.totalCostUsd.toStringAsFixed(4)}',
                            child: Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 12,
                              runSpacing: 4,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.speed_outlined,
                                      size: 12.5,
                                      color: palette.textMuted,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        l10n.turnsAndStepsTps(turnsCount, stepsCount, tpsText),
                                        overflow: TextOverflow.ellipsis,
                                        maxLines: 1,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: palette.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.storage_outlined,
                                      size: 12.5,
                                      color: palette.textMuted,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        l10n.tokensAndCache(totalTokensText, cacheHitPct),
                                        overflow: TextOverflow.ellipsis,
                                        maxLines: 1,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: palette.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    SizedBox(
                                      width: 11,
                                      height: 11,
                                      child: CircularProgressIndicator(
                                        value: usageRatio,
                                        strokeWidth: 2,
                                        backgroundColor: palette.bgSubtle,
                                        valueColor: AlwaysStoppedAnimation<Color>(
                                          usageRatio > 0.75
                                              ? palette.warning
                                              : palette.textSecondary,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      '$usagePct%',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: palette.textSecondary,
                                        fontFamily: 'Menlo',
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
