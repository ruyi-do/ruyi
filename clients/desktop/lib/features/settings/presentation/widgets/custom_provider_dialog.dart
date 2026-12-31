import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../workbench/domain/entities/workbench_entities.dart';

/// Dialog for creating, editing, testing, and deleting a custom provider
/// persisted to `~/.ruyi/ruyi.json` via the host HTTP API.
class CustomProviderDialog extends StatefulWidget {
  const CustomProviderDialog({
    super.key,
    this.existing,
    this.existingModels = const [],
    this.apiClientManager,
  });

  final ProviderEntity? existing;
  final List<ModelEntity> existingModels;
  final RuyiApiClientManager? apiClientManager;

  static Future<bool?> show(
    BuildContext context, {
    ProviderEntity? existing,
    List<ModelEntity> existingModels = const [],
    RuyiApiClientManager? apiClientManager,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (_) => CustomProviderDialog(
        existing: existing,
        existingModels: existingModels,
        apiClientManager: apiClientManager,
      ),
    );
  }

  @override
  State<CustomProviderDialog> createState() => _CustomProviderDialogState();
}

class _CustomProviderDialogState extends State<CustomProviderDialog> {
  static final _validIdRe = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');

  late final TextEditingController _idCtrl;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _modelsCtrl;
  late String _protocol;
  late String _thinkingFormat;
  late bool _authOptional;

  bool _testing = false;
  bool _saving = false;
  bool? _testOk;
  String? _statusMessage;

  bool get _isEditing => widget.existing != null;

  RuyiApiClientManager? get _clientManager {
    if (widget.apiClientManager != null) return widget.apiClientManager;
    if (sl.isRegistered<RuyiApiClientManager>()) {
      return sl<RuyiApiClientManager>();
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _idCtrl = TextEditingController(text: e?.id ?? '');
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _baseUrlCtrl = TextEditingController(text: e?.baseUrl ?? '');
    _apiKeyCtrl = TextEditingController();
    final initialModels = widget.existingModels.map((m) {
      final mid = m.modelId.isNotEmpty ? m.modelId : m.id;
      final name = m.name.trim();
      if (name.isNotEmpty && name != mid) return '$mid:$name';
      return mid;
    }).join('\n');
    _modelsCtrl = TextEditingController(text: initialModels);
    _protocol = (e?.protocol.isNotEmpty == true) ? e!.protocol : 'openai';
    _thinkingFormat =
        (e?.thinkingFormat.isNotEmpty == true) ? e!.thinkingFormat : 'none';
    _authOptional = e?.authOptional ?? false;
  }

  @override
  void dispose() {
    _idCtrl.dispose();
    _nameCtrl.dispose();
    _baseUrlCtrl.dispose();
    _apiKeyCtrl.dispose();
    _modelsCtrl.dispose();
    super.dispose();
  }

  Map<String, dynamic> _parseModels() {
    final models = <String, dynamic>{};
    for (final rawLine in _modelsCtrl.text.split('\n')) {
      for (final part in rawLine.split(',')) {
        final trimmed = part.trim();
        if (trimmed.isEmpty) continue;
        final colon = trimmed.indexOf(':');
        if (colon > 0 && colon < trimmed.length - 1) {
          final id = trimmed.substring(0, colon).trim();
          final name = trimmed.substring(colon + 1).trim();
          if (id.isNotEmpty) {
            models[id] = {'id': id, 'name': name.isEmpty ? id : name};
          }
        } else {
          models[trimmed] = {'id': trimmed, 'name': trimmed};
        }
      }
    }
    return models;
  }

  String? _validate(BuildContext context) {
    final id = _idCtrl.text.trim().toLowerCase();
    if (!_validIdRe.hasMatch(id)) {
      return tr(
        context,
        en: 'Provider ID must start with a lowercase letter/digit (a-z, 0-9, -, _).',
        zh: '供应商 ID 需以小写字母或数字开头，仅限 a-z、0-9、-、_。',
      );
    }
    final baseUrl = _baseUrlCtrl.text.trim();
    final uri = Uri.tryParse(baseUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return tr(
        context,
        en: 'Base URL must be a valid http:// or https:// URL.',
        zh: 'Base URL 必须是有效的 http:// 或 https:// 地址。',
      );
    }
    return null;
  }

  Future<void> _onTest() async {
    final client = _clientManager?.current;
    if (client == null) {
      setState(() {
        _testOk = false;
        _statusMessage = tr(
          context,
          en: 'Host daemon is not connected.',
          zh: '主机服务未连接。',
        );
      });
      return;
    }
    final err = _validate(context);
    if (err != null) {
      setState(() {
        _testOk = false;
        _statusMessage = err;
      });
      return;
    }
    setState(() {
      _testing = true;
      _statusMessage = null;
      _testOk = null;
    });
    try {
      final res = await client.testProvider({
        'provider': _idCtrl.text.trim().toLowerCase(),
        'baseUrl': _baseUrlCtrl.text.trim(),
        'protocol': _protocol == 'openai' ? '' : _protocol,
        if (_apiKeyCtrl.text.trim().isNotEmpty)
          'apiKey': _apiKeyCtrl.text.trim(),
      });
      if (!mounted) return;
      final ok = res['ok'] == true;
      final msg = (res['message'] as String?) ?? (ok ? 'Connected' : 'Failed');
      final latency = (res['latencyMs'] as num?)?.toInt();
      setState(() {
        _testOk = ok;
        _statusMessage = latency != null ? '$msg (${latency}ms)' : msg;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _testOk = false;
        _statusMessage = e.toString();
      });
    } finally {
      if (mounted) {
        setState(() => _testing = false);
      }
    }
  }

  Future<void> _onSave() async {
    final client = _clientManager?.current;
    if (client == null) {
      setState(() {
        _testOk = false;
        _statusMessage = tr(
          context,
          en: 'Host daemon is not connected.',
          zh: '主机服务未连接。',
        );
      });
      return;
    }
    final err = _validate(context);
    if (err != null) {
      setState(() {
        _testOk = false;
        _statusMessage = err;
      });
      return;
    }
    setState(() {
      _saving = true;
      _statusMessage = null;
    });
    try {
      final id = _idCtrl.text.trim().toLowerCase();
      final body = <String, dynamic>{
        'name': _nameCtrl.text.trim().isEmpty ? id : _nameCtrl.text.trim(),
        'baseUrl': _baseUrlCtrl.text.trim(),
        'protocol': _protocol == 'openai' ? '' : _protocol,
        'thinkingFormat': _thinkingFormat,
        'authOptional': _authOptional,
        if (_apiKeyCtrl.text.trim().isNotEmpty)
          'apiKey': _apiKeyCtrl.text.trim(),
        if (_parseModels().isNotEmpty) 'models': _parseModels(),
      };
      await client.upsertProvider(id, body);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _testOk = false;
        _statusMessage = e.toString();
        _saving = false;
      });
    }
  }

  Future<void> _onDelete() async {
    final client = _clientManager?.current;
    final id = widget.existing?.id;
    if (client == null || id == null) return;
    setState(() => _saving = true);
    try {
      await client.deleteProvider(id);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _testOk = false;
        _statusMessage = e.toString();
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Dialog(
      elevation: 0,
      backgroundColor: palette.bgCanvas,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RuyiRadius.lg),
        side: BorderSide(color: palette.borderHairline),
      ),
      child: SizedBox(
        width: 480,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _isEditing
                          ? tr(context, en: 'Edit Provider', zh: '编辑供应商')
                          : tr(context, en: 'Add Custom Provider', zh: '添加自定义供应商'),
                      style: RuyiTextStyles.section.copyWith(
                        
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: context.l10n.cancel,
                    icon: HugeIcon(
                      icon: RuyiIcons.close,
                      size: 16,
                      color: palette.textMuted,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _idCtrl,
                      enabled: !_isEditing,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: tr(context, en: 'Provider ID', zh: '供应商 ID'),
                        hintText: 'openrouter',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _nameCtrl,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: tr(context, en: 'Display Name', zh: '显示名称'),
                        hintText: 'OpenRouter',
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _baseUrlCtrl,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: tr(context, en: 'Base URL', zh: 'Base URL'),
                  hintText: 'https://openrouter.ai/api/v1',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _protocol,
                      decoration: InputDecoration(
                        labelText: tr(context, en: 'Protocol', zh: '协议'),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'openai',
                          child: Text('OpenAI Chat'),
                        ),
                        DropdownMenuItem(
                          value: 'responses',
                          child: Text('OpenAI Responses'),
                        ),
                        DropdownMenuItem(
                          value: 'anthropic',
                          child: Text('Anthropic Messages'),
                        ),
                        DropdownMenuItem(
                          value: 'gemini',
                          child: Text('Google Gemini'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _protocol = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _thinkingFormat,
                      decoration: InputDecoration(
                        labelText: tr(context, en: 'Thinking Format', zh: '思考格式'),
                        isDense: true,
                      ),
                      items: [
                        DropdownMenuItem(
                          value: 'none',
                          child: Text(tr(context, en: 'None', zh: '无')),
                        ),
                        DropdownMenuItem(
                          value: 'deepseek-object',
                          child: Text(
                            tr(context, en: 'DeepSeek object', zh: 'DeepSeek 对象'),
                          ),
                        ),
                        const DropdownMenuItem(
                          value: 'reasoning-effort',
                          child: Text('reasoning_effort'),
                        ),
                        const DropdownMenuItem(
                          value: 'anthropic-budget',
                          child: Text('anthropic thinking budget'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _thinkingFormat = v);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _apiKeyCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: tr(context, en: 'API Key', zh: 'API Key'),
                  hintText: _isEditing
                      ? tr(
                          context,
                          en: 'Leave blank to keep existing key',
                          zh: '留空保留现有密钥',
                        )
                      : 'sk-...',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Checkbox(
                    value: _authOptional,
                    onChanged: (v) =>
                        setState(() => _authOptional = v ?? false),
                  ),
                  Text(
                    tr(
                      context,
                      en: 'Auth optional (local endpoint)',
                      zh: '无需鉴权（本地端点）',
                    ),
                    style: RuyiTextStyles.label.copyWith( color: palette.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _modelsCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: tr(
                    context,
                    en: 'Models (id or id:name, comma or newline separated)',
                    zh: '模型列表（id 或 id:名称，逗号或换行分隔）',
                  ),
                  hintText: 'gpt-4.1:GPT-4.1, claude-sonnet-4:Claude Sonnet 4',
                  isDense: true,
                ),
              ),
              if (_statusMessage != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  decoration: BoxDecoration(
                    color: (_testOk == true ? palette.success : palette.error)
                        .withValues(alpha: isDark ? 0.16 : 0.1),
                    borderRadius: BorderRadius.circular(RuyiRadius.md),
                    border: Border.all(
                      color: (_testOk == true ? palette.success : palette.error)
                          .withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    _statusMessage!,
                    style: RuyiTextStyles.label.copyWith(
                      
                      color: _testOk == true ? palette.success : palette.error,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  if (_isEditing && widget.existing!.isCustom)
                    TextButton.icon(
                      onPressed: _saving ? null : _onDelete,
                      icon: HugeIcon(
                        icon: RuyiIcons.delete,
                        size: 14,
                        color: palette.error,
                      ),
                      label: Text(
                        tr(context, en: 'Delete', zh: '删除'),
                        style: RuyiTextStyles.label.copyWith(color: palette.error, ),
                      ),
                    ),
                  const Spacer(),
                  OutlinedButton(
                    onPressed: (_testing || _saving) ? null : _onTest,
                    child: Text(
                      _testing
                          ? tr(context, en: 'Testing...', zh: '测试中...')
                          : tr(context, en: 'Test', zh: '测试连接'),
                      style: RuyiTextStyles.label,
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _saving ? null : _onSave,
                    child: Text(
                      _saving
                          ? tr(context, en: 'Saving...', zh: '保存中...')
                          : tr(context, en: 'Save', zh: '保存'),
                      style: RuyiTextStyles.label,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
