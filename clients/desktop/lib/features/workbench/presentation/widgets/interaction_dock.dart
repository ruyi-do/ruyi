import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../domain/entities/workbench_entities.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';
import 'icon_rail.dart';

class InteractionDock extends StatelessWidget {
  const InteractionDock({
    super.key,
    this.maxHeight = 280,
    this.floatingLeftRailInset = 0,
  });

  final double maxHeight;
  final double floatingLeftRailInset;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.session.pendingApprovals != n.session.pendingApprovals ||
          p.session.pendingQuestions != n.session.pendingQuestions,
      builder: (context, state) {
        if (state.session.pendingApprovals.isEmpty && state.session.pendingQuestions.isEmpty) {
          return const SizedBox.shrink();
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            final baseLeft = 20.0;
            final baseRight = 20.0;
            final leftPad = floatingLeftRailPadding(
              availableWidth: constraints.maxWidth,
              baseLeft: baseLeft,
              baseRight: baseRight,
              floatingLeftRailInset: floatingLeftRailInset,
            );
            return Container(
              color: palette.bgCanvas,
              padding: EdgeInsets.fromLTRB(leftPad, 4, baseRight, 6),
              child: Align(
            alignment: Alignment.topCenter,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Container(
                width: double.infinity,
                constraints: BoxConstraints(maxHeight: maxHeight),
                decoration: BoxDecoration(
                  color: palette.bgCanvas,
                  borderRadius: RuyiRadius.radiusLg,
                  border: Border.all(
                    color: palette.warningBorder.withValues(alpha: 0.75),
                  ),
                  boxShadow: context.tokens.elevationMid,
                ),
                clipBehavior: Clip.antiAlias,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (state.session.pendingApprovals.isNotEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: palette.warningBg,
                            border: Border(
                              bottom: BorderSide(
                                color: palette.warningBorder.withValues(alpha: 0.4),
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              HugeIcon(icon: RuyiIcons.shield, size: 13.5, color: palette.warning),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  tr(
                                    context,
                                    en: 'Action requires your approval',
                                    zh: '操作需要你的确认',
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                  style: RuyiTextStyles.caption.copyWith(
                                    
                                    fontWeight: FontWeight.w600,
                                    color: palette.warning,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  _ShortcutHint(
                                    keys: '⌥A',
                                    label: tr(context, en: 'allow', zh: '允许'),
                                  ),
                                  _ShortcutHint(
                                    keys: '⌥⇧A',
                                    label: tr(context, en: 'always', zh: '总是'),
                                  ),
                                  _ShortcutHint(
                                    keys: '⌥D',
                                    label: tr(context, en: 'deny', zh: '拒绝'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final a in state.session.pendingApprovals)
                              _ApprovalCard(key: ValueKey(a.approvalId), approval: a),
                            for (final q in state.session.pendingQuestions)
                              _QuestionPromptRow(key: ValueKey(q.questionId), question: q),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
            );
          },
        );
      },
    );
  }
}

class _ShortcutHint extends StatelessWidget {
  const _ShortcutHint({required this.keys, required this.label});

  final String keys;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          decoration: BoxDecoration(
            color: palette.bgCanvas,
            borderRadius: RuyiRadius.radiusXs,
            border: Border.all(color: palette.warningBorder.withValues(alpha: 0.45)),
          ),
          child: Text(
            keys,
            style: RuyiTextStyles.micro.copyWith(
              fontFamily: RuyiTextStyles.monoFamily,
              fontFamilyFallback: RuyiTextStyles.monoFallback,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: 3),
        Text(
          label,
          style: RuyiTextStyles.micro.copyWith(
            color: palette.textMuted,
          ),
        ),
      ],
    );
  }
}

class _CopyResourceButton extends StatefulWidget {
  const _CopyResourceButton({required this.text});

  final String text;

  @override
  State<_CopyResourceButton> createState() => _CopyResourceButtonState();
}

class _CopyResourceButtonState extends State<_CopyResourceButton> {
  bool _copied = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    setState(() => _copied = true);
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final tip = _copied
        ? tr(context, en: 'Copied', zh: '已复制')
        : tr(context, en: 'Copy resource', zh: '复制内容');
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: _copy,
        borderRadius: RuyiRadius.radiusXs,
        hoverColor: palette.bgHover,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: AnimatedSwitcher(
            duration: RuyiMotion.effective(context, RuyiMotion.instant),
            child: HugeIcon(
              key: ValueKey(_copied),
              icon: _copied ? RuyiIcons.check : RuyiIcons.copy,
              size: 13,
              color: _copied ? palette.success : palette.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _ApprovalCard extends StatefulWidget {
  const _ApprovalCard({super.key, required this.approval});

  final ApprovalEntity approval;

  @override
  State<_ApprovalCard> createState() => _ApprovalCardState();
}

class _ApprovalCardState extends State<_ApprovalCard> {
  bool _busy = false;
  Timer? _unlockTimer;

  @override
  void dispose() {
    _unlockTimer?.cancel();
    super.dispose();
  }

  void _respond(String decision, {bool saveRule = false}) {
    if (_busy) return;
    setState(() => _busy = true);
    context.read<WorkbenchBloc>().add(
          WorkbenchApprovalResponded(
            approval: widget.approval,
            decision: decision,
            saveRule: saveRule,
          ),
        );
    _unlockTimer?.cancel();
    _unlockTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _busy = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final a = widget.approval;
    final actionLower = a.action.toLowerCase();
    final toolLower = a.toolName.toLowerCase();
    final isExecOrDelete = actionLower.contains('exec') ||
        actionLower.contains('delete') ||
        actionLower.contains('remove') ||
        toolLower.contains('shell') ||
        toolLower.contains('exec');
    final isWrite = actionLower.contains('write') ||
        actionLower.contains('edit') ||
        actionLower.contains('patch') ||
        actionLower.contains('create') ||
        actionLower.contains('memory') ||
        toolLower.contains('memory');
    final isNetwork = actionLower.contains('webfetch') ||
        actionLower.contains('fetch') ||
        toolLower.contains('webfetch');
    final isHighRisk = isExecOrDelete || isNetwork;
    final riskLabel = isExecOrDelete
        ? tr(context, en: 'Risk: exec/delete', zh: '风险：执行/删除')
        : isNetwork
            ? tr(context, en: 'Risk: network', zh: '风险：联网')
            : isWrite
                ? tr(context, en: 'Risk: write', zh: '风险：写入')
                : tr(context, en: 'Risk: review', zh: '需确认');
    final riskColor = isHighRisk ? palette.error : palette.warning;
    final riskBg = isHighRisk ? palette.errorBg : palette.warningBg;
    final riskBorder = isHighRisk ? palette.errorBorder : palette.warningBorder;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HugeIcon(icon: RuyiIcons.shieldCheck, size: 14.5, color: riskColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  l10n.approvalRequired(a.toolName, a.action),
                  style: RuyiTextStyles.bodySmall.copyWith(
                    
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: riskBg,
                  borderRadius: BorderRadius.circular(RuyiRadius.xs),
                  border: Border.all(color: riskBorder.withValues(alpha: 0.7)),
                ),
                child: Text(
                  riskLabel,
                  style: RuyiTextStyles.micro.copyWith(
                    fontWeight: FontWeight.w600,
                    color: riskColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
            decoration: BoxDecoration(
              color: palette.bgSubtle,
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
              border: Border.all(color: palette.borderHairline),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: SelectableText(
                      a.resource,
                      maxLines: 3,
                      style: RuyiTextStyles.caption.copyWith(
                        fontFamily: RuyiTextStyles.monoFamily,
                        fontFamilyFallback: RuyiTextStyles.monoFallback,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                _CopyResourceButton(text: a.resource),
              ],
            ),
          ),
          if (a.reason != null && a.reason!.trim().isNotEmpty) ...[
            const SizedBox(height: 5),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1.5),
                  child: HugeIcon(icon: RuyiIcons.info, size: 12, color: palette.textMuted),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    '${tr(context, en: 'Reason', zh: '原因')}: ${a.reason!.trim()}',
                    style: RuyiTextStyles.caption.copyWith(
                      
                      height: 1.35,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (a.suggestedRule != null) ...[
            const SizedBox(height: 4),
            Text(
              l10n.saveRuleLabel(
                a.suggestedRule!.action,
                a.suggestedRule!.resource,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: RuyiTextStyles.caption.copyWith(
                
                color: palette.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: 7),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              Semantics(
                button: true,
                label: l10n.allowOnce,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  onPressed: _busy ? null : () => _respond('allow'),
                  icon: _busy
                      ? const SizedBox(
                          width: 11,
                          height: 11,
                          child: CircularProgressIndicator(strokeWidth: 1.6),
                        )
                      : HugeIcon(
                          icon: RuyiIcons.checkSm,
                          size: 14,
                          color: Theme.of(context).colorScheme.onPrimary,
                        ),
                  label: Text(l10n.allowOnce),
                ),
              ),
              if (a.suggestedRule != null)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _busy ? null : () => _respond('allow', saveRule: true),
                  child: Text(l10n.allowAlways),
                ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: palette.error,
                ),
                onPressed: _busy ? null : () => _respond('deny'),
                child: Text(l10n.reject),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _QuestionPromptRow extends StatefulWidget {
  const _QuestionPromptRow({super.key, required this.question});

  final QuestionEntity question;

  @override
  State<_QuestionPromptRow> createState() => _QuestionPromptRowState();
}

class _QuestionPromptRowState extends State<_QuestionPromptRow> {
  final TextEditingController _ansCtrl = TextEditingController();
  final Set<String> _selected = <String>{};
  bool _multi = false;
  bool _busy = false;
  Timer? _busyTimer;

  @override
  void dispose() {
    _busyTimer?.cancel();
    _ansCtrl.dispose();
    super.dispose();
  }

  void _send(Object answer) {
    if (_busy) return;
    setState(() => _busy = true);
    _busyTimer?.cancel();
    _busyTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _busy) setState(() => _busy = false);
    });
    context.read<WorkbenchBloc>().add(
          WorkbenchQuestionAnswered(
            questionId: widget.question.questionId,
            answer: answer,
          ),
        );
  }

  void _submitCustom() {
    final text = _ansCtrl.text.trim();
    if (text.isNotEmpty) _send(text);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final q = widget.question;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HugeIcon(icon: RuyiIcons.help, size: 14, color: palette.warning),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  q.prompt,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              if (q.options.length > 1)
                IconButton(
                  tooltip: _multi
                      ? tr(context, en: 'Single choice', zh: '单选')
                      : tr(context, en: 'Multi-select', zh: '多选'),
                  icon: HugeIcon(
                    icon: _multi
                        ? RuyiIcons.checkSquare
                        : RuyiIcons.square,
                    size: 15,
                    color: _multi ? palette.accent : palette.textMuted,
                  ),
                  onPressed: () => setState(() {
                    _multi = !_multi;
                    if (!_multi) _selected.clear();
                  }),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final opt in q.options)
                _multi
                    ? FilterChip(
                        label: Text(opt),
                        selected: _selected.contains(opt),
                        onSelected: _busy
                            ? null
                            : (v) => setState(() {
                                  if (v) {
                                    _selected.add(opt);
                                  } else {
                                    _selected.remove(opt);
                                  }
                                }),
                      )
                    : OutlinedButton(
                        onPressed: _busy ? null : () => _send(opt),
                        child: Text(opt),
                      ),
            ],
          ),
          if (_multi && _selected.isNotEmpty) ...[
            const SizedBox(height: 6),
            FilledButton(
              onPressed: _busy ? null : () => _send(_selected.join(', ')),
              child: Text(l10n.submit),
            ),
          ],
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: CallbackShortcuts(
                  bindings: <ShortcutActivator, VoidCallback>{
                    const SingleActivator(LogicalKeyboardKey.enter): _submitCustom,
                  },
                  child: TextField(
                    controller: _ansCtrl,
                    enabled: !_busy,
                    decoration: InputDecoration(
                      hintText: l10n.customAnswerHint,
                      isDense: true,
                    ),
                    onSubmitted: (_) => _submitCustom(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _busy ? null : _submitCustom,
                child: Text(l10n.submit),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
