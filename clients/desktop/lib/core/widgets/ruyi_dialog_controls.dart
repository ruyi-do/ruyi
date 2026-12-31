import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/ruyi_theme.dart';
import '../utils/app_strings.dart';

/// Standard dialog header matching SettingsDialog chrome.
class RuyiDialogHeader extends StatelessWidget {
  const RuyiDialogHeader({
    super.key,
    required this.palette,
    required this.title,
    required this.onClose,
  });

  final RuyiPalette palette;
  final String title;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 12, 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: RuyiTextStyles.section.copyWith(
                fontWeight: FontWeight.w600,
                color: palette.textPrimary,
              ),
            ),
          ),
          IconButton(
            tooltip: tr(context, en: 'Close', zh: '关闭'),
            onPressed: onClose,
            icon: HugeIcon(
              icon: RuyiIcons.close,
              size: 18,
              color: palette.textSecondary,
            ),
            visualDensity: VisualDensity.compact,
            splashRadius: 16,
          ),
        ],
      ),
    );
  }
}

/// Hairline-bordered card grouping related dialog or settings rows.
class RuyiSettingsCard extends StatelessWidget {
  const RuyiSettingsCard({
    super.key,
    required this.palette,
    required this.children,
  });

  final RuyiPalette palette;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: palette.bgCanvas,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        border: Border.all(color: palette.borderHairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i < children.length - 1)
              Divider(height: 1, color: palette.borderHairline),
          ],
        ],
      ),
    );
  }
}

/// Single key/control row inside a [RuyiSettingsCard].
class RuyiSettingsRow extends StatelessWidget {
  const RuyiSettingsRow({
    super.key,
    required this.palette,
    required this.title,
    this.subtitle,
    required this.trailing,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    this.onTap,
  });

  final RuyiPalette palette;
  final String title;
  final String? subtitle;
  final Widget trailing;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: RuyiTextStyles.body.copyWith(
                    fontWeight: FontWeight.w500,
                    color: palette.textPrimary,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          trailing,
        ],
      ),
    );
    if (onTap == null) return content;
    return InkWell(onTap: onTap, child: content);
  }
}

/// Compact rounded-rect segmented control shared by Settings and dialogs.
class RuyiCompactSegments<T> extends StatelessWidget {
  const RuyiCompactSegments({
    super.key,
    required this.palette,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final RuyiPalette palette;
  final T value;
  final List<(T, List<List<dynamic>>?, String)> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: palette.bgSubtle,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        border: Border.all(color: palette.borderHairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in items)
            _RuyiSegmentButton(
              palette: palette,
              icon: item.$2,
              label: item.$3,
              selected: item.$1 == value,
              onTap: () => onChanged(item.$1),
            ),
        ],
      ),
    );
  }
}

class _RuyiSegmentButton extends StatelessWidget {
  const _RuyiSegmentButton({
    required this.palette,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final RuyiPalette palette;
  final List<List<dynamic>>? icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(RuyiRadius.sm),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(RuyiRadius.sm),
          child: AnimatedContainer(
            duration: RuyiMotion.effective(context, RuyiMotion.instant),
            curve: RuyiMotion.curve,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: selected ? palette.bgCanvas : Colors.transparent,
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
              border: selected ? Border.all(color: palette.borderHairline) : null,
              boxShadow: selected ? context.tokens.elevationLow : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  HugeIcon(
                    icon: icon!,
                    size: 13.5,
                    color: selected ? palette.textPrimary : palette.textSecondary,
                  ),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.sectionHeader.copyWith(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? palette.textPrimary : palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows a single-field text prompt dialog whose [TextEditingController] is
/// owned and disposed by the dialog state so exit animations never touch a
/// disposed controller.
Future<String?> showRuyiTextPromptDialog({
  required BuildContext context,
  required String title,
  String initialValue = '',
  String? subtitle,
  String? hintText,
  TextStyle? titleStyle,
  double width = 380,
  int minLines = 1,
  int maxLines = 1,
  bool submitOnEnter = true,
  required String cancelLabel,
  required String confirmLabel,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _RuyiTextPromptDialog(
      title: title,
      initialValue: initialValue,
      subtitle: subtitle,
      hintText: hintText,
      titleStyle: titleStyle,
      width: width,
      minLines: minLines,
      maxLines: maxLines,
      submitOnEnter: submitOnEnter,
      cancelLabel: cancelLabel,
      confirmLabel: confirmLabel,
    ),
  );
}

class _RuyiTextPromptDialog extends StatefulWidget {
  const _RuyiTextPromptDialog({
    required this.title,
    required this.initialValue,
    required this.subtitle,
    required this.hintText,
    required this.titleStyle,
    required this.width,
    required this.minLines,
    required this.maxLines,
    required this.submitOnEnter,
    required this.cancelLabel,
    required this.confirmLabel,
  });

  final String title;
  final String initialValue;
  final String? subtitle;
  final String? hintText;
  final TextStyle? titleStyle;
  final double width;
  final int minLines;
  final int maxLines;
  final bool submitOnEnter;
  final String cancelLabel;
  final String confirmLabel;

  @override
  State<_RuyiTextPromptDialog> createState() => _RuyiTextPromptDialogState();
}

class _RuyiTextPromptDialogState extends State<_RuyiTextPromptDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title, style: widget.titleStyle),
      content: SizedBox(
        width: widget.width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.subtitle != null) ...[
              Text(
                widget.subtitle!,
                style: RuyiTextStyles.mono.copyWith(
                  color: context.palette.textMuted,
                ),
              ),
              const SizedBox(height: RuyiSpace.sm),
            ],
            TextField(
              controller: _ctrl,
              autofocus: true,
              minLines: widget.minLines,
              maxLines: widget.maxLines,
              onSubmitted: widget.submitOnEnter
                  ? (v) => Navigator.of(context).pop(v.trim())
                  : null,
              decoration: InputDecoration(
                isDense: true,
                hintText: widget.hintText,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
