part of 'settings_dialog.dart';

class _AppearancePane extends StatefulWidget {
  const _AppearancePane({
    required this.palette,
    required this.state,
    required this.cubit,
  });

  final RuyiPalette palette;
  final SettingsState state;
  final SettingsCubit cubit;

  @override
  State<_AppearancePane> createState() => _AppearancePaneState();
}

class _AppearancePaneState extends State<_AppearancePane> {
  late final TextEditingController _hexCtrl;
  String? _hexError;

  @override
  void initState() {
    super.initState();
    _hexCtrl = TextEditingController(
      text: widget.state.themeConfig.customAccentHex ?? '',
    );
  }

  @override
  void didUpdateWidget(covariant _AppearancePane oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextHex = widget.state.themeConfig.customAccentHex ?? '';
    if (oldWidget.state.themeConfig.customAccentHex !=
            widget.state.themeConfig.customAccentHex &&
        _hexCtrl.text != nextHex) {
      _hexCtrl.text = nextHex;
      _hexError = null;
    }
  }

  @override
  void dispose() {
    _hexCtrl.dispose();
    super.dispose();
  }

  Future<void> _applyCustomHex() async {
    final ok = await widget.cubit.setCustomAccentHex(_hexCtrl.text);
    if (!mounted) return;
    setState(() {
      _hexError = ok
          ? null
          : context.l10n.settingsdlgUseRrggbbFormat;
    });
  }

  Future<void> _exportJson() async {
    final payload = widget.state.themeConfig.toPrettyJson();
    await Clipboard.setData(ClipboardData(text: payload));
    if (!mounted) return;
    RuyiToast.show(
      context,
      context.l10n.settingsdlgThemeJsonCopiedToClipboard,
      kind: RuyiToastKind.success,
    );
  }

  Future<void> _importJson() async {
    final raw = await showDialog<String>(
      context: context,
      builder: (_) => _ImportThemeJsonDialog(palette: widget.palette),
    );
    if (raw == null || raw.trim().isEmpty || !mounted) return;
    try {
      await widget.cubit.importThemeJson(raw);
      if (!mounted) return;
      RuyiToast.show(
        context,
        context.l10n.settingsdlgThemeImported,
        kind: RuyiToastKind.success,
      );
    } on FormatException catch (e) {
      if (!mounted) return;
      RuyiToast.show(
        context,
        context.l10n.settingsdlgInvalidJson((e.message).toString()),
        kind: RuyiToastKind.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final state = widget.state;
    final config = state.themeConfig;
    final cubit = widget.cubit;
    final l10n = context.l10n;
    final isZh = Localizations.maybeLocaleOf(context)
            ?.languageCode
            .toLowerCase()
            .startsWith('zh') ??
        false;
    final brightness = Theme.of(context).brightness;
    final uiOptions = <String>[
      '',
      ...kRuyiUiFontPresets,
      if (config.uiFontFamily != null &&
          !kRuyiUiFontPresets.contains(config.uiFontFamily))
        config.uiFontFamily!,
    ];
    final codeOptions = <String>[
      ...kRuyiCodeFontPresets,
      if (!kRuyiCodeFontPresets.contains(config.codeFontFamily))
        config.codeFontFamily,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ThemePreviewCard(palette: palette),
        const SizedBox(height: RuyiSpace.lg),
        _SettingsCard(
          palette: palette,
          children: [
            _SettingsRow(
              palette: palette,
              title: l10n.themeSection,
              trailing: _CompactSegments<ThemeMode>(
                key: const ValueKey('settings_theme_mode'),
                palette: palette,
                value: state.themeMode,
                items: [
                  (ThemeMode.system, RuyiIcons.desktop, l10n.themeSystem),
                  (ThemeMode.light, RuyiIcons.lightMode, l10n.themeLight),
                  (ThemeMode.dark, RuyiIcons.darkMode, l10n.themeDark),
                ],
                onChanged: cubit.setThemeMode,
              ),
            ),
            _SettingsRow(
              palette: palette,
              title: context.l10n.settingsdlgContrast,
              subtitle: context.l10n.settingsdlgStrongerBordersAndHigherText,
              trailing: _CompactSegments<RuyiContrast>(
                key: const ValueKey('settings_contrast'),
                palette: palette,
                value: config.contrast,
                items: [
                  (RuyiContrast.standard, null, context.l10n.settingsdlgStandard),
                  (RuyiContrast.high, null, context.l10n.settingsdlgHigh),
                ],
                onChanged: cubit.setContrast,
              ),
            ),
            _SettingsRow(
              palette: palette,
              title: context.l10n.settingsdlgReduceMotion,
              subtitle: context.l10n.settingsdlgDisableNonEssentialAnimationsAnd,
              trailing: Switch(
                key: const ValueKey('settings_reduce_motion'),
                value: config.reduceMotion,
                onChanged: cubit.setReduceMotion,
              ),
            ),
          ],
        ),
        const SizedBox(height: RuyiSpace.lg),
        _SettingsCard(
          palette: palette,
          children: [
            Padding(
              padding: const EdgeInsets.all(RuyiSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    context.l10n.settingsdlgAccentColor,
                    style: RuyiTextStyles.label.copyWith(
                      fontWeight: FontWeight.w500,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: RuyiSpace.sm),
                  Wrap(
                    spacing: RuyiSpace.sm,
                    runSpacing: RuyiSpace.sm,
                    children: [
                      for (final preset in RuyiAccentPreset.all)
                        _AccentSwatch(
                          key: ValueKey('settings_accent_${preset.id}'),
                          palette: palette,
                          color: brightness == Brightness.dark
                              ? preset.darkAccent
                              : preset.lightAccent,
                          label: isZh ? preset.labelZh : preset.labelEn,
                          selected: config.customAccentHex == null &&
                              config.accentPresetId == preset.id,
                          onTap: () => cubit.setAccentPreset(preset.id),
                        ),
                    ],
                  ),
                  const SizedBox(height: RuyiSpace.md),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _hexCtrl,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _applyCustomHex(),
                          style: context.monoStyle.copyWith(
                            color: palette.textPrimary,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: context.l10n.settingsdlgCustomHex,
                            hintText: '#2B5B60',
                            errorText: _hexError,
                          ),
                        ),
                      ),
                      const SizedBox(width: RuyiSpace.sm),
                      OutlinedButton(
                        onPressed: _applyCustomHex,
                        child: Text(context.l10n.settingsdlgApply),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: RuyiSpace.lg),
        _SettingsCard(
          palette: palette,
          children: [
            _SettingsRow(
              palette: palette,
              title: context.l10n.settingsdlgUiFont,
              trailing: DropdownButton<String>(
                value: config.uiFontFamily ?? '',
                underline: const SizedBox.shrink(),
                dropdownColor: palette.bgCanvas,
                style: RuyiTextStyles.label.copyWith(color: palette.textPrimary),
                items: [
                  for (final f in uiOptions)
                    DropdownMenuItem<String>(
                      value: f,
                      child: Text(
                        f.isEmpty ? context.l10n.settingsdlgSystemDefault : f,
                      ),
                    ),
                ],
                onChanged: (v) => cubit.setUiFontFamily(v),
              ),
            ),
            _SettingsRow(
              palette: palette,
              title: context.l10n.settingsdlgCodeFont,
              trailing: DropdownButton<String>(
                value: config.codeFontFamily,
                underline: const SizedBox.shrink(),
                dropdownColor: palette.bgCanvas,
                style: context.monoStyle.copyWith(color: palette.textPrimary),
                items: [
                  for (final f in codeOptions)
                    DropdownMenuItem<String>(
                      value: f,
                      child: Text(f),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) cubit.setCodeFontFamily(v);
                },
              ),
            ),
            _SettingsRow(
              palette: palette,
              title: context.l10n.settingsdlgCodeFontSize,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: context.l10n.settingsdlgDecrease,
                    visualDensity: VisualDensity.compact,
                    onPressed: config.codeFontSize > RuyiThemeConfig.minCodeFontSize
                        ? () => cubit.setCodeFontSize(config.codeFontSize - 0.5)
                        : null,
                    icon: HugeIcon(
                      icon: RuyiIcons.chevronLeft,
                      size: 16,
                      color: palette.textSecondary,
                    ),
                  ),
                  SizedBox(
                    width: 44,
                    child: Text(
                      '${config.codeFontSize.toStringAsFixed(1)}px',
                      textAlign: TextAlign.center,
                      style: RuyiTextStyles.label.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: context.l10n.settingsdlgIncrease,
                    visualDensity: VisualDensity.compact,
                    onPressed: config.codeFontSize < RuyiThemeConfig.maxCodeFontSize
                        ? () => cubit.setCodeFontSize(config.codeFontSize + 0.5)
                        : null,
                    icon: HugeIcon(
                      icon: RuyiIcons.chevronRight,
                      size: 16,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: RuyiSpace.lg),
        Wrap(
          spacing: RuyiSpace.sm,
          runSpacing: RuyiSpace.sm,
          children: [
            OutlinedButton(
              onPressed: _importJson,
              child: Text(context.l10n.settingsdlgImportJson),
            ),
            OutlinedButton(
              onPressed: _exportJson,
              child: Text(context.l10n.settingsdlgExportJson),
            ),
            TextButton(
              onPressed: cubit.resetAppearance,
              child: Text(context.l10n.settingsdlgResetDefaults),
            ),
          ],
        ),
      ],
    );
  }
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    super.key,
    required this.palette,
    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final RuyiPalette palette;
  final Color color;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? palette.accentSoft : palette.bgCanvas,
            borderRadius: BorderRadius.circular(RuyiRadius.md),
            border: Border.all(
              color: selected ? palette.accent : palette.borderHairline,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: RuyiTextStyles.caption.copyWith(
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: palette.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemePreviewCard extends StatelessWidget {
  const _ThemePreviewCard({
    required this.palette,
  });

  final RuyiPalette palette;

  @override
  Widget build(BuildContext context) {
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    return Container(
      key: const ValueKey('settings_theme_preview'),
      height: 72,
      decoration: BoxDecoration(
        color: palette.bgCanvas,
        borderRadius: BorderRadius.circular(RuyiRadius.lg),
        border: Border.all(color: palette.borderHairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Container(
            width: 56,
            color: palette.bgSidebar,
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  height: 6,
                  width: 32,
                  decoration: BoxDecoration(
                    color: palette.accent,
                    borderRadius: BorderRadius.circular(RuyiRadius.pill),
                  ),
                ),
                const SizedBox(height: 5),
                Container(
                  height: 5,
                  width: 32,
                  decoration: BoxDecoration(
                    color: palette.borderStrong,
                    borderRadius: BorderRadius.circular(RuyiRadius.pill),
                  ),
                ),
                const SizedBox(height: 5),
                Container(
                  height: 5,
                  width: 22,
                  decoration: BoxDecoration(
                    color: palette.borderHairline,
                    borderRadius: BorderRadius.circular(RuyiRadius.pill),
                  ),
                ),
              ],
            ),
          ),
          VerticalDivider(width: 1, color: palette.borderHairline),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: palette.accent,
                      borderRadius: BorderRadius.circular(RuyiRadius.pill),
                    ),
                    child: Text(
                      context.l10n.settingsdlgPrimary,
                      style: RuyiTextStyles.micro.copyWith(color: onPrimary),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: palette.accentSoft,
                        borderRadius: RuyiRadius.radiusMd,
                      ),
                      child: Text(
                        context.l10n.settingsdlgShapeTheNextStep,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.micro.copyWith(
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    context.l10n.settingsdlgReadyWhenYouAreHere,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ImportThemeJsonDialog extends StatefulWidget {
  const _ImportThemeJsonDialog({required this.palette});

  final RuyiPalette palette;

  @override
  State<_ImportThemeJsonDialog> createState() => _ImportThemeJsonDialogState();
}

class _ImportThemeJsonDialogState extends State<_ImportThemeJsonDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: widget.palette.bgCanvas,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RuyiRadius.lg),
        side: BorderSide(color: widget.palette.borderHairline),
      ),
      title: Text(
        context.l10n.settingsdlgImportThemeJson,
        style: RuyiTextStyles.title.copyWith(color: widget.palette.textPrimary),
      ),
      content: SizedBox(
        width: 420,
        child: TextField(
          controller: _ctrl,
          autofocus: true,
          maxLines: 7,
          style: context.monoStyle.copyWith(color: widget.palette.textPrimary),
          decoration: const InputDecoration(
            hintText: '{\n  "accentPresetId": "indigo",\n  "contrast": "high"\n}',
            isDense: true,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: Text(context.l10n.settingsdlgImport),
        ),
      ],
    );
  }
}
