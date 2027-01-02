part of 'extensions_settings_pane.dart';

class _SubagentEditorDialog extends StatefulWidget {
  const _SubagentEditorDialog({required this.client, this.existing});

  final RuyiApiClient client;
  final SubagentManifestEntry? existing;

  @override
  State<_SubagentEditorDialog> createState() => _SubagentEditorDialogState();
}

class _SubagentEditorDialogState extends State<_SubagentEditorDialog> {
  late final TextEditingController _idCtrl = TextEditingController(
    text: widget.existing?.id ?? '',
  );
  late final TextEditingController _nameCtrl = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final TextEditingController _descriptionCtrl = TextEditingController(
    text: widget.existing?.description ?? '',
  );
  late final TextEditingController _modelCtrl = TextEditingController(
    text: widget.existing?.model ?? '',
  );
  late final TextEditingController _maxStepsCtrl = TextEditingController(
    text: '${widget.existing?.maxSteps ?? 0}',
  );
  late final TextEditingController _systemPromptCtrl = TextEditingController(
    text: widget.existing?.systemPrompt ?? '',
  );
  late bool _readonly = widget.existing?.readonly ?? false;
  late final Set<String> _tools = Set<String>.of(
    widget.existing?.allowedTools ?? const <String>[],
  );
  bool _submitting = false;
  String? _formError;

  @override
  void dispose() {
    _idCtrl.dispose();
    _nameCtrl.dispose();
    _descriptionCtrl.dispose();
    _modelCtrl.dispose();
    _maxStepsCtrl.dispose();
    _systemPromptCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final id = _idCtrl.text.trim();
    final name = _nameCtrl.text.trim();
    final systemPrompt = _systemPromptCtrl.text.trim();
    final maxStepsRaw = _maxStepsCtrl.text.trim();
    final maxSteps = maxStepsRaw.isEmpty ? 0 : int.tryParse(maxStepsRaw);

    if (!_subagentIdPattern.hasMatch(id)) {
      setState(() => _formError = context.l10n.extIdMustMatchAZa);
      return;
    }
    if (name.isEmpty) {
      setState(() => _formError = context.l10n.extNameMustNotBeEmpty);
      return;
    }
    if (systemPrompt.isEmpty) {
      setState(() => _formError = context.l10n.subagentSystemPromptRequired);
      return;
    }
    if (maxSteps == null || maxSteps < 0 || maxSteps > 64) {
      setState(() => _formError = context.l10n.subagentMaxStepsInvalid);
      return;
    }
    if (_readonly &&
        _tools.any((tool) => !kSubagentReadonlyTools.contains(tool))) {
      setState(() => _formError = context.l10n.subagentReadonlyToolsError);
      return;
    }

    final entry = SubagentManifestEntry(
      id: id,
      name: name,
      description: _descriptionCtrl.text.trim(),
      model: _modelCtrl.text.trim(),
      maxSteps: maxSteps,
      readonly: _readonly,
      systemPrompt: systemPrompt,
      allowedTools: kSubagentToolNames
          .where(_tools.contains)
          .toList(growable: false),
      editable: true,
    );

    setState(() {
      _submitting = true;
      _formError = null;
    });
    try {
      final res = await widget.client.requestJson(
        'PUT',
        '/subagents/${Uri.encodeComponent(entry.id)}',
        body: entry.toJson(),
      );
      final raw = res['subagent'];
      final saved = raw is Map
          ? SubagentManifestEntry.fromJson(
              raw.map((k, v) => MapEntry(k.toString(), v)),
            )
          : entry;
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (e) {
      if (mounted) {
        setState(() => _formError = _subagentErrorMessage(e));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final editing = widget.existing != null;
    return AlertDialog(
      title: Text(
        editing
            ? context.l10n.subagentEditTitle
            : context.l10n.subagentCreateTitle,
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('subagent-field-id'),
                      controller: _idCtrl,
                      enabled: !editing,
                      decoration: InputDecoration(
                        labelText: context.l10n.extId,
                        hintText: 'code-reviewer',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('subagent-field-name'),
                      controller: _nameCtrl,
                      decoration: InputDecoration(
                        labelText: context.l10n.extName,
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('subagent-field-description'),
                controller: _descriptionCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: context.l10n.skillDescLabel,
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('subagent-field-model'),
                      controller: _modelCtrl,
                      decoration: InputDecoration(
                        labelText: context.l10n.newSessionDlgModel,
                        hintText: context.l10n.extDefaultModel,
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('subagent-field-maxSteps'),
                      controller: _maxStepsCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'^\d*')),
                      ],
                      decoration: InputDecoration(
                        labelText: context.l10n.subagentMaxStepsLabel,
                        helperText: context.l10n.subagentMaxStepsHardHint,
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                key: const ValueKey('subagent-field-readonly'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  context.l10n.subagentReadonlyLabel,
                  style: RuyiTextStyles.label.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
                value: _readonly,
                onChanged: (value) => setState(() {
                  _readonly = value;
                  if (value) {
                    _tools.removeWhere(
                      (tool) => !kSubagentReadonlyTools.contains(tool),
                    );
                  }
                  _formError = null;
                }),
              ),
              const SizedBox(height: 8),
              Text(
                context.l10n.subagentAllowedTools,
                style: RuyiTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final tool in kSubagentToolNames)
                    FilterChip(
                      key: ValueKey('subagent-tool-$tool'),
                      label: Text(tool),
                      selected: _tools.contains(tool),
                      visualDensity: VisualDensity.compact,
                      onSelected:
                          _readonly && !kSubagentReadonlyTools.contains(tool)
                          ? null
                          : (selected) {
                              setState(() {
                                if (selected) {
                                  _tools.add(tool);
                                } else {
                                  _tools.remove(tool);
                                }
                                _formError = null;
                              });
                            },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('subagent-field-systemPrompt'),
                controller: _systemPromptCtrl,
                minLines: 3,
                maxLines: 6,
                decoration: InputDecoration(
                  labelText: context.l10n.subagentSystemPromptLabel,
                  alignLabelWithHint: true,
                ),
              ),
              if (_formError != null) ...[
                const SizedBox(height: 10),
                Text(
                  _formError!,
                  key: const ValueKey('subagent-form-error'),
                  style: RuyiTextStyles.caption.copyWith(color: palette.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('subagent-editor-save'),
          onPressed: _submitting ? null : _save,
          child: Text(context.l10n.saveAction),
        ),
      ],
    );
  }
}
