part of 'plugins_view.dart';

class _EditSkillDialog extends StatefulWidget {
  const _EditSkillDialog({
    required this.initialDescription,
    required this.initialBody,
  });

  final String initialDescription;
  final String initialBody;

  @override
  State<_EditSkillDialog> createState() => _EditSkillDialogState();
}

class _EditSkillDialogState extends State<_EditSkillDialog> {
  late final TextEditingController _descCtrl =
      TextEditingController(text: widget.initialDescription);
  late final TextEditingController _bodyCtrl =
      TextEditingController(text: widget.initialBody);

  @override
  void dispose() {
    _descCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.l10n.pluginsViewEditSkill),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _descCtrl,
              decoration: InputDecoration(
                labelText: context.l10n.skillDescLabel,
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _bodyCtrl,
              minLines: 6,
              maxLines: 12,
              style: context.monoStyle,
              decoration: InputDecoration(
                labelText: context.l10n.pluginsViewInstructionsMarkdown,
                isDense: true,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            description: _descCtrl.text.trim(),
            body: _bodyCtrl.text,
          )),
          child: Text(context.l10n.save),
        ),
      ],
    );
  }
}

class _CreateSkillDialog extends StatefulWidget {
  const _CreateSkillDialog({required this.hasWorkspaceRoot});

  final bool hasWorkspaceRoot;

  @override
  State<_CreateSkillDialog> createState() => _CreateSkillDialogState();
}

class _CreateSkillDialogState extends State<_CreateSkillDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  late String _scope = widget.hasWorkspaceRoot ? 'workspace' : 'global';

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.newSkill),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: l10n.skillNameLabel,
                hintText: 'my-skill',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _descCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: l10n.skillDescLabel,
                isDense: true,
              ),
            ),
            const SizedBox(height: 14),
            _PillSegment<String>(
              value: _scope,
              options: [
                if (widget.hasWorkspaceRoot)
                  ('workspace', l10n.skillScopeWorkspace),
                ('global', l10n.skillScopeGlobal),
              ],
              onChanged: (v) => setState(() => _scope = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            if (_nameCtrl.text.trim().isEmpty) return;
            Navigator.of(context).pop((
              name: _nameCtrl.text,
              description: _descCtrl.text,
              scope: _scope,
            ));
          },
          child: Text(l10n.createAction),
        ),
      ],
    );
  }
}

class _McpEditorDialog extends StatefulWidget {
  const _McpEditorDialog({this.existing});

  final McpServerEntry? existing;

  @override
  State<_McpEditorDialog> createState() => _McpEditorDialogState();
}

class _McpEditorDialogState extends State<_McpEditorDialog> {
  late final TextEditingController _nameCtrl =
      TextEditingController(text: widget.existing?.name ?? '');
  late final TextEditingController _cmdCtrl =
      TextEditingController(text: widget.existing?.command ?? '');
  late final TextEditingController _argsCtrl =
      TextEditingController(text: widget.existing?.args.join(' ') ?? '');
  late final TextEditingController _urlCtrl =
      TextEditingController(text: widget.existing?.url ?? '');
  late String _transport = widget.existing?.transport ?? 'stdio';

  @override
  void dispose() {
    _nameCtrl.dispose();
    _cmdCtrl.dispose();
    _argsCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final existing = widget.existing;
    return AlertDialog(
      title: Text(existing == null ? l10n.addMcpServer : l10n.editAction),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              autofocus: existing == null,
              enabled: existing == null,
              decoration: InputDecoration(
                labelText: l10n.mcpNameLabel,
                hintText: 'filesystem',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            _PillSegment<String>(
              value: _transport,
              options: [
                ('stdio', l10n.mcpTransportStdio),
                ('http', l10n.mcpTransportHttp),
              ],
              onChanged: (v) => setState(() => _transport = v),
            ),
            const SizedBox(height: 12),
            if (_transport == 'http')
              TextField(
                controller: _urlCtrl,
                decoration: InputDecoration(
                  labelText: l10n.mcpUrlLabel,
                  hintText: 'http://127.0.0.1:3000/mcp',
                  isDense: true,
                ),
              )
            else ...[
              TextField(
                controller: _cmdCtrl,
                decoration: InputDecoration(
                  labelText: l10n.mcpCommandLabel,
                  hintText: 'npx',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _argsCtrl,
                decoration: InputDecoration(
                  labelText: l10n.mcpArgsLabel,
                  hintText: '-y @modelcontextprotocol/server-filesystem .',
                  isDense: true,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            if (_nameCtrl.text.trim().isEmpty) return;
            if (_transport == 'http' && _urlCtrl.text.trim().isEmpty) return;
            if (_transport != 'http' && _cmdCtrl.text.trim().isEmpty) return;
            Navigator.of(context).pop((
              name: _nameCtrl.text.trim(),
              transport: _transport,
              command: _cmdCtrl.text.trim(),
              argsText: _argsCtrl.text,
              url: _urlCtrl.text.trim(),
            ));
          },
          child: Text(l10n.saveAction),
        ),
      ],
    );
  }
}

