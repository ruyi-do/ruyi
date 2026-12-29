import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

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

  @override
  Widget build(BuildContext context) {
    final hostBloc = context.read<HostBloc>();
    return AlertDialog(
      title: const Text('Connect Host'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _urlCtrl,
              decoration: const InputDecoration(
                labelText: 'Host URL',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _tokCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Bearer Token (optional)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
            hostBloc.add(const HostStartManagedRequested());
          },
          child: const Text('Use Managed Host'),
        ),
        FilledButton(
          onPressed: () {
            final url = _urlCtrl.text.trim();
            final tok = _tokCtrl.text.trim();
            Navigator.of(context).pop();
            hostBloc.add(
              HostAttachExternalRequested(
                baseUrl: url,
                token: tok.isEmpty ? null : tok,
              ),
            );
          },
          child: const Text('Attach'),
        ),
      ],
    );
  }
}
