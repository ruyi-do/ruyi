import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../core/widgets/ruyi_dialog_controls.dart';
import '../../../updater/presentation/cubit/update_cubit.dart';
import '../../../updater/presentation/cubit/update_state.dart';
import '../../../workbench/domain/entities/workbench_entities.dart';
import '../../../workbench/presentation/bloc/workbench_bloc.dart';
import '../../../workbench/presentation/bloc/workbench_event.dart';
import '../../../workbench/presentation/bloc/workbench_state.dart';
import '../cubit/settings_cubit.dart';
import '../cubit/settings_state.dart';
import 'custom_provider_dialog.dart';
import 'extensions_settings_pane.dart';
import 'hooks_settings_pane.dart';
import 'schedules_settings_pane.dart';

enum _SettingsSection {
  general,
  appearance,
  extensions,
  hooks,
  schedules,
  keys,
  updates,
}

class SettingsDialog extends StatefulWidget {
  const SettingsDialog({
    super.key,
    this.onOpenProviderKeys,
    this.providers = const [],
    this.diagnosticsClient,
  });

  final VoidCallback? onOpenProviderKeys;
  final List<ProviderEntity> providers;
  final RuyiApiClient? diagnosticsClient;

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<SettingsDialog> {
  _SettingsSection _active = _SettingsSection.general;

  UpdateCubit? _tryGetUpdateCubit(BuildContext context) {
    try {
      return context.read<UpdateCubit>();
    } on Object {
      return sl.isRegistered<UpdateCubit>() ? sl<UpdateCubit>() : null;
    }
  }

  WorkbenchBloc? _tryGetWorkbenchBloc(BuildContext context) {
    try {
      return context.read<WorkbenchBloc>();
    } on Object {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final updateCubit = _tryGetUpdateCubit(context);
    final wbBloc = _tryGetWorkbenchBloc(context);
    final defaultWorkspaceRoot = wbBloc?.state.activeWorkspaceRoot() ?? '';

    final sections = <_SettingsSection>[
      _SettingsSection.general,
      _SettingsSection.appearance,
      _SettingsSection.extensions,
      _SettingsSection.hooks,
      _SettingsSection.schedules,
      if (widget.onOpenProviderKeys != null) _SettingsSection.keys,
      if (updateCubit != null) _SettingsSection.updates,
    ];

    if (!sections.contains(_active)) {
      _active = _SettingsSection.general;
    }

    return BlocBuilder<SettingsCubit, SettingsState>(
      builder: (context, state) {
        final cubit = context.read<SettingsCubit>();
        return Dialog(
          elevation: 0,
          backgroundColor: palette.bgCanvas,
          insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(RuyiRadius.lg),
            side: BorderSide(color: palette.borderHairline),
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: 720,
            height: 540,
            child: Row(
              children: [
                _SettingsSidebar(
                  palette: palette,
                  title: l10n.settingsTitle,
                  sections: sections,
                  active: _active,
                  updateCubit: updateCubit,
                  onSelect: (s) => setState(() => _active = s),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _SettingsHeader(
                        palette: palette,
                        title: _sectionTitle(context, _active),
                        onClose: () => Navigator.of(context).pop(),
                      ),
                      Divider(height: 1, color: palette.borderHairline),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
                          child: switch (_active) {
                            _SettingsSection.general => _GeneralPane(
                                palette: palette,
                                state: state,
                                cubit: cubit,
                                diagnosticsClient: widget.diagnosticsClient,
                              ),
                            _SettingsSection.appearance => _AppearancePane(
                                palette: palette,
                                state: state,
                                cubit: cubit,
                              ),
                            _SettingsSection.extensions =>
                              const ExtensionsSettingsPane(),
                            _SettingsSection.hooks => const HooksSettingsPane(),
                            _SettingsSection.schedules => SchedulesSettingsPane(
                                defaultWorkspaceRoot: defaultWorkspaceRoot,
                              ),
                            _SettingsSection.keys => wbBloc != null
                                ? BlocBuilder<WorkbenchBloc, WorkbenchState>(
                                    bloc: wbBloc,
                                    buildWhen: (p, n) =>
                                        p.providers != n.providers ||
                                        p.models != n.models,
                                    builder: (_, wbState) => _KeysPane(
                                      palette: palette,
                                      providers: wbState.providers,
                                      models: wbState.models,
                                      onConfigure: widget.onOpenProviderKeys!,
                                      onCatalogChanged: () => wbBloc.add(
                                        const WorkbenchCatalogRefreshRequested(),
                                      ),
                                    ),
                                  )
                                : _KeysPane(
                                    palette: palette,
                                    providers: widget.providers,
                                    onConfigure: widget.onOpenProviderKeys!,
                                  ),
                            _SettingsSection.updates => _UpdatesPane(
                                palette: palette,
                                cubit: updateCubit!,
                              ),
                          },
                        ),
                      ),
                      Divider(height: 1, color: palette.borderHairline),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            FilledButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: Text(l10n.done),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _sectionTitle(BuildContext context, _SettingsSection section) {
    final l10n = context.l10n;
    return switch (section) {
      _SettingsSection.general => tr(context, en: 'General', zh: '通用'),
      _SettingsSection.appearance => tr(context, en: 'Appearance', zh: '外观'),
      _SettingsSection.extensions => tr(context, en: 'Extensions', zh: '扩展'),
      _SettingsSection.hooks => tr(context, en: 'Hooks', zh: 'Hooks'),
      _SettingsSection.schedules => tr(context, en: 'Schedules', zh: '定时任务'),
      _SettingsSection.keys => l10n.providersSection,
      _SettingsSection.updates => l10n.updatesSection,
    };
  }
}

class _SettingsSidebar extends StatelessWidget {
  const _SettingsSidebar({
    required this.palette,
    required this.title,
    required this.sections,
    required this.active,
    required this.updateCubit,
    required this.onSelect,
  });

  final RuyiPalette palette;
  final String title;
  final List<_SettingsSection> sections;
  final _SettingsSection active;
  final UpdateCubit? updateCubit;
  final ValueChanged<_SettingsSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      width: 200,
      decoration: BoxDecoration(
        color: palette.bgSidebar,
        border: Border(right: BorderSide(color: palette.borderHairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: RuyiTextStyles.sectionHeader.copyWith(
                
                fontWeight: FontWeight.w600,
                color: palette.textMuted,
                letterSpacing: 0.2,
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                for (final section in sections)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: _NavItem(
                      palette: palette,
                      icon: switch (section) {
                        _SettingsSection.general => RuyiIcons.filters,
                        _SettingsSection.appearance => RuyiIcons.magic,
                        _SettingsSection.extensions => RuyiIcons.extension,
                        _SettingsSection.hooks => RuyiIcons.shell,
                        _SettingsSection.schedules => RuyiIcons.timer,
                        _SettingsSection.keys => RuyiIcons.plugin,
                        _SettingsSection.updates => RuyiIcons.update,
                      },
                      label: switch (section) {
                        _SettingsSection.general => tr(context, en: 'General', zh: '通用'),
                        _SettingsSection.appearance => tr(context, en: 'Appearance', zh: '外观'),
                        _SettingsSection.extensions => tr(context, en: 'Extensions', zh: '扩展'),
                        _SettingsSection.hooks => tr(context, en: 'Hooks', zh: 'Hooks'),
                        _SettingsSection.schedules => tr(context, en: 'Schedules', zh: '定时任务'),
                        _SettingsSection.keys => l10n.providersSection,
                        _SettingsSection.updates => l10n.updatesSection,
                      },
                      selected: section == active,
                      dotColor: section == _SettingsSection.updates && updateCubit != null
                          ? palette.accent
                          : null,
                      updateCubit:
                          section == _SettingsSection.updates ? updateCubit : null,
                      onTap: () => onSelect(section),
                    ),
                  ),
              ],
            ),
          ),
          if (updateCubit != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: BlocBuilder<UpdateCubit, UpdateState>(
                bloc: updateCubit,
                buildWhen: (p, n) => p.currentVersion != n.currentVersion,
                builder: (_, state) => Text(
                  '${l10n.appTitle} ${state.currentVersion.tag}',
                  style: RuyiTextStyles.caption.copyWith(
                    
                    fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                    color: palette.textMuted,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.palette,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.dotColor,
    this.updateCubit,
  });

  final RuyiPalette palette;
  final List<List<dynamic>> icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? dotColor;
  final UpdateCubit? updateCubit;

  Widget _buildRow(bool showDot) {
    return Material(
      color: selected ? palette.bgSubtle : Colors.transparent,
      borderRadius: BorderRadius.circular(RuyiRadius.md),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        hoverColor: palette.bgHover,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              HugeIcon(
                icon: icon,
                size: 16,
                color: selected ? palette.textPrimary : palette.textSecondary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.bodySmall.copyWith(
                    
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? palette.textPrimary : palette.textSecondary,
                  ),
                ),
              ),
              if (showDot && dotColor != null)
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (updateCubit == null) {
      return _buildRow(false);
    }
    return BlocBuilder<UpdateCubit, UpdateState>(
      bloc: updateCubit,
      buildWhen: (p, n) => p.hasUpdate != n.hasUpdate,
      builder: (_, state) => _buildRow(state.hasUpdate),
    );
  }
}

class _SettingsHeader extends RuyiDialogHeader {
  const _SettingsHeader({
    required super.palette,
    required super.title,
    required super.onClose,
  });
}

class _SettingsCard extends RuyiSettingsCard {
  const _SettingsCard({
    required super.palette,
    required super.children,
  });
}

class _SettingsRow extends RuyiSettingsRow {
  const _SettingsRow({
    required super.palette,
    required super.title,
    super.subtitle,
    required super.trailing,
  });
}

class _GeneralPane extends StatelessWidget {
  const _GeneralPane({
    required this.palette,
    required this.state,
    required this.cubit,
    this.diagnosticsClient,
  });

  final RuyiPalette palette;
  final SettingsState state;
  final SettingsCubit cubit;
  final RuyiApiClient? diagnosticsClient;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final langKey = state.localeCode ?? 'system';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsCard(
          palette: palette,
          children: [
            _SettingsRow(
              palette: palette,
              title: l10n.themeSection,
              trailing: _CompactSegments<ThemeMode>(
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
              title: l10n.languageSection,
              trailing: _CompactSegments<String>(
                palette: palette,
                value: langKey,
                items: [
                  ('system', null, l10n.languageSystem),
                  ('en', null, l10n.languageEnglish),
                  ('zh', null, l10n.languageChinese),
                ],
                onChanged: (v) => cubit.setLocaleCode(v == 'system' ? null : v),
              ),
            ),
            _SettingsRow(
              palette: palette,
              title: l10n.updateChannel,
              trailing: _CompactSegments<String>(
                palette: palette,
                value: state.updateChannel,
                items: [
                  ('stable', RuyiIcons.verified, tr(context, en: 'Stable', zh: '稳定版')),
                  ('preview', RuyiIcons.test, tr(context, en: 'Preview', zh: '预览版')),
                ],
                onChanged: cubit.setUpdateChannel,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _DataDiagnosticsCard(palette: palette, client: diagnosticsClient),
      ],
    );
  }
}

class _DataDiagnosticsCard extends StatefulWidget {
  const _DataDiagnosticsCard({required this.palette, this.client});

  final RuyiPalette palette;
  final RuyiApiClient? client;

  @override
  State<_DataDiagnosticsCard> createState() => _DataDiagnosticsCardState();
}

class _DataDiagnosticsCardState extends State<_DataDiagnosticsCard> {
  bool _busy = false;
  String? _status;
  bool _statusOk = true;
  String? _summary;
  String? _providerSummary;

  Future<void> _refreshStatus() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final injected = widget.client;
      if (injected == null && !sl.isRegistered<RuyiApiClientManager>()) {
        setState(() {
          _busy = false;
          _status = tr(context, en: 'Host is not configured', zh: '宿主未配置');
          _statusOk = false;
        });
        return;
      }
      final client = injected ?? sl<RuyiApiClientManager>().requireClient();
      final health = await client.health();
      Map<String, dynamic> blobs = const {};
      Map<String, dynamic> summary = const {};
      try {
        blobs = await client.requestJson('GET', '/blobs');
      } catch (e) {
        debugPrint('settings health: /blobs unavailable: $e');
      }
      try {
        summary = await client.requestJson('GET', '/sessions/summary');
      } catch (e) {
        debugPrint('settings health: /sessions/summary unavailable: $e');
      }
      Map<String, dynamic>? providerHealth;
      try {
        providerHealth = await client.providersHealth();
      } catch (e) {
        debugPrint('settings health: /providers/health unavailable: $e');
      }
      if (!mounted) return;
      final blobList = blobs['blobs'];
      final summaries = summary['summaries'];
      final sessionsCount = summaries is List ? summaries.length : 0;
      final blobCount = blobList is List ? blobList.length : 0;
      final kernelOk = health['kernelAvailable'] == true;
      final capsRaw = health['capabilities'];
      final capParts = <String>[];
      if (capsRaw is Map) {
        bool capOn(String key) {
          final entry = capsRaw[key];
          return entry is Map && entry['available'] == true;
        }

        capParts.addAll([
          '${capsRaw['platform'] ?? '?'}',
          'sandbox ${capOn('sandbox') ? 'on' : 'off'}',
          'pty ${capOn('pty') ? 'on' : 'off'}',
          'browser ${capOn('browser') ? 'on' : 'off'}',
          'computer-use ${capOn('computerUse') ? 'on' : 'off'}',
        ]);
      }
      final capSuffix = capParts.isEmpty ? '' : ' · ${capParts.join(' · ')}';
      final providerSummary = providerHealth == null
          ? null
          : _formatProviderHealthSummary(context, providerHealth);
      setState(() {
        _busy = false;
        _statusOk = true;
        _summary = tr(
          context,
          en: 'host ${health['version'] ?? '?'} · kernel ${kernelOk ? 'ok' : 'missing'} · $sessionsCount sessions · $blobCount blobs$capSuffix',
          zh: '宿主 ${health['version'] ?? '?'} · 内核 ${kernelOk ? '正常' : '缺失'} · $sessionsCount 个会话 · $blobCount 个对象$capSuffix',
        );
        _providerSummary = providerSummary;
        _status = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusOk = false;
        _status = e.toString();
      });
    }
  }

  Future<void> _gcBlobs() async {
    if (_busy || !sl.isRegistered<RuyiApiClientManager>()) return;
    final ok = await showRuyiConfirmDialog(
      context,
      title: context.l10n.clearUnusedBlobs,
      message: tr(
        context,
        en: 'Unreferenced blob files under ~/.ruyi/blobs will be deleted. Session events are not modified.',
        zh: '将删除 ~/.ruyi/blobs 下不再被任何事件引用的 Blob 文件，不会修改会话事件记录。',
      ),
      confirmLabel: context.l10n.clearUnusedBlobs,
      danger: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final res = await sl<RuyiApiClientManager>()
          .requireClient()
          .requestJson('POST', '/blobs/gc', body: <String, dynamic>{'dryRun': false});
      if (!mounted) return;
      final deleted = res['deleted'];
      final count = deleted is List ? deleted.length : 0;
      setState(() {
        _busy = false;
        _statusOk = true;
        _status = tr(
          context,
          en: 'Deleted $count unused blobs',
          zh: '已清理 $count 个未引用 Blob',
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusOk = false;
        _status = e.toString();
      });
    }
  }

  Future<void> _copyDiagnostics() async {
    final version = await MacosBridge.getAppVersion();
    String healthLine = '';
    if (sl.isRegistered<RuyiApiClientManager>()) {
      try {
        final health = await sl<RuyiApiClientManager>().requireClient().health();
        healthLine = 'health=$health';
      } catch (e) {
        healthLine = 'healthError=$e';
      }
    }
    final text = <String>[
      'Ruyi desktop diagnostics',
      'version=${version['version'] ?? '?'} (${version['build'] ?? '?'})',
      'settings=${SettingsLocalDataSourceDiagnostics.path}',
      healthLine,
      if (_providerSummary != null) 'providers=$_providerSummary',
      if (_summary != null) 'summary=$_summary',
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    RuyiToast.show(
      context,
      tr(context, en: 'Diagnostics copied (no secrets included)', zh: '已复制诊断信息（不含密钥）'),
      kind: RuyiToastKind.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final l10n = context.l10n;
    return _SettingsCard(
      palette: palette,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.dataManagement,
                style: RuyiTextStyles.body.copyWith(
                  
                  fontWeight: FontWeight.w500,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _summary ?? '~/.ruyi',
                style: RuyiTextStyles.caption.copyWith( color: palette.textMuted),
              ),
              if (_providerSummary != null) ...[
                const SizedBox(height: 4),
                Text(
                  _providerSummary!,
                  key: const ValueKey('provider-health-summary'),
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textMuted,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton(
                    onPressed: _busy ? null : _refreshStatus,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    ),
                    child: Text(
                      tr(context, en: 'Check', zh: '检查'),
                      style: RuyiTextStyles.label,
                    ),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : _gcBlobs,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    ),
                    child: Text(
                      l10n.clearUnusedBlobs,
                      style: RuyiTextStyles.label,
                    ),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : _copyDiagnostics,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    ),
                    child: Text(
                      tr(context, en: 'Copy diagnostics', zh: '复制诊断信息'),
                      style: RuyiTextStyles.label,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_status != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Text(
              _status!,
              style: RuyiTextStyles.caption.copyWith(
                
                color: _statusOk ? palette.success : palette.error,
              ),
            ),
          ),
      ],
    );
  }
}

class SettingsLocalDataSourceDiagnostics {
  static String get path => trPathDefault();
  static String trPathDefault() {
    final home = Platform.environment['HOME'] ?? '';
    final ruyiHome = Platform.environment['RUYI_HOME'];
    return (ruyiHome != null && ruyiHome.trim().isNotEmpty)
        ? '$ruyiHome/desktop_settings.json'
        : '$home/.ruyi/desktop_settings.json';
  }
}

String _formatProviderHealthSummary(
  BuildContext context,
  Map<String, dynamic> raw,
) {
  final routing = raw['routing'];
  final healthRaw = raw['health'];
  final entries = healthRaw is List
      ? healthRaw.whereType<Map>().toList(growable: false)
      : const <Map>[];
  final routingParts = <String>[];
  if (routing is Map) {
    final retries = routing['maxRetries'] ?? 0;
    final threshold = routing['circuitThreshold'] ?? 0;
    final cooldown = routing['circuitCooldownSec'] ?? 0;
    final fallbacks = routing['fallbacks'];
    routingParts.add('retries $retries');
    routingParts.add('circuit $threshold/${cooldown}s');
    if (fallbacks is Map && fallbacks.isNotEmpty) {
      routingParts.add('fallbacks ${fallbacks.length}');
    }
  }
  final degraded = entries.where((e) => '${e['state'] ?? ''}' != 'closed').toList();
  final detail = <String>[];
  final shown = degraded.isNotEmpty ? degraded : entries;
  for (final entry in shown.take(3)) {
    final ref = '${entry['modelRef'] ?? '?'}';
    final state = '${entry['state'] ?? '?'}';
    final failures = entry['totalFailures'] ?? 0;
    final successes = entry['totalSuccesses'] ?? 0;
    final code = '${entry['lastErrorCode'] ?? ''}'.trim();
    detail.add(
      '$ref $state ($failures failed / $successes ok${code.isEmpty ? '' : ', $code'})',
    );
  }
  if (shown.length > 3) detail.add('+${shown.length - 3} more');
  final healthPart = entries.isEmpty
      ? tr(context, en: 'no failures recorded', zh: '暂无失败记录')
      : degraded.isEmpty
          ? tr(
              context,
              en: 'all ${entries.length} tracked healthy',
              zh: '已追踪 ${entries.length} 个模型均正常',
            )
          : tr(
              context,
              en: '${degraded.length}/${entries.length} degraded',
              zh: '${degraded.length}/${entries.length} 个模型异常',
            );
  final labels = <String>[
    tr(context, en: 'providers', zh: '模型路由'),
    healthPart,
    if (detail.isNotEmpty) detail.join('; '),
    if (routingParts.isNotEmpty) routingParts.join(' · '),
  ];
  return labels.join(' · ');
}

class _CompactSegments<T> extends RuyiCompactSegments<T> {
  const _CompactSegments({
    required super.palette,
    required super.value,
    required super.items,
    required super.onChanged,
  });
}

class _KeysPane extends StatelessWidget {
  const _KeysPane({
    required this.palette,
    required this.providers,
    this.models = const [],
    required this.onConfigure,
    this.onCatalogChanged,
  });

  final RuyiPalette palette;
  final List<ProviderEntity> providers;
  final List<ModelEntity> models;
  final VoidCallback onConfigure;
  final VoidCallback? onCatalogChanged;

  ProviderEntity? _find(String id) {
    for (final p in providers) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> _openCustomDialog(
    BuildContext context, {
    ProviderEntity? existing,
  }) async {
    final existingModels = existing == null
        ? const <ModelEntity>[]
        : models
            .where((m) => m.providerId == existing.id)
            .toList(growable: false);
    final changed = await CustomProviderDialog.show(
      context,
      existing: existing,
      existingModels: existingModels,
    );
    if (changed == true) {
      onCatalogChanged?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final deepseek = _find('deepseek');
    final magpie = _find('magpie');
    final extraProviders = providers
        .where((p) => p.id != 'deepseek' && p.id != 'magpie')
        .toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsCard(
          palette: palette,
          children: [
            _ProviderSummaryRow(
              palette: palette,
              icon: RuyiIcons.sparkles,
              color: palette.accent,
              title: l10n.providerDeepSeekTitle,
              subtitle: deepseek?.baseUrl.isNotEmpty == true
                  ? deepseek!.baseUrl
                  : 'https://api.deepseek.com',
              statusText: deepseek?.configured == true
                  ? '${l10n.providerStatusConfigured} · ${l10n.providerModelsCount(deepseek!.modelCount)}'
                  : l10n.providerStatusUnconfigured,
              ok: deepseek?.configured == true,
            ),
            _ProviderSummaryRow(
              palette: palette,
              icon: RuyiIcons.plugin,
              color: palette.success,
              title: l10n.providerMagpieTitle,
              subtitle: magpie?.baseUrl.isNotEmpty == true
                  ? magpie!.baseUrl
                  : 'http://127.0.0.1:3425/v1',
              statusText: (magpie?.modelCount ?? 0) > 0
                  ? '${l10n.providerStatusLocalOptional} · ${l10n.providerModelsCount(magpie!.modelCount)}'
                  : l10n.providerStatusLocalOptional,
              ok: (magpie?.modelCount ?? 0) > 0,
            ),
            for (final p in extraProviders)
              _ProviderSummaryRow(
                palette: palette,
                icon: RuyiIcons.plugin,
                color: p.isCustom ? palette.accent : palette.textSecondary,
                title: p.name.isNotEmpty ? p.name : p.id,
                subtitle: p.baseUrl,
                statusText: p.configured
                    ? '${l10n.providerStatusConfigured} · ${l10n.providerModelsCount(p.modelCount)}'
                    : l10n.providerStatusUnconfigured,
                ok: p.configured,
                onEdit: p.isCustom
                    ? () => _openCustomDialog(context, existing: p)
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton.icon(
              onPressed: () => _openCustomDialog(context),
              icon: HugeIcon(
                icon: RuyiIcons.add,
                size: 15,
                color: palette.textPrimary,
              ),
              label: Text(
                tr(context, en: 'Add provider', zh: '添加供应商'),
                style: RuyiTextStyles.label,
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: onConfigure,
              icon: HugeIcon(
                icon: RuyiIcons.apiKey,
                size: 15,
                color: Theme.of(context).colorScheme.onPrimary,
              ),
              label: Text(
                l10n.configureKey,
                style: RuyiTextStyles.label,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ProviderSummaryRow extends StatelessWidget {
  const _ProviderSummaryRow({
    required this.palette,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.statusText,
    required this.ok,
    this.onEdit,
  });

  final RuyiPalette palette;
  final List<List<dynamic>> icon;
  final Color color;
  final String title;
  final String subtitle;
  final String statusText;
  final bool ok;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final badgeColor = ok ? palette.success : palette.textMuted;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(RuyiRadius.md),
            ),
            child: Center(
              child: HugeIcon(icon: icon, size: 15, color: color),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: RuyiTextStyles.body.copyWith(
                    
                    fontWeight: FontWeight.w500,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: RuyiTextStyles.caption.copyWith(
                    
                    fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                    color: palette.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: badgeColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                statusText,
                style: RuyiTextStyles.caption.copyWith(
                  
                  color: ok ? palette.success : palette.textSecondary,
                ),
              ),
            ],
          ),
          if (onEdit != null) ...[
            const SizedBox(width: 6),
            IconButton(
              onPressed: onEdit,
              tooltip: tr(context, en: 'Edit provider', zh: '编辑供应商'),
              icon: HugeIcon(
                icon: RuyiIcons.edit,
                size: 14,
                color: palette.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _UpdatesPane extends StatelessWidget {
  const _UpdatesPane({
    required this.palette,
    required this.cubit,
  });

  final RuyiPalette palette;
  final UpdateCubit cubit;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return BlocBuilder<UpdateCubit, UpdateState>(
      bloc: cubit,
      builder: (context, state) {
        final versionText = state.currentVersion.tag;
        final percent = (state.downloadProgress * 100).round().clamp(0, 100);
        return _SettingsCard(
          palette: palette,
          children: [
            _SettingsRow(
              palette: palette,
              title: l10n.updatesSection,
              subtitle: l10n.currentVersionLabel(versionText),
              trailing: (state.status == UpdateStatus.idle ||
                      state.status == UpdateStatus.upToDate ||
                      state.status == UpdateStatus.error)
                  ? OutlinedButton.icon(
                      onPressed: () => cubit.checkForUpdates(
                        includePrerelease:
                            context.read<SettingsCubit>().state.updateChannel == 'preview',
                      ),
                      icon: HugeIcon(
                        icon: RuyiIcons.refresh,
                        size: 14,
                        color: palette.textSecondary,
                      ),
                      label: Text(
                        state.status == UpdateStatus.error
                            ? l10n.retryCheck
                            : l10n.checkForUpdates,
                        style: RuyiTextStyles.label,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            if (state.status != UpdateStatus.idle)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (state.status == UpdateStatus.checking)
                      Row(
                        children: [
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            l10n.checkingForUpdates,
                            style: RuyiTextStyles.label.copyWith(
                              
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      )
                    else if (state.status == UpdateStatus.upToDate)
                      Row(
                        children: [
                          HugeIcon(
                            icon: RuyiIcons.statusSuccess,
                            size: 15,
                            color: palette.success,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            l10n.upToDate,
                            style: RuyiTextStyles.label.copyWith(
                              
                              color: palette.success,
                            ),
                          ),
                        ],
                      )
                    else if (state.status == UpdateStatus.available &&
                        state.availableUpdate != null) ...[
                      Text(
                        l10n.updateAvailable(
                          state.availableUpdate!.latestVersion.tag,
                        ),
                        style: RuyiTextStyles.bodySmall.copyWith(
                          
                          fontWeight: FontWeight.w600,
                          color: palette.accent,
                        ),
                      ),
                      if (state.availableUpdate!.releaseNotes.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 120),
                          child: SingleChildScrollView(
                            child: Text(
                              state.availableUpdate!.releaseNotes,
                              style: RuyiTextStyles.caption.copyWith(
                                
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          FilledButton.icon(
                            onPressed: state.availableUpdate!.hasDmgAsset
                                ? cubit.downloadUpdate
                                : cubit.openReleasePage,
                            icon: HugeIcon(
                              icon: RuyiIcons.download,
                              size: 15,
                              color: Theme.of(context).colorScheme.onPrimary,
                            ),
                            label: Text(
                              state.availableUpdate!.hasDmgAsset
                                  ? l10n.downloadAndUpdate
                                  : l10n.openReleasePage,
                              style: RuyiTextStyles.label,
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (state.availableUpdate!.hasDmgAsset)
                            TextButton(
                              onPressed: cubit.openReleasePage,
                              child: Text(
                                l10n.openReleasePage,
                                style: RuyiTextStyles.label,
                              ),
                            ),
                        ],
                      ),
                    ] else if (state.status == UpdateStatus.downloading) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(RuyiRadius.pill),
                        child: LinearProgressIndicator(
                          minHeight: 5,
                          value: state.downloadProgress > 0
                              ? state.downloadProgress
                              : null,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        l10n.downloadingUpdate(percent),
                        style: RuyiTextStyles.label.copyWith(
                          
                          color: palette.textSecondary,
                        ),
                      ),
                    ] else if (state.status == UpdateStatus.verifying) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(RuyiRadius.pill),
                        child: const LinearProgressIndicator(minHeight: 5),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        l10n.verifyingUpdate,
                        style: RuyiTextStyles.label.copyWith(
                          
                          color: palette.textSecondary,
                        ),
                      ),
                    ] else if (state.status == UpdateStatus.readyToInstall)
                      Row(
                        children: [
                          FilledButton.icon(
                            onPressed: cubit.installDownloadedUpdate,
                            icon: HugeIcon(
                              icon: RuyiIcons.reset,
                              size: 15,
                              color: Theme.of(context).colorScheme.onPrimary,
                            ),
                            label: Text(
                              l10n.restartAndInstall,
                              style: RuyiTextStyles.label,
                            ),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: cubit.openReleasePage,
                            child: Text(
                              l10n.openReleasePage,
                              style: RuyiTextStyles.label,
                            ),
                          ),
                        ],
                      )
                    else if (state.status == UpdateStatus.installing)
                      Row(
                        children: [
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            l10n.installingUpdate,
                            style: RuyiTextStyles.label.copyWith(
                              
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      )
                    else if (state.status == UpdateStatus.error &&
                        state.errorMessage != null) ...[
                      Text(
                        l10n.updateFailed(state.errorMessage!),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.caption.copyWith(
                          
                          color: palette.error,
                        ),
                      ),
                      const SizedBox(height: 4),
                      TextButton(
                        onPressed: cubit.openReleasePage,
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 28),
                        ),
                        child: Text(
                          l10n.openReleasePage,
                          style: RuyiTextStyles.label,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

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
          : tr(context, en: 'Use #RRGGBB format', zh: '请输入 #RRGGBB 格式');
    });
  }

  Future<void> _exportJson() async {
    final payload = widget.state.themeConfig.toPrettyJson();
    await Clipboard.setData(ClipboardData(text: payload));
    if (!mounted) return;
    RuyiToast.show(
      context,
      tr(context, en: 'Theme JSON copied to clipboard', zh: '已复制主题 JSON 到剪贴板'),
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
        tr(context, en: 'Theme imported', zh: '主题已导入'),
        kind: RuyiToastKind.success,
      );
    } on FormatException catch (e) {
      if (!mounted) return;
      RuyiToast.show(
        context,
        tr(context, en: 'Invalid JSON: ${e.message}', zh: 'JSON 无效：${e.message}'),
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
        _ThemePreviewCard(palette: palette, config: config),
        const SizedBox(height: RuyiSpace.lg),
        _SettingsCard(
          palette: palette,
          children: [
            _SettingsRow(
              palette: palette,
              title: l10n.themeSection,
              trailing: _CompactSegments<ThemeMode>(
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
              title: tr(context, en: 'Contrast', zh: '对比度'),
              subtitle: tr(
                context,
                en: 'Stronger borders and higher text contrast',
                zh: '更清晰的边框与更高的文字对比度',
              ),
              trailing: _CompactSegments<RuyiContrast>(
                palette: palette,
                value: config.contrast,
                items: [
                  (RuyiContrast.standard, null, tr(context, en: 'Standard', zh: '标准')),
                  (RuyiContrast.high, null, tr(context, en: 'High', zh: '高对比')),
                ],
                onChanged: cubit.setContrast,
              ),
            ),
            _SettingsRow(
              palette: palette,
              title: tr(context, en: 'Reduce motion', zh: '减少动态效果'),
              subtitle: tr(
                context,
                en: 'Disable non-essential animations and page transitions',
                zh: '禁用非必要的动画与页面切换过渡',
              ),
              trailing: Switch(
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
                    tr(context, en: 'Accent color', zh: '强调色'),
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
                            labelText: tr(context, en: 'Custom hex', zh: '自定义色值'),
                            hintText: '#2B5B60',
                            errorText: _hexError,
                          ),
                        ),
                      ),
                      const SizedBox(width: RuyiSpace.sm),
                      OutlinedButton(
                        onPressed: _applyCustomHex,
                        child: Text(tr(context, en: 'Apply', zh: '应用')),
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
              title: tr(context, en: 'UI font', zh: '界面字体'),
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
                        f.isEmpty ? tr(context, en: 'System default', zh: '系统默认') : f,
                      ),
                    ),
                ],
                onChanged: (v) => cubit.setUiFontFamily(v),
              ),
            ),
            _SettingsRow(
              palette: palette,
              title: tr(context, en: 'Code font', zh: '代码字体'),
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
              title: tr(context, en: 'Code font size', zh: '代码字号'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: tr(context, en: 'Decrease', zh: '减小'),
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
                    tooltip: tr(context, en: 'Increase', zh: '增大'),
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
              child: Text(tr(context, en: 'Import JSON', zh: '导入 JSON')),
            ),
            OutlinedButton(
              onPressed: _exportJson,
              child: Text(tr(context, en: 'Export JSON', zh: '导出 JSON')),
            ),
            TextButton(
              onPressed: cubit.resetAppearance,
              child: Text(tr(context, en: 'Reset defaults', zh: '恢复默认')),
            ),
          ],
        ),
      ],
    );
  }
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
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
    required this.config,
  });

  final RuyiPalette palette;
  final RuyiThemeConfig config;

  @override
  Widget build(BuildContext context) {
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    return Container(
      height: 108,
      decoration: BoxDecoration(
        color: palette.bgCanvas,
        borderRadius: BorderRadius.circular(RuyiRadius.lg),
        border: Border.all(color: palette.borderHairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Container(
            width: 88,
            color: palette.bgSidebar,
            padding: const EdgeInsets.all(RuyiSpace.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 8,
                  width: 48,
                  decoration: BoxDecoration(
                    color: palette.accent,
                    borderRadius: BorderRadius.circular(RuyiRadius.pill),
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  height: 6,
                  width: 64,
                  decoration: BoxDecoration(
                    color: palette.borderStrong,
                    borderRadius: BorderRadius.circular(RuyiRadius.pill),
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  height: 6,
                  width: 42,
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
              padding: const EdgeInsets.all(RuyiSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr(context, en: 'Live preview', zh: '实时预览'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.caption.copyWith(
                            fontWeight: FontWeight.w600,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: palette.accent,
                          borderRadius: BorderRadius.circular(RuyiRadius.sm),
                        ),
                        child: Text(
                          tr(context, en: 'Primary', zh: '主按钮'),
                          style: RuyiTextStyles.micro.copyWith(
                            color: onPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: palette.bgCode,
                      borderRadius: BorderRadius.circular(RuyiRadius.sm),
                      border: Border.all(color: palette.borderHairline),
                    ),
                    child: Text(
                      'const theme = "${config.codeFontFamily}";',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.monoStyle.copyWith(
                        color: palette.textPrimary,
                      ),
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
        tr(context, en: 'Import theme JSON', zh: '导入主题 JSON'),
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
          child: Text(tr(context, en: 'Import', zh: '导入')),
        ),
      ],
    );
  }
}
