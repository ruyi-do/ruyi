import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';

/// Shared empty state panel used across Inspector tabs (Review, Files, Jobs,
/// Terminal, Browser).
class InspectorEmptyState extends StatelessWidget {
  const InspectorEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.description,
    this.actions,
    this.compact = false,
  });

  final List<List<dynamic>> icon;
  final String title;
  final String? description;
  final List<Widget>? actions;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: palette.accentSoft,
            borderRadius: RuyiRadius.radiusMd,
            border: Border.all(
              color: palette.accent.withValues(alpha: 0.18),
            ),
          ),
          alignment: Alignment.center,
          child: HugeIcon(
            icon: icon,
            size: 20,
            color: palette.accent,
          ),
        ),
        const SizedBox(height: RuyiSpace.md),
        Text(
          title,
          textAlign: TextAlign.center,
          style: RuyiTextStyles.title.copyWith(
            color: palette.textPrimary,
          ),
        ),
        if (description != null && description!.isNotEmpty) ...[
          const SizedBox(height: RuyiSpace.xs),
          Text(
            description!,
            textAlign: TextAlign.center,
            style: RuyiTextStyles.caption.copyWith(
              color: palette.textMuted,
            ),
          ),
        ],
        if (actions != null && actions!.isNotEmpty) ...[
          const SizedBox(height: RuyiSpace.md),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: actions!,
          ),
        ],
      ],
    );

    if (compact) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 276),
          child: Padding(
            padding: const EdgeInsets.all(RuyiSpace.lg),
            child: content,
          ),
        ),
      );
    }

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(RuyiSpace.lg),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 276),
          padding: const EdgeInsets.all(RuyiSpace.lg),
          decoration: BoxDecoration(
            color: palette.bgSubtle.withValues(alpha: 0.45),
            borderRadius: RuyiRadius.radiusLg,
            border: Border.all(
              color: palette.borderHairline.withValues(alpha: 0.85),
            ),
          ),
          child: content,
        ),
      ),
    );
  }
}
