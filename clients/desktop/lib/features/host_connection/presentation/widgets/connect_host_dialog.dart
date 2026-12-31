import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../bloc/host_bloc.dart';
import '../bloc/host_event.dart';
import '../bloc/host_state.dart';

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
  bool _logsExpanded = false;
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
      setState(() => _urlError = tr(
            context,
            en: 'Enter a valid http:// or https:// URL',
            zh: '请输入有效的 http:// 或 https:// 地址',
          ));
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
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr(
                context,
                en: 'Attach to an already running remote or local ruyi-host daemon.',
                zh: '连接到已启动的本地或远程 ruyi-host 守护进程。',
              ),
              style: RuyiTextStyles.label.copyWith(
                
                color: context.palette.textMuted,
              ),
            ),
            const SizedBox(height: 12),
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
                isDense: true,
                suffixIcon: IconButton(
                  tooltip: _obscureToken
                      ? tr(context, en: 'Show token', zh: '显示令牌')
                      : tr(context, en: 'Hide token', zh: '隐藏令牌'),
                  icon: HugeIcon(
                    icon: _obscureToken
                        ? RuyiIcons.visible
                        : RuyiIcons.hidden,
                    size: 16,
                    color: context.palette.textSecondary,
                  ),
                  onPressed: () => setState(() => _obscureToken = !_obscureToken),
                ),
              ),
            ),
            BlocBuilder<HostBloc, HostState>(
              builder: (context, hostState) {
                final logs = hostState.logs;
                if (logs.isEmpty) return const SizedBox.shrink();
                final palette = context.palette;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 14),
                    Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.7)),
                    const SizedBox(height: 4),
                    InkWell(
                      borderRadius: RuyiRadius.radiusSm,
                      onTap: () => setState(() => _logsExpanded = !_logsExpanded),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                        child: Row(
                          children: [
                            HugeIcon(
                              icon: _logsExpanded
                                  ? RuyiIcons.chevronDown
                                  : RuyiIcons.chevronRight,
                              size: 13.5,
                              color: palette.textMuted,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                l10n.hostLogs,
                                style: RuyiTextStyles.caption.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ),
                            Tooltip(
                              message: tr(context, en: 'Copy logs', zh: '复制日志'),
                              child: InkWell(
                                borderRadius: RuyiRadius.radiusXs,
                                hoverColor: palette.bgHover,
                                onTap: () {
                                  final text = logs.reversed
                                      .take(40)
                                      .toList()
                                      .reversed
                                      .join('\n');
                                  Clipboard.setData(ClipboardData(text: text));
                                  RuyiToast.show(
                                    context,
                                    l10n.copied,
                                    kind: RuyiToastKind.success,
                                  );
                                },
                                child: Padding(
                                  padding: const EdgeInsets.all(3),
                                  child: HugeIcon(
                                    icon: RuyiIcons.copy,
                                    size: 13,
                                    color: palette.textMuted,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: palette.bgSubtle,
                                borderRadius: BorderRadius.circular(RuyiRadius.pill),
                              ),
                              child: Text(
                                '${logs.length}',
                                style: RuyiTextStyles.caption.copyWith(
                                  color: palette.textMuted,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_logsExpanded) ...[
                      const SizedBox(height: 4),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 160),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(RuyiSpace.sm),
                          decoration: BoxDecoration(
                            color: palette.bgCode,
                            border: Border.all(color: palette.borderHairline),
                            borderRadius: RuyiRadius.radiusMd,
                          ),
                          child: SingleChildScrollView(
                            child: SelectableText(
                              logs.reversed.take(40).toList().reversed.join('\n'),
                              style: RuyiTextStyles.mono.copyWith(
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () {
            Navigator.of(context).pop();
            hostBloc.add(const HostStartManagedRequested());
          },
          child: Text(l10n.useManagedHost),
        ),
        const SizedBox(width: 8),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(l10n.attachAction),
        ),
      ],
    );
  }
}
