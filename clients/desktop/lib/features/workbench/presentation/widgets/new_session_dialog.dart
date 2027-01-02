import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../core/widgets/ruyi_dialog_controls.dart';
import '../../domain/entities/workbench_entities.dart';

class NewSessionRequest {
  const NewSessionRequest({
    required this.workspaceRoot,
    required this.mode,
    this.model,
    this.preset,
    this.approval,
    this.thinking,
    this.initialPrompt,
    this.worktree = false,
  });

  final String workspaceRoot;
  final String mode;
  final String? model;
  final String? preset;
  final String? approval;
  final String? thinking;
  final String? initialPrompt;
  final bool worktree;
}

class NewSessionDialog extends StatefulWidget {
  const NewSessionDialog({
    required this.initialWorkspace,
    required this.initialPrompt,
    required this.initialMode,
    this.initialWorktree = false,
    required this.models,
    required this.activeModel,
    required this.thinkingLevel,
  });

  final String initialWorkspace;
  final String? initialPrompt;
  final String initialMode;
  final bool initialWorktree;
  final List<ModelEntity> models;
  final String activeModel;
  final String thinkingLevel;

  @override
  State<NewSessionDialog> createState() => _NewSessionDialogState();
}

class _NewSessionDialogState extends State<NewSessionDialog> {
  late final TextEditingController _workspaceCtrl;
  late final TextEditingController _promptCtrl;
  late String _mode;
  String _preset = 'build';
  String _approval = 'ask';
  String? _model;
  late String _thinking;
  late bool _worktree;
  bool _showMore = false;
  List<String> _recent = const <String>[];

  @override
  void initState() {
    super.initState();
    _workspaceCtrl = TextEditingController(text: widget.initialWorkspace);
    _promptCtrl = TextEditingController(text: widget.initialPrompt ?? '');
    _mode = const ['real', 'dry-run', 'replay'].contains(widget.initialMode)
        ? widget.initialMode
        : 'real';
    _worktree = widget.initialWorktree;
    _model = widget.models.any((m) => m.id == widget.activeModel)
        ? widget.activeModel
        : null;
    _thinking = widget.thinkingLevel;
    _showMore = (widget.initialPrompt?.trim().isNotEmpty ?? false) ||
        _mode != 'real';
    _loadRecent();
  }

  Future<void> _loadRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final items = prefs.getStringList('ruyi_recent_workspaces') ?? const <String>[];
      if (mounted && items.isNotEmpty) {
        setState(() => _recent = items.take(6).toList(growable: false));
      }
    } catch (_) {
      // Best-effort recent workspace load.
    }
  }

  Future<void> _rememberWorkspace(String path) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final items = prefs.getStringList('ruyi_recent_workspaces') ?? const <String>[];
      final next = [path, ...items.where((x) => x != path)].take(8).toList(growable: false);
      await prefs.setStringList('ruyi_recent_workspaces', next);
    } catch (_) {
      // Best-effort recent workspace persistence.
    }
  }

  @override
  void dispose() {
    _workspaceCtrl.dispose();
    _promptCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickWorkspace() async {
    final picked = await MacosBridge.pickDirectory(
      initialPath: _workspaceCtrl.text.trim(),
    );
    if (picked != null && picked.isNotEmpty && mounted) {
      setState(() => _workspaceCtrl.text = picked);
    }
  }

  void _submit() {
    final ws = _workspaceCtrl.text.trim();
    if (ws.isEmpty) {
      RuyiToast.show(
        context,
        tr(context, en: 'Workspace path is required', zh: '请填写工作区路径'),
        kind: RuyiToastKind.warning,
      );
      return;
    }
    _rememberWorkspace(ws);
    final prompt = _promptCtrl.text.trim();
    Navigator.of(context).pop(NewSessionRequest(
      workspaceRoot: ws,
      mode: _mode,
      model: _model,
      preset: _preset,
      approval: _approval,
      thinking: _thinking,
      initialPrompt: prompt.isEmpty ? null : prompt,
      worktree: _worktree,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final selectedModel =
        _model ?? (widget.models.isNotEmpty ? widget.models.first.id : null);
    final currentWs = _workspaceCtrl.text.trim();
    final otherRecent = _recent.where((path) => path != currentWs).take(4).toList();
    return Dialog(
      elevation: 0,
      backgroundColor: palette.bgCanvas,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RuyiRadius.lg),
        side: BorderSide(color: palette.borderHairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RuyiDialogHeader(
              palette: palette,
              title: tr(context, en: 'New session', zh: '新建会话'),
              onClose: () => Navigator.of(context).pop(),
            ),
            Divider(height: 1, color: palette.borderHairline),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _workspaceCtrl,
                      textInputAction: TextInputAction.go,
                      onSubmitted: (_) => _submit(),
                      style: RuyiTextStyles.label.copyWith(color: palette.textPrimary),
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: tr(context, en: 'Workspace', zh: '工作区'),
                        hintText: '/path/to/project',
                        suffixIcon: IconButton(
                          tooltip: l10n.openWorkspace,
                          icon: HugeIcon(
                            icon: RuyiIcons.folderOpen,
                            size: 16,
                            color: palette.textSecondary,
                          ),
                          onPressed: _pickWorkspace,
                        ),
                      ),
                    ),
                    if (otherRecent.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final path in otherRecent)
                            Tooltip(
                              message: path,
                              waitDuration: const Duration(milliseconds: 450),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(RuyiRadius.sm),
                                onTap: () => setState(() => _workspaceCtrl.text = path),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: palette.bgSubtle,
                                    borderRadius: BorderRadius.circular(RuyiRadius.sm),
                                    border: Border.all(color: palette.borderHairline),
                                  ),
                                  child: Text(
                                    p.basename(path).isEmpty ? path : p.basename(path),
                                    style: RuyiTextStyles.caption.copyWith(
                                      color: palette.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 16),
                    RuyiSettingsCard(
                      palette: palette,
                      children: [
                        RuyiSettingsRow(
                          palette: palette,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          title: tr(context, en: 'Worktree isolation', zh: 'Worktree 隔离'),
                          subtitle: tr(
                            context,
                            en: 'Separate git branch & directory',
                            zh: '独立 Git 分支与目录',
                          ),
                          onTap: () => setState(() => _worktree = !_worktree),
                          trailing: Switch(
                            value: _worktree,
                            onChanged: (v) => setState(() => _worktree = v),
                          ),
                        ),
                        RuyiSettingsRow(
                          palette: palette,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          title: tr(context, en: 'Preset', zh: '预设'),
                          trailing: RuyiCompactSegments<String>(
                            palette: palette,
                            value: _preset,
                            items: [
                              ('build', null, tr(context, en: 'Build', zh: '构建')),
                              ('plan', null, tr(context, en: 'Plan', zh: '规划')),
                            ],
                            onChanged: (v) => setState(() => _preset = v),
                          ),
                        ),
                        RuyiSettingsRow(
                          palette: palette,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          title: tr(context, en: 'Approval', zh: '审批策略'),
                          subtitle: _approval == 'never'
                              ? tr(
                                  context,
                                  en: 'Approval-required actions are rejected without prompting.',
                                  zh: '需审批的操作会直接拒绝，不弹窗。',
                                )
                              : tr(
                                  context,
                                  en: 'Sensitive actions ask for confirmation.',
                                  zh: '敏感操作前会弹窗请求确认。',
                                ),
                          trailing: RuyiCompactSegments<String>(
                            palette: palette,
                            value: _approval,
                            items: [
                              ('ask', null, tr(context, en: 'Ask', zh: '询问')),
                              ('never', null, tr(context, en: 'Deny', zh: '不询问')),
                            ],
                            onChanged: (v) => setState(() => _approval = v),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    InkWell(
                      borderRadius: BorderRadius.circular(RuyiRadius.sm),
                      onTap: () => setState(() => _showMore = !_showMore),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                        child: Row(
                          children: [
                            HugeIcon(
                              icon: _showMore
                                  ? RuyiIcons.chevronDown
                                  : RuyiIcons.chevronRight,
                              size: 14,
                              color: palette.textMuted,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              tr(context, en: 'More options', zh: '更多选项'),
                              style: RuyiTextStyles.caption.copyWith(
                                fontWeight: FontWeight.w500,
                                color: palette.textSecondary,
                              ),
                            ),
                            if (!_showMore && selectedModel != null) ...[
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  selectedModel,
                                  textAlign: TextAlign.right,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.monoStyle.copyWith(
                                    color: palette.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (_showMore) ...[
                      const SizedBox(height: 8),
                      RuyiSettingsCard(
                        palette: palette,
                        children: [
                          RuyiSettingsRow(
                            palette: palette,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            title: tr(context, en: 'Execution mode', zh: '执行模式'),
                            subtitle: switch (_mode) {
                              'dry-run' => tr(context, en: 'Simulate without modifying files', zh: '仅预演，不改动工作区'),
                              'replay' => tr(context, en: 'Replay recorded fixtures', zh: '回放已记录结果'),
                              _ => null,
                            },
                            trailing: RuyiCompactSegments<String>(
                              palette: palette,
                              value: _mode,
                              items: [
                                ('real', null, l10n.modeReal),
                                ('dry-run', null, l10n.modeDryRun),
                                ('replay', null, l10n.modeReplay),
                              ],
                              onChanged: (v) => setState(() => _mode = v),
                            ),
                          ),
                          if (widget.models.isNotEmpty)
                            RuyiSettingsRow(
                              palette: palette,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              title: tr(context, en: 'Model', zh: '模型'),
                              trailing: SizedBox(
                                width: 220,
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    key: ValueKey('model-$selectedModel'),
                                    value: selectedModel,
                                    isExpanded: true,
                                    isDense: true,
                                    dropdownColor: palette.bgCanvas,
                                    items: [
                                      for (final m in widget.models)
                                        DropdownMenuItem(
                                          value: m.id,
                                          child: Text(
                                            m.id,
                                            overflow: TextOverflow.ellipsis,
                                            style: context.monoStyle.copyWith(
                                              color: palette.textPrimary,
                                            ),
                                          ),
                                        ),
                                    ],
                                    onChanged: (v) => setState(() => _model = v),
                                  ),
                                ),
                              ),
                            ),
                          RuyiSettingsRow(
                            palette: palette,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            title: tr(context, en: 'Reasoning', zh: '推理强度'),
                            trailing: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                key: ValueKey('thinking-$_thinking'),
                                value: _thinking,
                                isDense: true,
                                dropdownColor: palette.bgCanvas,
                                items: [
                                  for (final lvl in const ['auto', 'off', 'low', 'medium', 'high', 'max'])
                                    DropdownMenuItem(
                                      value: lvl,
                                      child: Text(
                                        lvl,
                                        style: RuyiTextStyles.label.copyWith(
                                          color: palette.textPrimary,
                                        ),
                                      ),
                                    ),
                                ],
                                onChanged: (v) {
                                  if (v != null) setState(() => _thinking = v);
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _promptCtrl,
                        minLines: 2,
                        maxLines: 3,
                        style: RuyiTextStyles.body.copyWith(color: palette.textPrimary),
                        decoration: InputDecoration(
                          isDense: true,
                          labelText: tr(context, en: 'Initial prompt (optional)', zh: '初始提示词（可选）'),
                          hintText: tr(
                            context,
                            en: 'Describe the task, or start with /skill-name…',
                            zh: '描述任务，或以 /技能名 开头…',
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: palette.borderHairline),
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
                    onPressed: _submit,
                    child: Text(l10n.createSession),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
