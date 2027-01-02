import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/error_mapper.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';
import 'icon_rail.dart';

class MissingAuthBanner extends StatelessWidget {
  const MissingAuthBanner({
    required this.onConfigure,
    this.floatingLeftRailInset = 0,
  });

  final VoidCallback onConfigure;
  final double floatingLeftRailInset;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.connected != n.connected ||
          p.providers != n.providers ||
          p.session.activeModel != n.session.activeModel,
      builder: (context, state) {
        if (!state.connected || state.providers.isEmpty) {
          return const SizedBox.shrink();
        }
        final blocking = state.blockingUnconfiguredProvider;
        if (blocking == null) {
          return const SizedBox.shrink();
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            const baseLeft = 20.0;
            const baseRight = 20.0;
            final leftPad = floatingLeftRailPadding(
              availableWidth: constraints.maxWidth,
              baseLeft: baseLeft,
              baseRight: baseRight,
              floatingLeftRailInset: floatingLeftRailInset,
            );
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Container(
                  margin: EdgeInsets.fromLTRB(leftPad, 0, baseRight, 8),
              decoration: BoxDecoration(
                color: palette.warningBg,
                border: Border.all(
                  color: palette.warningBorder.withValues(alpha: 0.7),
                ),
                borderRadius: BorderRadius.circular(RuyiRadius.md),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  HugeIcon(icon: RuyiIcons.lock, size: 15, color: palette.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.missingAuthBanner(blocking.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.label.copyWith( color: palette.textPrimary),
                    ),
                  ),
                  TextButton(
                    onPressed: onConfigure,
                    child: Text(l10n.configureKey),
                  ),
                ],
              ),
            ),
          ),
        );
          },
        );
      },
    );
  }
}

class ErrorBanner extends StatelessWidget {
  const ErrorBanner({this.leftInset = 0});

  final double leftInset;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final wbError = context.select((WorkbenchBloc b) => b.state.errorMessage);
    final wbErrorCode = context.select((WorkbenchBloc b) => b.state.errorCode);
    final lastFailedPrompt = context.select((WorkbenchBloc b) => b.state.lastFailedPrompt);
    // Connection errors render inline at the end of the timeline.
    if (wbError == null || wbError.startsWith('SSE stream error:')) {
      return const SizedBox.shrink();
    }
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final message = humanizeError(wbError, zh: isZh);
    final hint = errorRecoveryHint(wbErrorCode, zh: isZh);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: palette.errorBg,
        border: Border(bottom: BorderSide(color: palette.errorBorder)),
      ),
      padding: EdgeInsets.fromLTRB(12 + leftInset, 6, 12, 6),
      child: Row(
        children: [
          HugeIcon(icon: RuyiIcons.error, size: 16, color: palette.error),
          const SizedBox(width: 8),
          if (wbErrorCode != null && wbErrorCode.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: palette.bgCanvas,
                borderRadius: BorderRadius.circular(RuyiRadius.xs),
                border: Border.all(color: palette.errorBorder),
              ),
              child: Text(
                wbErrorCode,
                style: RuyiTextStyles.micro.copyWith(
                  
                  fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                  color: palette.error,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: SelectableText(
              hint == null ? message : '$message · $hint',
              style: RuyiTextStyles.label.copyWith( color: palette.error),
            ),
          ),
          if (wbErrorCode == 'KERNEL_UNAVAILABLE' || wbErrorCode == 'HTTP_503')
            TextButton(
              onPressed: () =>
                  context.read<WorkbenchBloc>().add(const WorkbenchKernelHealthRequested()),
              style: TextButton.styleFrom(foregroundColor: palette.error),
              child: Text(context.l10n.retry),
            )
          else if (lastFailedPrompt != null)
            TextButton(
              onPressed: () =>
                  context.read<WorkbenchBloc>().add(WorkbenchRetryPrompt(lastFailedPrompt)),
              style: TextButton.styleFrom(foregroundColor: palette.error),
              child: Text(context.l10n.retry),
            ),
          IconButton(
            tooltip: context.l10n.close,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            padding: EdgeInsets.zero,
            icon: HugeIcon(icon: RuyiIcons.close, size: 14, color: palette.error),
            onPressed: () =>
                context.read<WorkbenchBloc>().add(const WorkbenchErrorCleared()),
          ),
        ],
      ),
    );
  }
}

class ModeBanner extends StatelessWidget {
  const ModeBanner({this.leftInset = 0});

  final double leftInset;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (prev, next) =>
          prev.connected != next.connected ||
          prev.activeSessionId != next.activeSessionId ||
          prev.sessions != next.sessions ||
          prev.session.preset != next.session.preset ||
          prev.session.approvalPolicy != next.session.approvalPolicy ||
          prev.thinkingLevel != next.thinkingLevel ||
          prev.kernelAvailable != next.kernelAvailable ||
          prev.summaryStreamConnected != next.summaryStreamConnected ||
          prev.showAuditCards != next.showAuditCards ||
          prev.session.turnRunning != next.session.turnRunning,
      builder: (context, state) {
        if (!state.connected) return const SizedBox.shrink();
        String mode = 'real';
        for (final s in state.sessions) {
          if (s.sessionId == state.activeSessionId) {
            mode = s.mode.isEmpty ? 'real' : s.mode;
            break;
          }
        }
        final modeLabel = switch (mode) {
          'dry-run' => tr(context, en: 'Dry-run', zh: '预演'),
          'replay' => tr(context, en: 'Replay', zh: '回放'),
          _ => tr(context, en: 'Real', zh: '真实执行'),
        };
        final modeIcon = switch (mode) {
          'dry-run' => RuyiIcons.test,
          'replay' => RuyiIcons.retry,
          _ => RuyiIcons.play,
        };
        final kernelMissing = !state.kernelAvailable;
        final streamReconnecting = !state.summaryStreamConnected;
        final showBanner =
            mode != 'real' || kernelMissing || streamReconnecting || state.showAuditCards;
        if (!showBanner) return const SizedBox.shrink();
        return Container(
          width: double.infinity,
          padding: EdgeInsets.fromLTRB(16 + leftInset, 4, 16, 4),
          decoration: BoxDecoration(
            color: palette.bgCanvas,
            border: Border(
              bottom: BorderSide(
                color: palette.borderHairline.withValues(alpha: 0.45),
              ),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Tooltip(
                        message: tr(
                          context,
                          en: 'Execution mode: real applies changes, dry-run simulates effects, replay reuses recorded outcomes.',
                          zh: '执行模式：真实执行会读写文件，预演模式仅模拟效应，回放模式复用已记录结果。',
                        ),
                        child: Container(
                          key: const ValueKey('mode_banner_badge'),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                          decoration: BoxDecoration(
                            color: palette.bgSubtle,
                            borderRadius: BorderRadius.circular(RuyiRadius.pill),
                            border: Border.all(color: palette.borderHairline),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              HugeIcon(
                                icon: modeIcon,
                                size: 12,
                                color: palette.textSecondary,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                modeLabel,
                                style: RuyiTextStyles.caption.copyWith(
                                  fontWeight: FontWeight.w500,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (kernelMissing)
                        _bannerChip(
                          palette,
                          RuyiIcons.warning,
                          context.l10n.kernelMissingTitle,
                          palette.error,
                        ),
                      if (!state.summaryStreamConnected)
                        _bannerChip(
                          palette,
                          RuyiIcons.swap,
                          tr(context, en: 'Reconnecting', zh: '重连中'),
                          palette.warning,
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: () => context
                    .read<WorkbenchBloc>()
                    .add(WorkbenchAuditVisibilityChanged(!state.showAuditCards)),
                borderRadius: BorderRadius.circular(RuyiRadius.pill),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: state.showAuditCards
                        ? palette.accent.withValues(alpha: 0.08)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(RuyiRadius.pill),
                  ),
                  child: Text(
                    state.showAuditCards
                        ? tr(context, en: 'Hide audit trail', zh: '隐藏审计轨迹')
                        : tr(context, en: 'Show audit trail', zh: '显示审计轨迹'),
                    style: RuyiTextStyles.caption.copyWith(
                      
                      fontWeight: state.showAuditCards ? FontWeight.w500 : FontWeight.w400,
                      color: state.showAuditCards ? palette.accent : palette.textMuted,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _bannerChip(RuyiPalette palette, List<List<dynamic>> icon, String label, Color color) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          HugeIcon(icon: icon, size: 11.5, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: RuyiTextStyles.caption.copyWith( color: color, fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback),
          ),
        ],
      ),
    );
  }
}
