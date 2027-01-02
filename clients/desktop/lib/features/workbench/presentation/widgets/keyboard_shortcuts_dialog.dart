import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';

Future<void> showWorkbenchKeyboardShortcutsDialog(BuildContext context) async {
  final l10n = context.l10n;
  final rows = <(String, String)>[
    ('⌘N', l10n.newSession),
    ('⌘K', l10n.commandPaletteMenu),
    ('⌘F', context.l10n.keyboardShortcutsDlgSearchInConversation),
    ('⌘O', l10n.openWorkspace),
    ('⌘,', l10n.preferencesMenu),
    ('⇧⌘K', l10n.providerKeysMenu),
    ('⌘1–⌘5', context.l10n.keyboardShortcutsDlgInspectorNewTabReviewTermina),
    ('⌘\\', l10n.toggleSidebar),
    ('⇧⌘I', l10n.toggleInspector),
    ('⌘J', context.l10n.keyboardShortcutsDlgToggleInspector),
    ('⌥Space', context.l10n.keyboardShortcutsDlgGlobalQuickComposer),
    ('⌘.', l10n.interruptTurn),
    ('⌥A', context.l10n.keyboardShortcutsDlgAllowTheFirstPendingApproval),
    ('⌥⇧A', context.l10n.keyboardShortcutsDlgAlwaysAllowTheFirstPending),
    ('⌥D', context.l10n.keyboardShortcutsDlgDenyTheFirstPendingApproval),
    ('⌘/ ', context.l10n.keyboardShortcutsDlgShortcutHelp),
  ];
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      final palette = ctx.palette;
      return AlertDialog(
        backgroundColor: palette.bgCanvas,
        surfaceTintColor: Colors.transparent,
        title: Text(ctx.l10n.keyboardShortcutsDlgKeyboardShortcuts),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final row in rows)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Container(
                          constraints: const BoxConstraints(minWidth: 120),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: palette.bgSubtle,
                            borderRadius: BorderRadius.circular(RuyiRadius.sm),
                            border: Border.all(color: palette.borderHairline),
                          ),
                          child: Text(
                            row.$1,
                            textAlign: TextAlign.center,
                            style: RuyiTextStyles.caption.copyWith(
                              fontFamily: RuyiTextStyles.monoFamily,
                              fontFamilyFallback: RuyiTextStyles.monoFallback,
                              color: palette.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            row.$2,
                            style: RuyiTextStyles.bodySmall.copyWith(color: palette.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(ctx.l10n.close),
          ),
        ],
      );
    },
  );
}
