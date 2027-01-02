import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';

Future<void> showWorkbenchKeyboardShortcutsDialog(BuildContext context) async {
  final l10n = context.l10n;
  final rows = <(String, String)>[
    ('⌘N', l10n.newSession),
    ('⌘K', l10n.commandPaletteMenu),
    ('⌘F', tr(context, en: 'Search in conversation', zh: '会话内搜索')),
    ('⌘O', l10n.openWorkspace),
    ('⌘,', l10n.preferencesMenu),
    ('⇧⌘K', l10n.providerKeysMenu),
    ('⌘1–⌘5', tr(context, en: 'Inspector: New Tab / Review / Terminal / Files / Browser', zh: '检查器：新标签 / 审阅 / 终端 / 文件 / 浏览器')),
    ('⌘\\', l10n.toggleSidebar),
    ('⇧⌘I', l10n.toggleInspector),
    ('⌘J', tr(context, en: 'Toggle inspector', zh: '切换检查器')),
    ('⌥Space', tr(context, en: 'Global quick composer', zh: '全局快速输入')),
    ('⌘.', l10n.interruptTurn),
    ('⌥A', tr(context, en: 'Allow the first pending approval', zh: '允许首个待审批')),
    ('⌥⇧A', tr(context, en: 'Always allow the first pending approval', zh: '总是允许首个待审批')),
    ('⌥D', tr(context, en: 'Deny the first pending approval', zh: '拒绝首个待审批')),
    ('⌘/ ', tr(context, en: 'Shortcut help', zh: '快捷键帮助')),
  ];
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      final palette = ctx.palette;
      return AlertDialog(
        backgroundColor: palette.bgCanvas,
        surfaceTintColor: Colors.transparent,
        title: Text(tr(ctx, en: 'Keyboard shortcuts', zh: '键盘快捷键')),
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
