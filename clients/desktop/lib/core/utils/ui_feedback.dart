import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/ruyi_theme.dart';
import 'app_strings.dart';

enum RuyiToastKind { info, success, warning, error }

Color _readableOn(Color bg) {
  final l = bg.computeLuminance();
  final whiteRatio = 1.05 / (l + 0.05);
  final darkRatio = (l + 0.05) / 0.05;
  return darkRatio >= whiteRatio ? const Color(0xFF111827) : Colors.white;
}

/// Unified floating toast feedback backed by [ScaffoldMessenger].
class RuyiToast {
  const RuyiToast._();

  static void show(
    BuildContext context,
    String message, {
    RuyiToastKind kind = RuyiToastKind.info,
    Duration duration = const Duration(seconds: 3),
    SnackBarAction? action,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final palette = context.palette;
    final bg = switch (kind) {
      RuyiToastKind.success => palette.accent,
      RuyiToastKind.info => palette.accent,
      RuyiToastKind.warning => palette.warning,
      RuyiToastKind.error => palette.error,
    };
    final fg = _readableOn(bg);

    SnackBarAction? snackAction;
    if (action != null) {
      snackAction = SnackBarAction(
        label: action.label,
        textColor: fg,
        disabledTextColor: fg.withValues(alpha: 0.5),
        onPressed: action.onPressed,
      );
    }

    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              HugeIcon(
                icon: switch (kind) {
                  RuyiToastKind.success => HugeIcons.strokeRoundedCheckmarkCircle02,
                  RuyiToastKind.info => HugeIcons.strokeRoundedInformationCircle,
                  RuyiToastKind.warning => HugeIcons.strokeRoundedAlert02,
                  RuyiToastKind.error => HugeIcons.strokeRoundedAlertCircle,
                },
                size: 16,
                color: fg,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(fontSize: 12.5, color: fg),
                ),
              ),
            ],
          ),
          backgroundColor: bg,
          duration: duration,
          behavior: SnackBarBehavior.floating,
          elevation: 4,
          action: snackAction,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(RuyiRadius.md),
            side: BorderSide(color: fg.withValues(alpha: 0.15)),
          ),
        ),
      );
  }
}

/// Palette-consistent confirmation dialog returning `true` only on confirm.
Future<bool> showRuyiConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String? confirmLabel,
  String? cancelLabel,
  bool danger = false,
}) async {
  final palette = context.palette;
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final cancelFg = palette.textSecondary;
      final confirmBg = danger ? palette.error : palette.accent;
      return AlertDialog(
        backgroundColor: palette.bgCanvas,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(RuyiRadius.lg),
          side: BorderSide(color: palette.borderHairline),
        ),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: palette.textPrimary,
          ),
        ),
        content: Text(
          message,
          style: TextStyle(
            fontSize: 12.5,
            height: 19 / 12.5,
            color: palette.textSecondary,
          ),
        ),
        actions: [
          TextButton(
            autofocus: danger,
            onPressed: () => Navigator.of(ctx).pop(false),
            style: TextButton.styleFrom(foregroundColor: cancelFg),
            child: Text(
              cancelLabel ?? ctx.l10n.cancel,
            ),
          ),
          const SizedBox(width: 4),
          FilledButton(
            autofocus: !danger,
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: confirmBg,
              foregroundColor: _readableOn(confirmBg),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(RuyiRadius.md),
              ),
            ),
            child: Text(
              confirmLabel ?? tr(ctx, en: 'Confirm', zh: '确认'),
            ),
          ),
        ],
      );
    },
  );
  return result ?? false;
}
