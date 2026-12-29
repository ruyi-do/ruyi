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
          color: RuyiColors.bgCanvas,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: RuyiColors.bgCanvas,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: RuyiColors.borderStrong),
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
                              style: const TextStyle(
                                fontSize: 13.5,
                                height: 1.45,
                                color: RuyiColors.textPrimary,
                              ),
                              decoration: const InputDecoration(
                                hintText: 'Ask ruyi… (⌘Enter to send)',
                                hintStyle: TextStyle(
                                  fontSize: 13.5,
                                  color: RuyiColors.textMuted,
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
                                          tooltip: 'Quick actions',
                                          enabled: state.connected,
                                          padding: EdgeInsets.zero,
                                          style: IconButton.styleFrom(
                                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                            minimumSize: const Size(28, 28),
                                            padding: EdgeInsets.zero,
                                          ),
                                          icon: const Icon(
                                            Icons.add_circle_outline,
                                            size: 18,
                                            color: RuyiColors.textSecondary,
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
                                          itemBuilder: (_) => const [
                                            PopupMenuItem(
                                              value: 'real',
                                              child: Text('New Real Session'),
                                            ),
                                            PopupMenuItem(
                                              value: 'dry-run',
                                              child: Text('New Dry-Run Session'),
                                            ),
                                            PopupMenuDivider(),
                                            PopupMenuItem(
                                              value: 'open_ws',
                                              child: Text('Open Workspace…'),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(width: 4),
                                        PopupMenuButton<String>(
                                          tooltip: 'Preset & Approval Policy',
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
                                              color: RuyiColors.bgSidebar,
                                              borderRadius: BorderRadius.circular(8),
                                              border: Border.all(
                                                color: RuyiColors.borderHairline,
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const Icon(
                                                  Icons.shield_outlined,
                                                  size: 13,
                                                  color: RuyiColors.textSecondary,
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  '${state.preset} · ${state.approvalPolicy}',
                                                  style: const TextStyle(
                                                    fontSize: 11.5,
                                                    color: RuyiColors.textSecondary,
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                                const Icon(
                                                  Icons.keyboard_arrow_down,
                                                  size: 14,
                                                  color: RuyiColors.textMuted,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        PopupMenuButton<String>(
                                          tooltip: 'Prompt delivery',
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
                                                  style: const TextStyle(
                                                    fontSize: 11.5,
                                                    color: RuyiColors.textSecondary,
                                                  ),
                                                ),
                                                const Icon(
                                                  Icons.keyboard_arrow_down,
                                                  size: 14,
                                                  color: RuyiColors.textMuted,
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
                                          tooltip: 'Select model',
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
                                                    style: const TextStyle(
                                                      fontSize: 11.5,
                                                      color: RuyiColors.textSecondary,
                                                      fontWeight: FontWeight.w500,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 2),
                                                const Icon(
                                                  Icons.keyboard_arrow_down,
                                                  size: 14,
                                                  color: RuyiColors.textMuted,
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
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              color: RuyiColors.textMuted,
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
                                  message: 'Stop turn',
                                  child: InkWell(
                                    onTap: () => context
                                        .read<WorkbenchBloc>()
                                        .add(const WorkbenchInterruptRequested()),
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      width: 30,
                                      height: 30,
                                      decoration: BoxDecoration(
                                        color: RuyiColors.error,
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
                                message: 'Send (⌘Enter)',
                                child: InkWell(
                                  onTap: state.activeSessionId == null ? null : onSubmit,
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    width: 30,
                                    height: 30,
                                    decoration: BoxDecoration(
                                      color: state.activeSessionId == null
                                          ? RuyiColors.bgSubtle
                                          : RuyiColors.accent,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Icon(
                                      Icons.arrow_upward_rounded,
                                      size: 17,
                                      color: state.activeSessionId == null
                                          ? RuyiColors.textMuted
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
                                color: RuyiColors.textMuted,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                hostState.isConnected
                                    ? (hostState.endpoint?.managed == false ? 'Remote' : 'Local')
                                    : 'Offline',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: RuyiColors.textSecondary,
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
                                      const Icon(
                                        Icons.folder_outlined,
                                        size: 12,
                                        color: RuyiColors.textMuted,
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          wsName,
                                          overflow: TextOverflow.ellipsis,
                                          maxLines: 1,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: RuyiColors.textSecondary,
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
                                    const Icon(
                                      Icons.speed_outlined,
                                      size: 12.5,
                                      color: RuyiColors.textMuted,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        '$turnsCount ${turnsCount == 1 ? 'turn' : 'turns'} $stepsCount ${stepsCount == 1 ? 'step' : 'steps'} · $tpsText',
                                        overflow: TextOverflow.ellipsis,
                                        maxLines: 1,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: RuyiColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.storage_outlined,
                                      size: 12.5,
                                      color: RuyiColors.textMuted,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        '$totalTokensText · Cache $cacheHitPct%',
                                        overflow: TextOverflow.ellipsis,
                                        maxLines: 1,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: RuyiColors.textSecondary,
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
                                        backgroundColor: RuyiColors.bgSubtle,
                                        valueColor: AlwaysStoppedAnimation<Color>(
                                          usageRatio > 0.75
                                              ? RuyiColors.warning
                                              : RuyiColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      '$usagePct%',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: RuyiColors.textSecondary,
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
