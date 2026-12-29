import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';

class ComposerBar extends StatelessWidget {
  const ComposerBar({
    super.key,
    required this.promptController,
    required this.delivery,
    required this.onDeliveryChanged,
    required this.onSubmit,
  });

  final TextEditingController promptController;
  final String delivery;
  final ValueChanged<String> onDeliveryChanged;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.activeSessionId != n.activeSessionId ||
          p.turnRunning != n.turnRunning,
      builder: (context, state) {
        return Container(
          padding: const EdgeInsets.all(10),
          color: const Color(0xFF151921),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              DropdownButton<String>(
                value: delivery,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 'steer', child: Text('steer')),
                  DropdownMenuItem(value: 'queue', child: Text('queue')),
                ],
                onChanged: (v) {
                  if (v != null) onDeliveryChanged(v);
                },
              ),
              const SizedBox(width: 8),
              Expanded(
                child: CallbackShortcuts(
                  bindings: <ShortcutActivator, VoidCallback>{
                    const SingleActivator(LogicalKeyboardKey.enter, meta: true): onSubmit,
                  },
                  child: TextField(
                    controller: promptController,
                    minLines: 1,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      hintText: 'Ask ruyi… (⌘Enter to send)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (state.turnRunning)
                OutlinedButton(
                  onPressed: () =>
                      context.read<WorkbenchBloc>().add(const WorkbenchInterruptRequested()),
                  child: const Text('Stop'),
                ),
              const SizedBox(width: 6),
              FilledButton(
                onPressed: state.activeSessionId == null ? null : onSubmit,
                child: const Text('Send'),
              ),
            ],
          ),
        );
      },
    );
  }
}
