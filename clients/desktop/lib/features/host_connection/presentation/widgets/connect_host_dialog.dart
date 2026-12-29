import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
import '../bloc/host_bloc.dart';
import '../bloc/host_event.dart';

class ConnectHostDialog extends StatefulWidget {
  const ConnectHostDialog({super.key, this.initialUrl});

  final String? initialUrl;

  @override
  State<ConnectHostDialog> createState() => _ConnectHostDialogState();
}

class _ConnectHostDialogState extends State<ConnectHostDialog> {
  late final TextEditingController _urlCtrl;
  final TextEditingController _tokCtrl = TextEditingController();
  bool _obscureToken = true;
  String? _urlError;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: widget.initialUrl ?? 'http://127.0.0.1:8787');
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final url = _urlCtrl.text.trim();
    final uri = Uri.tryParse(url);
    final valid = uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
    if (!valid) {
      setState(() => _urlError = 'Enter a valid http:// or https:// URL');
      return;
    }
    final tok = _tokCtrl.text.trim();
    final hostBloc = context.read<HostBloc>();
    Navigator.of(context).pop();
    hostBloc.add(
      HostAttachExternalRequested(
        baseUrl: url,
        token: tok.isEmpty ? null : tok,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hostBloc = context.read<HostBloc>();
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.connectHostTitle),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _urlCtrl,
              autofocus: true,
              onChanged: (_) {
                if (_urlError != null) setState(() => _urlError = null);
              },
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: l10n.hostUrlLabel,
                errorText: _urlError,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _tokCtrl,
              obscureText: _obscureToken,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: l10n.bearerTokenLabel,
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureToken ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                    size: 16,
                  ),
                  onPressed: () => setState(() => _obscureToken = !_obscureToken),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
            hostBloc.add(const HostStartManagedRequested());
          },
          child: Text(l10n.useManagedHost),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(l10n.attachAction),
        ),
      ],
    );
  }
}
