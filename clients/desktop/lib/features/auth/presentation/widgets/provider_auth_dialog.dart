import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../workbench/domain/entities/workbench_entities.dart';
import '../cubit/auth_cubit.dart';
import '../cubit/auth_state.dart';

class ProviderAuthDialog extends StatefulWidget {
  const ProviderAuthDialog({
    super.key,
    required this.providers,
    required this.onSaved,
  });

  final List<ProviderEntity> providers;
  final VoidCallback onSaved;

  @override
  State<ProviderAuthDialog> createState() => _ProviderAuthDialogState();
}

class _ProviderAuthDialogState extends State<ProviderAuthDialog> {
  final Map<String, TextEditingController> _controllers = {};
  bool _initialized = false;

  void _syncControllers(Map<String, String> entries) {
    if (_initialized) return;
    _initialized = true;
    final ids = <String>{
      ...(widget.providers.isEmpty
          ? const ['deepseek', 'openai', 'openrouter']
          : widget.providers.map((p) => p.id)),
      ...entries.keys,
    }.toList()
      ..sort();
    for (final id in ids) {
      _controllers[id] = TextEditingController(text: entries[id] ?? '');
    }
  }

  String _hintFor(String id) {
    for (final p in widget.providers) {
      if (p.id == id) {
        if (p.configured && p.authSource == 'env') {
          return 'Configured via environment variable (optional override)';
        }
        if (p.authOptional) {
          return 'Optional for local provider';
        }
      }
    }
    return 'Leave blank to remove or use env var';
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
    return BlocConsumer<AuthCubit, AuthState>(
      listener: (context, state) {
        if (state.status == AuthStatus.saved) {
          widget.onSaved();
          Navigator.of(context).pop();
        }
      },
      builder: (context, state) {
        if (state.status == AuthStatus.loaded ||
            state.status == AuthStatus.saved ||
            state.status == AuthStatus.failure) {
          _syncControllers(state.entries);
        }
        return AlertDialog(
          title: const Text('Provider Keys (auth.json)'),
          content: SizedBox(
            width: 460,
            child: !_initialized
                ? const SizedBox(
                    height: 80,
                    child: Center(child: CircularProgressIndicator()),
                  )
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (state.errorMessage != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(
                              state.errorMessage!,
                              style: const TextStyle(color: Color(0xFFF06767), fontSize: 12),
                            ),
                          ),
                        for (final entry in _controllers.entries)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: TextField(
                              controller: entry.value,
                              obscureText: true,
                              decoration: InputDecoration(
                                labelText: entry.key,
                                hintText: _hintFor(entry.key),
                                border: const OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: state.status == AuthStatus.saving || !_initialized
                  ? null
                  : () {
                      final next = <String, String>{};
                      for (final e in _controllers.entries) {
                        final v = e.value.text.trim();
                        if (v.isNotEmpty) next[e.key] = v;
                      }
                      context.read<AuthCubit>().saveAndReload(next);
                    },
              child: Text(state.status == AuthStatus.saving ? 'Saving…' : 'Save & Reload'),
            ),
          ],
        );
      },
    );
  }
}
