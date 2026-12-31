import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../workbench/domain/entities/workbench_entities.dart';
import '../cubit/auth_cubit.dart';
import '../cubit/auth_state.dart';

/// Result returned by probing and reloading Magpie models via the host API.
typedef MagpieSyncResult = ({int? count, String? error});

/// Focused model provider configuration dialog supporting DeepSeek Official and Magpie.
class ProviderAuthDialog extends StatefulWidget {
  const ProviderAuthDialog({
    super.key,
    required this.providers,
    required this.onSaved,
    this.onSyncMagpie,
  });

  final List<ProviderEntity> providers;
  final VoidCallback onSaved;
  final Future<MagpieSyncResult> Function(Map<String, String> draftEntries)? onSyncMagpie;

  static const List<String> supportedProviderIds = ['deepseek', 'anthropic', 'magpie'];

  @override
  State<ProviderAuthDialog> createState() => _ProviderAuthDialogState();
}

class _ProviderAuthDialogState extends State<ProviderAuthDialog> {
  final Map<String, TextEditingController> _controllers = {
    'deepseek': TextEditingController(),
    'anthropic': TextEditingController(),
    'magpie': TextEditingController(),
  };
  final Set<String> _revealed = <String>{};
  Map<String, String> _preservedEntries = const {};
  bool _initialized = false;
  bool _loadedCleanly = false;
  bool _syncing = false;
  String? _syncMessage;
  bool _syncOk = false;
  int? _liveMagpieCount;
  final Set<String> _testing = <String>{};
  final Map<String, ({bool ok, String text})> _testResults = <String, ({bool ok, String text})>{};

  void _syncControllers(Map<String, String> entries, {required bool loadedCleanly}) {
    if (_initialized) return;
    _initialized = true;
    _loadedCleanly = loadedCleanly;
    final preserved = <String, String>{};
    for (final entry in entries.entries) {
      if (ProviderAuthDialog.supportedProviderIds.contains(entry.key)) {
        _controllers[entry.key]!.text = entry.value;
      } else {
        preserved[entry.key] = entry.value;
      }
    }
    _preservedEntries = preserved;
  }

  ProviderEntity? _providerFor(String id) {
    for (final p in widget.providers) {
      if (p.id == id) return p;
    }
    return null;
  }

  Map<String, String> _buildNextEntries() {
    final next = Map<String, String>.from(_preservedEntries);
    for (final id in ProviderAuthDialog.supportedProviderIds) {
      final v = _controllers[id]!.text.trim();
      if (v.isNotEmpty) next[id] = v;
    }
    return next;
  }

  Future<void> _handleSyncMagpie() async {
    final cb = widget.onSyncMagpie;
    if (cb == null || _syncing) return;
    setState(() {
      _syncing = true;
      _syncMessage = null;
    });
    final l10n = context.l10n;
    try {
      final res = await cb(_buildNextEntries());
      if (!mounted) return;
      setState(() {
        _syncing = false;
        final count = res.count;
        final err = res.error?.trim();
        if (err != null && err.isNotEmpty) {
          _syncOk = false;
          _syncMessage = err;
        } else if (count != null && count > 0) {
          _syncOk = true;
          _liveMagpieCount = count;
          _syncMessage = l10n.syncModelsDone(count);
        } else {
          _syncOk = false;
          _liveMagpieCount = 0;
          _syncMessage = l10n.syncModelsEmpty;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _syncing = false;
        _syncOk = false;
        _syncMessage = e.toString().replaceFirst(RegExp(r'^(Exception|StateError):\s*'), '');
      });
    }
  }

  Future<void> _handleTestConnection(String providerId) async {
    if (_testing.contains(providerId)) return;
    setState(() {
      _testing.add(providerId);
      _testResults.remove(providerId);
    });
    try {
      if (!sl.isRegistered<RuyiApiClientManager>()) {
        throw StateError(tr(context, en: 'Host client is not configured', zh: '宿主客户端未配置'));
      }
      final apiKey = _controllers[providerId]!.text.trim();
      final provider = _providerFor(providerId);
      final body = <String, dynamic>{
        'provider': providerId,
        if (apiKey.isNotEmpty) 'apiKey': apiKey,
        if (provider != null && provider.baseUrl.isNotEmpty) 'baseUrl': provider.baseUrl,
        if (provider != null && provider.protocol.isNotEmpty) 'protocol': provider.protocol,
      };
      final res = await sl<RuyiApiClientManager>()
          .requireClient()
          .requestJson('POST', '/providers/test', body: body);
      if (!mounted) return;
      final ok = res['ok'] == true;
      final latency = (res['latencyMs'] as num?)?.toInt();
      final msg = (res['message'] as String?) ?? '';
      setState(() {
        _testing.remove(providerId);
        _testResults[providerId] = (
          ok: ok,
          text: ok
              ? [if (msg.isNotEmpty) msg, if (latency != null) '${latency}ms'].join(' · ')
              : msg,
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing.remove(providerId);
        _testResults[providerId] = (
          ok: false,
          text: e.toString().replaceFirst(RegExp(r'^(Exception|StateError):\s*'), ''),
        );
      });
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;

    return BlocConsumer<AuthCubit, AuthState>(
      listener: (context, state) {
        if (state.status == AuthStatus.saved) {
          widget.onSaved();
          Navigator.of(context).pop();
        }
      },
      builder: (context, state) {
        if (state.status == AuthStatus.loaded || state.status == AuthStatus.saved) {
          _syncControllers(state.entries, loadedCleanly: true);
        } else if (state.status == AuthStatus.failure) {
          _syncControllers(state.entries, loadedCleanly: false);
        }

        final deepseek = _providerFor('deepseek');
        final anthropic = _providerFor('anthropic');
        final magpie = _providerFor('magpie');
        final magpieModelCount = _liveMagpieCount ?? magpie?.modelCount ?? 0;

        return Dialog(
          elevation: 0,
          backgroundColor: palette.bgCanvas,
          insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(RuyiRadius.lg),
            side: BorderSide(color: palette.borderHairline),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 16, 12, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.providersSection,
                              style: RuyiTextStyles.section.copyWith(
                                
                                fontWeight: FontWeight.w600,
                                color: palette.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              l10n.providersDialogSubtitle,
                              style: RuyiTextStyles.label.copyWith(
                                
                                color: palette.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.cancel,
                        onPressed: () => Navigator.of(context).pop(),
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
                ),
                Divider(height: 1, color: palette.borderHairline),

                // Content
                if (!_initialized)
                  const SizedBox(
                    height: 180,
                    child: Center(child: CircularProgressIndicator()),
                  )
                else
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (state.errorMessage != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: _NoticeBanner(
                                color: palette.error,
                                bgColor: palette.error.withValues(alpha: 0.08),
                                icon: RuyiIcons.error,
                                text: state.errorMessage!,
                              ),
                            ),
                          if (widget.providers.isEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: _NoticeBanner(
                                color: palette.warning,
                                bgColor: palette.warningBg,
                                icon: RuyiIcons.offline,
                                text: l10n.hostOfflineKeysNotice,
                              ),
                            ),

                          // DeepSeek card
                          _ProviderCard(
                            palette: palette,
                            icon: RuyiIcons.sparkles,
                            accentColor: palette.accent,
                            title: l10n.providerDeepSeekTitle,
                            endpoint: deepseek?.baseUrl.isNotEmpty == true
                                ? deepseek!.baseUrl
                                : 'https://api.deepseek.com',
                            description: l10n.providerDeepSeekDesc,
                            modelCount: deepseek?.modelCount ?? 3,
                            statusLabel: _statusLabel(
                              context,
                              provider: deepseek,
                              hasDraftKey: _controllers['deepseek']!.text.trim().isNotEmpty,
                              isLocalOptional: false,
                            ),
                            statusColor: (deepseek?.configured == true ||
                                    _controllers['deepseek']!.text.trim().isNotEmpty)
                                ? palette.success
                                : palette.warning,
                            keyLabel: l10n.apiKeyLabel,
                            keyHint: deepseek?.configured == true && deepseek?.authSource == 'env'
                                ? l10n.keyConfiguredEnv
                                : 'sk-...',
                            controller: _controllers['deepseek']!,
                            revealed: _revealed.contains('deepseek'),
                            onToggleReveal: () => setState(() {
                              if (!_revealed.remove('deepseek')) _revealed.add('deepseek');
                            }),
                            onChanged: () => setState(() {}),
                            onTestConnection: () => _handleTestConnection('deepseek'),
                            testingConnection: _testing.contains('deepseek'),
                            testResult: _testResults['deepseek'],
                          ),
                          const SizedBox(height: 14),

                          // Anthropic card
                          _ProviderCard(
                            palette: palette,
                            icon: RuyiIcons.sparkles,
                            accentColor: palette.accent,
                            title: anthropic?.name.isNotEmpty == true
                                ? anthropic!.name
                                : 'Anthropic',
                            endpoint: anthropic?.baseUrl.isNotEmpty == true
                                ? anthropic!.baseUrl
                                : 'https://api.anthropic.com',
                            description: tr(
                              context,
                              en: 'Official Anthropic Messages API (Claude models).',
                              zh: 'Anthropic 官方 Messages API（Claude 系列模型）。',
                            ),
                            modelCount: anthropic?.modelCount ?? 2,
                            statusLabel: _statusLabel(
                              context,
                              provider: anthropic,
                              hasDraftKey: _controllers['anthropic']!.text.trim().isNotEmpty,
                              isLocalOptional: false,
                            ),
                            statusColor: (anthropic?.configured == true ||
                                    _controllers['anthropic']!.text.trim().isNotEmpty)
                                ? palette.success
                                : palette.warning,
                            keyLabel: l10n.apiKeyLabel,
                            keyHint: anthropic?.configured == true && anthropic?.authSource == 'env'
                                ? l10n.keyConfiguredEnv
                                : 'sk-ant-...',
                            controller: _controllers['anthropic']!,
                            revealed: _revealed.contains('anthropic'),
                            onToggleReveal: () => setState(() {
                              if (!_revealed.remove('anthropic')) _revealed.add('anthropic');
                            }),
                            onChanged: () => setState(() {}),
                            onTestConnection: () => _handleTestConnection('anthropic'),
                            testingConnection: _testing.contains('anthropic'),
                            testResult: _testResults['anthropic'],
                          ),
                          const SizedBox(height: 14),

                          // Magpie card
                          _ProviderCard(
                            palette: palette,
                            icon: RuyiIcons.plugin,
                            accentColor: palette.success,
                            title: l10n.providerMagpieTitle,
                            endpoint: magpie?.baseUrl.isNotEmpty == true
                                ? magpie!.baseUrl
                                : 'http://127.0.0.1:3425/v1',
                            description: l10n.providerMagpieDesc,
                            modelCount: magpieModelCount,
                            statusLabel: _statusLabel(
                              context,
                              provider: magpie,
                              hasDraftKey: _controllers['magpie']!.text.trim().isNotEmpty,
                              isLocalOptional: true,
                            ),
                            statusColor: magpieModelCount > 0
                                ? palette.success
                                : palette.textSecondary,
                            keyLabel: l10n.magpieKeyOptionalLabel,
                            keyHint: l10n.magpieKeyOptionalHint,
                            controller: _controllers['magpie']!,
                            revealed: _revealed.contains('magpie'),
                            onToggleReveal: () => setState(() {
                              if (!_revealed.remove('magpie')) _revealed.add('magpie');
                            }),
                            onChanged: () => setState(() {}),
                            onTestConnection: () => _handleTestConnection('magpie'),
                            testingConnection: _testing.contains('magpie'),
                            testResult: _testResults['magpie'],
                            footer: widget.onSyncMagpie == null
                                ? null
                                : Row(
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: _syncing ? null : _handleSyncMagpie,
                                        icon: _syncing
                                            ? const SizedBox(
                                                width: 13,
                                                height: 13,
                                                child: CircularProgressIndicator(strokeWidth: 1.8),
                                              )
                                            : HugeIcon(
                                                icon: RuyiIcons.refresh,
                                                size: 14,
                                                color: palette.textSecondary,
                                              ),
                                        label: Text(
                                          _syncing ? l10n.syncingModels : l10n.syncModels,
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                        style: OutlinedButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 6,
                                          ),
                                        ),
                                      ),
                                      if (_syncMessage != null) ...[
                                        const SizedBox(width: 10),
                                        HugeIcon(
                                          icon: _syncOk
                                              ? RuyiIcons.statusSuccess
                                              : RuyiIcons.info,
                                          size: 14,
                                          color: _syncOk ? palette.success : palette.warning,
                                        ),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Text(
                                            _syncMessage!,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: RuyiTextStyles.caption.copyWith(
                                              
                                              color: _syncOk ? palette.success : palette.warning,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),

                Divider(height: 1, color: palette.borderHairline),
                // Footer
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(l10n.cancel),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: state.status == AuthStatus.saving ||
                                !_initialized ||
                                !_loadedCleanly
                            ? null
                            : () => context.read<AuthCubit>().saveAndReload(_buildNextEntries()),
                        child: Text(
                          state.status == AuthStatus.saving ? l10n.saving : l10n.saveAndReload,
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

  String _statusLabel(
    BuildContext context, {
    required ProviderEntity? provider,
    required bool hasDraftKey,
    required bool isLocalOptional,
  }) {
    final l10n = context.l10n;
    if (provider != null && provider.configured) {
      if (provider.authSource == 'env') return l10n.providerStatusEnv;
      if (provider.authSource == 'auth-file') return l10n.providerStatusAuthFile;
      if (provider.authSource == 'optional') return l10n.providerStatusLocalOptional;
      return l10n.providerStatusConfigured;
    }
    if (hasDraftKey) return l10n.providerStatusAuthFile;
    if (isLocalOptional) return l10n.providerStatusLocalOptional;
    return l10n.providerStatusUnconfigured;
  }
}

class _ProviderCard extends StatelessWidget {
  const _ProviderCard({
    required this.palette,
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.endpoint,
    required this.description,
    required this.modelCount,
    required this.statusLabel,
    required this.statusColor,
    required this.keyLabel,
    required this.keyHint,
    required this.controller,
    required this.revealed,
    required this.onToggleReveal,
    required this.onChanged,
    this.footer,
    this.onTestConnection,
    this.testingConnection = false,
    this.testResult,
  });

  final RuyiPalette palette;
  final List<List<dynamic>> icon;
  final Color accentColor;
  final String title;
  final String endpoint;
  final String description;
  final int modelCount;
  final String statusLabel;
  final Color statusColor;
  final String keyLabel;
  final String keyHint;
  final TextEditingController controller;
  final bool revealed;
  final VoidCallback onToggleReveal;
  final VoidCallback onChanged;
  final Widget? footer;
  final VoidCallback? onTestConnection;
  final bool testingConnection;
  final ({bool ok, String text})? testResult;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.bgSidebar,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        border: Border.all(color: palette.borderHairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(RuyiRadius.md),
                ),
                child: Center(
                  child: HugeIcon(icon: icon, size: 16, color: accentColor),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          title,
                          style: RuyiTextStyles.body.copyWith(
                            
                            fontWeight: FontWeight.w600,
                            color: palette.textPrimary,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: palette.bgCanvas,
                            borderRadius: BorderRadius.circular(RuyiRadius.sm),
                            border: Border.all(color: palette.borderHairline),
                          ),
                          child: Text(
                            l10n.providerModelsCount(modelCount),
                            style: RuyiTextStyles.micro.copyWith(
                              
                              fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                              fontFeatures: const [FontFeature.tabularFigures()],
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      endpoint,
                      style: RuyiTextStyles.caption.copyWith(
                        
                        fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                        color: palette.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(RuyiRadius.pill),
                  border: Border.all(color: statusColor.withValues(alpha: 0.25)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      statusLabel,
                      style: RuyiTextStyles.caption.copyWith(
                        
                        fontWeight: FontWeight.w500,
                        color: statusColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            description,
            style: RuyiTextStyles.caption.copyWith( color: palette.textSecondary),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: controller,
            obscureText: !revealed,
            textInputAction: TextInputAction.done,
            onChanged: (_) => onChanged(),
            style: const TextStyle(fontSize: 12.5, fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback),
            decoration: InputDecoration(
              labelText: keyLabel,
              hintText: keyHint,
              filled: true,
              fillColor: palette.bgCanvas,
              isDense: true,
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (controller.text.isNotEmpty)
                    IconButton(
                      tooltip: l10n.clearAction,
                      icon: HugeIcon(
                        icon: RuyiIcons.close,
                        size: 14,
                        color: palette.textMuted,
                      ),
                      onPressed: () {
                        controller.clear();
                        onChanged();
                      },
                    ),
                  IconButton(
                    tooltip: revealed ? l10n.hideKey : l10n.showKey,
                    icon: HugeIcon(
                      icon: revealed
                          ? RuyiIcons.hidden
                          : RuyiIcons.visible,
                      size: 16,
                      color: palette.textSecondary,
                    ),
                    onPressed: onToggleReveal,
                  ),
                ],
              ),
            ),
          ),
          if (onTestConnection != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: testingConnection ? null : onTestConnection,
                  icon: testingConnection
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.6),
                        )
                      : HugeIcon(
                          icon: RuyiIcons.connected,
                          size: 14,
                          color: palette.textSecondary,
                        ),
                  label: Text(
                    tr(context, en: 'Test connection', zh: '测试连接'),
                    style: const TextStyle(fontSize: 12),
                  ),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  ),
                ),
                if (testResult != null) ...[
                  const SizedBox(width: 8),
                  HugeIcon(
                    icon: testResult!.ok
                        ? RuyiIcons.statusSuccess
                        : RuyiIcons.error,
                    size: 14,
                    color: testResult!.ok ? palette.success : palette.error,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      testResult!.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.caption.copyWith(
                        
                        color: testResult!.ok ? palette.success : palette.error,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
          if (footer != null) ...[
            const SizedBox(height: 10),
            footer!,
          ],
        ],
      ),
    );
  }
}

class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({
    required this.color,
    required this.bgColor,
    required this.icon,
    required this.text,
  });

  final Color color;
  final Color bgColor;
  final List<List<dynamic>> icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          HugeIcon(icon: icon, size: 15, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: RuyiTextStyles.label.copyWith( color: color),
            ),
          ),
        ],
      ),
    );
  }
}
