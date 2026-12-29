import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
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
  final Set<String> _revealed = <String>{};
  bool _initialized = false;
  bool _loadedCleanly = false;

  void _syncControllers(Map<String, String> entries, {required bool loadedCleanly}) {
    if (_initialized) return;
    _initialized = true;
    _loadedCleanly = loadedCleanly;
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

  ProviderEntity? _providerFor(String id) {
    for (final p in widget.providers) {
      if (p.id == id) return p;
    }
    return null;
  }

  String _hintFor(String id) {
    final l10n = context.l10n;
    final p = _providerFor(id);
    if (p != null) {
      if (p.configured && p.authSource == 'env') {
        return l10n.keyConfiguredEnv;
      }
      if (p.authOptional) {
        return l10n.keyOptionalLocal;
      }
    }
    return l10n.keyLeaveBlank;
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
        return AlertDialog(
          title: Text(l10n.providerKeysTitle),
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
                              style: TextStyle(color: palette.error, fontSize: 12),
                            ),
                          ),
                        if (widget.providers.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(
                              'Host is currently offline. Keys will be saved locally to ~/.local/share/ruyi/auth.json and take effect when the host connects.',
                              style: TextStyle(color: palette.warning, fontSize: 12),
                            ),
                          ),
                        for (final entry in _controllers.entries)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: TextField(
                              controller: entry.value,
                              obscureText: !_revealed.contains(entry.key),
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                labelText: _providerFor(entry.key)?.configured == true
                                    ? '${entry.key} (${_providerFor(entry.key)!.authSource})'
                                    : entry.key,
                                hintText: _hintFor(entry.key),
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixIcon: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (_providerFor(entry.key)?.configured == true)
                                      Padding(
                                        padding: const EdgeInsets.only(right: 2),
                                        child: Icon(
                                          Icons.check_circle,
                                          size: 16,
                                          color: palette.success,
                                        ),
                                      ),
                                    if (entry.value.text.isNotEmpty)
                                      IconButton(
                                        tooltip: 'Clear',
                                        icon: const Icon(Icons.clear, size: 15),
                                        onPressed: () => setState(() => entry.value.clear()),
                                      ),
                                    IconButton(
                                      tooltip: _revealed.contains(entry.key)
                                          ? l10n.hideKey
                                          : l10n.showKey,
                                      icon: Icon(
                                        _revealed.contains(entry.key)
                                            ? Icons.visibility_off_outlined
                                            : Icons.visibility_outlined,
                                        size: 16,
                                      ),
                                      onPressed: () => setState(() {
                                        if (_revealed.contains(entry.key)) {
                                          _revealed.remove(entry.key);
                                        } else {
                                          _revealed.add(entry.key);
                                        }
                                      }),
                                    ),
                                  ],
                                ),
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
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: state.status == AuthStatus.saving || !_initialized || !_loadedCleanly
                  ? null
                  : () {
                      final next = <String, String>{};
                      for (final e in _controllers.entries) {
                        final v = e.value.text.trim();
                        if (v.isNotEmpty) next[e.key] = v;
                      }
                      context.read<AuthCubit>().saveAndReload(next);
                    },
              child: Text(
                state.status == AuthStatus.saving ? l10n.saving : l10n.saveAndReload,
              ),
            ),
          ],
        );
      },
    );
  }
}
