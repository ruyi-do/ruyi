import 'dart:async';

import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
import 'session_error_view.dart';

class SessionErrorCard extends StatefulWidget {
  const SessionErrorCard({
    super.key,
    required this.view,
    required this.onRetry,
    required this.onSwitchModel,
    required this.onOpenHost,
    this.retryFocusNode,
  });

  final SessionErrorView view;
  final VoidCallback onRetry;
  final VoidCallback onSwitchModel;
  final VoidCallback onOpenHost;
  final FocusNode? retryFocusNode;

  @override
  State<SessionErrorCard> createState() => _SessionErrorCardState();
}

class _SessionErrorCardState extends State<SessionErrorCard> {
  bool _detailsExpanded = false;
  bool _copied = false;
  bool _copyFocused = false;
  Timer? _copyTimer;

  @override
  void dispose() {
    _copyTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyDetails() async {
    await Clipboard.setData(ClipboardData(text: widget.view.technicalDetail));
    if (!mounted) return;
    setState(() => _copied = true);
    _copyTimer?.cancel();
    _copyTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTimeout = widget.view.kind == SessionErrorKind.timeout;
    final isHost = widget.view.kind == SessionErrorKind.host;
    final background = isTimeout ? palette.warningBg : palette.errorBg;
    final border = isTimeout ? palette.warningBorder : palette.errorBorder;
    final semantic = isTimeout ? palette.warning : palette.error;
    final title = switch (widget.view.kind) {
      SessionErrorKind.timeout => context.l10n.sessionErrorCardModelResponseTimedOut,
      SessionErrorKind.host => context.l10n.sessionErrorCardHostConnectionLost,
      SessionErrorKind.generic => context.l10n.sessionErrorCardConnectionIssue,
    };
    final description = switch (widget.view.kind) {
      SessionErrorKind.timeout => context.l10n.sessionErrorCardTheModelStreamStoppedResponding,
      SessionErrorKind.host => context.l10n.sessionErrorCardTheDesktopAppCannotReach,
      SessionErrorKind.generic => context.l10n.sessionErrorCardThisRequestCouldNotFinish,
    };

    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: RuyiLayout.proseMaxWidth),
        child: Container(
          key: const ValueKey('session_error_card'),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: background,
            borderRadius: RuyiRadius.radiusLg,
            border: Border.all(color: border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  HugeIcon(
                    icon: isTimeout ? RuyiIcons.timer : RuyiIcons.error,
                    size: 16,
                    color: semantic,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.bodySmall.copyWith(
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    key: const ValueKey('session_error_details_toggle'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 28),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: palette.textMuted,
                      textStyle: RuyiTextStyles.caption,
                    ),
                    onPressed: () => setState(
                      () => _detailsExpanded = !_detailsExpanded,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          context.l10n.sessionErrorCardTechnicalDetails,
                        ),
                        const SizedBox(width: 2),
                        HugeIcon(
                          icon: _detailsExpanded
                              ? RuyiIcons.chevronUp
                              : RuyiIcons.chevronDown,
                          size: 13,
                          color: palette.textMuted,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: 24),
                child: Text(
                  description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.bodySmall.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(left: 24),
                child: Wrap(
                  spacing: 4,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton(
                      key: const ValueKey('session_error_retry'),
                      focusNode: widget.retryFocusNode,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 28),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        backgroundColor: palette.accent,
                        foregroundColor: Theme.of(context).colorScheme.onPrimary,
                        textStyle: RuyiTextStyles.caption.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: RuyiRadius.radiusMd,
                        ),
                      ),
                      onPressed: widget.onRetry,
                      child: Text(context.l10n.retry),
                    ),
                    if (isHost)
                      TextButton(
                        key: const ValueKey('session_error_open_host'),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 28),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          foregroundColor: palette.accent,
                          textStyle: RuyiTextStyles.caption.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        onPressed: widget.onOpenHost,
                        child: Text(
                          context.l10n.sessionErrorCardCheckHostConnection,
                        ),
                      ),
                    if (widget.view.kind == SessionErrorKind.generic)
                      TextButton(
                        key: const ValueKey('session_error_switch_model'),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 28),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          foregroundColor: palette.accent,
                          textStyle: RuyiTextStyles.caption.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        onPressed: widget.onSwitchModel,
                        child: Text(
                          context.l10n.sessionErrorCardSwitchModel,
                        ),
                      ),
                  ],
                ),
              ),
              if (_detailsExpanded) ...[
                const SizedBox(height: 10),
                Container(
                  key: const ValueKey('session_error_technical_details'),
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                  decoration: BoxDecoration(
                    color: palette.bgCode,
                    borderRadius: RuyiRadius.radiusMd,
                    border: Border.all(color: palette.borderHairline),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: SelectableText(
                          widget.view.technicalDetail,
                          style: RuyiTextStyles.mono.copyWith(
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Tooltip(
                        message: context.l10n.copy,
                        child: AnimatedContainer(
                          key: const ValueKey('session_error_copy_ring'),
                          duration: RuyiMotion.effective(
                            context,
                            RuyiMotion.instant,
                          ),
                          curve: RuyiMotion.curve,
                          decoration: BoxDecoration(
                            borderRadius: RuyiRadius.radiusSm,
                            border: _copyFocused
                                ? Border.all(color: palette.accent, width: 2)
                                : null,
                          ),
                          child: Material(
                            color: Colors.transparent,
                            borderRadius: RuyiRadius.radiusSm,
                            child: InkWell(
                              key: const ValueKey('session_error_copy'),
                              onTap: _copyDetails,
                              onFocusChange: (value) {
                                if (value != _copyFocused) {
                                  setState(() => _copyFocused = value);
                                }
                              },
                              focusColor: Colors.transparent,
                              borderRadius: RuyiRadius.radiusSm,
                              hoverColor: palette.bgHover,
                              child: SizedBox(
                                width: 28,
                                height: 28,
                                child: Center(
                                  child: HugeIcon(
                                    icon: _copied
                                        ? RuyiIcons.check
                                        : RuyiIcons.copy,
                                    size: 14,
                                    color: _copied
                                        ? palette.success
                                        : palette.textMuted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
