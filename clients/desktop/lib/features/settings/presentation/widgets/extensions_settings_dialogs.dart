part of 'extensions_settings_pane.dart';

class _ExtensionEditorDialog extends StatefulWidget {
  const _ExtensionEditorDialog({this.existing});

  final ExtensionConfigEntry? existing;

  @override
  State<_ExtensionEditorDialog> createState() => _ExtensionEditorDialogState();
}

class _ExtensionEditorDialogState extends State<_ExtensionEditorDialog> {
  late final TextEditingController _idCtrl = TextEditingController(
    text: widget.existing?.id ?? '',
  );
  late final TextEditingController _nameCtrl = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final TextEditingController _versionCtrl = TextEditingController(
    text: widget.existing?.version ?? '0.1.0',
  );
  late final TextEditingController _descriptionCtrl = TextEditingController(
    text: widget.existing?.description ?? '',
  );
  late final TextEditingController _skillPathCtrl = TextEditingController(
    text: widget.existing?.skillPath ?? '',
  );
  late final TextEditingController _commandCtrl = TextEditingController(
    text: widget.existing?.command ?? '',
  );
  late final TextEditingController _maxStepsCtrl = TextEditingController(
    text: (widget.existing?.maxSteps ?? 0) > 0
        ? '${widget.existing!.maxSteps}'
        : '',
  );
  late final TextEditingController _maxJobsCtrl = TextEditingController(
    text: (widget.existing?.maxJobs ?? 0) > 0
        ? '${widget.existing!.maxJobs}'
        : '',
  );
  late final TextEditingController _maxFrameBytesCtrl = TextEditingController(
    text: (widget.existing?.maxFrameBytes ?? 0) > 0
        ? '${widget.existing!.maxFrameBytes}'
        : '',
  );
  late String _kind = widget.existing?.kind ?? 'hook';
  late String _event = kExtensionHookEvents.contains(widget.existing?.event)
      ? widget.existing!.event
      : 'preTool';
  late bool _enabled = widget.existing?.enabled ?? true;
  late final Set<String> _tools = Set<String>.of(
    widget.existing?.tools ?? const <String>[],
  );
  late final Set<String> _capabilities = Set<String>.of(
    widget.existing?.capabilities ?? const <String>[],
  );
  String? _formError;

  @override
  void dispose() {
    _idCtrl.dispose();
    _nameCtrl.dispose();
    _versionCtrl.dispose();
    _descriptionCtrl.dispose();
    _skillPathCtrl.dispose();
    _commandCtrl.dispose();
    _maxStepsCtrl.dispose();
    _maxJobsCtrl.dispose();
    _maxFrameBytesCtrl.dispose();
    super.dispose();
  }

  int? _optionalInt(TextEditingController controller, String label) {
    final raw = controller.text.trim();
    if (raw.isEmpty) return 0;
    final value = int.tryParse(raw);
    if (value == null || value <= 0) {
      setState(() => _formError = '$label must be a positive integer');
      return null;
    }
    return value;
  }

  void _save() {
    final id = _idCtrl.text.trim();
    final name = _nameCtrl.text.trim();
    final version = _versionCtrl.text.trim();
    if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$').hasMatch(id)) {
      setState(() {
        _formError = context.l10n.extIdMustMatchAZa;
      });
      return;
    }
    if (name.isEmpty) {
      setState(() {
        _formError = context.l10n.extNameMustNotBeEmpty;
      });
      return;
    }
    if (_kind == 'hook' && _commandCtrl.text.trim().isEmpty) {
      setState(() {
        _formError = context.l10n.extHookCommandMustNotBe;
      });
      return;
    }
    if (_kind == 'skill' && _skillPathCtrl.text.trim().isEmpty) {
      setState(() {
        _formError = context.l10n.extSkillPathMustNotBe;
      });
      return;
    }
    final maxSteps = _optionalInt(_maxStepsCtrl, 'maxSteps');
    final maxJobs = _optionalInt(_maxJobsCtrl, 'maxJobs');
    final maxFrameBytes = _optionalInt(_maxFrameBytesCtrl, 'maxFrameBytes');
    if (maxSteps == null || maxJobs == null || maxFrameBytes == null) return;

    final includeCapabilities = _kind == 'tool' || _kind == 'agent';
    Navigator.of(context).pop(
      ExtensionConfigEntry(
        id: id,
        name: name,
        version: version.isEmpty ? '0.1.0' : version,
        description: _descriptionCtrl.text.trim(),
        kind: _kind,
        capabilities: includeCapabilities
            ? kExtensionCapabilities
                  .where(_capabilities.contains)
                  .toList(growable: false)
            : const <String>[],
        enabled: _enabled,
        maxSteps: maxSteps,
        maxJobs: maxJobs,
        maxFrameBytes: maxFrameBytes,
        event: _kind == 'hook' ? _event : '',
        tools: _kind == 'hook'
            ? (_extensionHookEventUsesTools(_event)
                  ? kExtensionHookTools
                        .where(_tools.contains)
                        .toList(growable: false)
                  : const <String>[])
            : const <String>[],
        command: _kind == 'hook' ? _commandCtrl.text.trim() : '',
        skillPath: _kind == 'skill' ? _skillPathCtrl.text.trim() : '',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final editing = widget.existing != null;
    final showCapabilities = _kind == 'tool' || _kind == 'agent';
    return AlertDialog(
      title: Text(
        editing ? context.l10n.extEditExtension : context.l10n.extAddExtension,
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
                    flex: 3,
                    child: TextField(
                      controller: _idCtrl,
                      enabled: !editing,
                      decoration: InputDecoration(
                        labelText: context.l10n.extId,
                        hintText: 'release-notes',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _versionCtrl,
                      decoration: InputDecoration(
                        labelText: context.l10n.extVersion,
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nameCtrl,
                decoration: InputDecoration(
                  labelText: context.l10n.extName,
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _kind,
                      decoration: InputDecoration(
                        labelText: context.l10n.extKind,
                        isDense: true,
                      ),
                      items: [
                        for (final kind in kExtensionKinds)
                          DropdownMenuItem(value: kind, child: Text(kind)),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        setState(() {
                          _kind = value;
                          _formError = null;
                        });
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        context.l10n.extEnabled,
                        style: RuyiTextStyles.label.copyWith(
                          color: palette.textPrimary,
                        ),
                      ),
                      Switch(
                        value: _enabled,
                        onChanged: (value) => setState(() => _enabled = value),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _descriptionCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: context.l10n.skillDescLabel,
                  isDense: true,
                ),
              ),
              if (_kind == 'skill') ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _skillPathCtrl,
                  decoration: InputDecoration(
                    labelText: context.l10n.extSkillDirectoryRelativeToManifest,
                    hintText: 'release-notes-skill',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  context.l10n.extTheDirectoryMustStayInside,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ],
              if (_kind == 'hook') ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _event,
                  decoration: InputDecoration(
                    labelText: context.l10n.extEvent,
                    isDense: true,
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'preTool',
                      child: Text(context.l10n.extPretoolBeforeTool),
                    ),
                    DropdownMenuItem(
                      value: 'postTool',
                      child: Text(context.l10n.extPosttoolAfterTool),
                    ),
                    DropdownMenuItem(
                      value: 'userPromptSubmit',
                      child: Text(context.l10n.extUserpromptsubmitBeforePrompt),
                    ),
                    DropdownMenuItem(
                      value: 'stop',
                      child: Text(context.l10n.extStopAfterTurn),
                    ),
                    DropdownMenuItem(
                      value: 'preLLM',
                      child: Text(context.l10n.extPrellmBeforeModelCall),
                    ),
                    DropdownMenuItem(
                      value: 'postLLM',
                      child: Text(context.l10n.extPostllmAfterModelCall),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _event = value);
                  },
                ),
                if (_extensionHookEventUsesTools(_event)) ...[
                  const SizedBox(height: 10),
                  Text(
                    _tools.isEmpty
                        ? context.l10n.extToolsAllSupportedToolsNone
                        : context.l10n.metricTools,
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tool in kExtensionHookTools)
                        FilterChip(
                          label: Text(tool),
                          selected: _tools.contains(tool),
                          visualDensity: VisualDensity.compact,
                          onSelected: (selected) {
                            setState(() {
                              if (selected) {
                                _tools.add(tool);
                              } else {
                                _tools.remove(tool);
                              }
                            });
                          },
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _commandCtrl,
                  minLines: 3,
                  maxLines: 6,
                  style: RuyiTextStyles.mono.copyWith(
                    color: palette.textPrimary,
                  ),
                  decoration: InputDecoration(
                    labelText: context.l10n.extCommand,
                    alignLabelWithHint: true,
                  ),
                ),
              ],
              if (showCapabilities) ...[
                const SizedBox(height: 12),
                Text(
                  context.l10n.extCapabilities,
                  style: RuyiTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final capability in kExtensionCapabilities)
                      FilterChip(
                        label: Text(capability),
                        selected: _capabilities.contains(capability),
                        visualDensity: VisualDensity.compact,
                        onSelected: (selected) {
                          setState(() {
                            if (selected) {
                              _capabilities.add(capability);
                            } else {
                              _capabilities.remove(capability);
                            }
                          });
                        },
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Text(
                context.l10n.extLimitsOptional,
                style: RuyiTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _maxStepsCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'maxSteps ≤ 64',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _maxJobsCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'maxJobs ≤ 4',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _maxFrameBytesCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'maxFrameBytes',
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              if (_formError != null) ...[
                const SizedBox(height: 10),
                Text(
                  _formError!,
                  style: RuyiTextStyles.caption.copyWith(color: palette.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(onPressed: _save, child: Text(context.l10n.saveAction)),
      ],
    );
  }
}

