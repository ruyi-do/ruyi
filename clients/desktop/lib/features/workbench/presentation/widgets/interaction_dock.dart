import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
import '../../domain/entities/workbench_entities.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';

class InteractionDock extends StatelessWidget {
  const InteractionDock({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.pendingApprovals != n.pendingApprovals ||
          p.pendingQuestions != n.pendingQuestions,
      builder: (context, state) {
        if (state.pendingApprovals.isEmpty && state.pendingQuestions.isEmpty) {
          return const SizedBox.shrink();
        }
        return Container(
          color: palette.bgCanvas,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 280),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: palette.warningBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: palette.warningBorder),
                ),
                child: SingleChildScrollView(
                  child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final a in state.pendingApprovals)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.approvalRequired(a.toolName, a.action),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: palette.warning,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              a.resource,
                              style: TextStyle(
                                fontSize: 12,
                                fontFamily: 'Menlo',
                                color: palette.textPrimary,
                              ),
                            ),
                            if (a.suggestedRule != null)
                              Text(
                                l10n.saveRuleLabel(
                                  a.suggestedRule!.action,
                                  a.suggestedRule!.resource,
                                ),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: palette.textSecondary,
                                ),
                              ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                FilledButton(
                                  onPressed: () => context.read<WorkbenchBloc>().add(
                                        WorkbenchApprovalResponded(
                                          approval: a,
                                          decision: 'allow',
                                        ),
                                      ),
                                  child: Text(l10n.allowOnce),
                                ),
                                if (a.suggestedRule != null)
                                  OutlinedButton(
                                    onPressed: () => context.read<WorkbenchBloc>().add(
                                          WorkbenchApprovalResponded(
                                            approval: a,
                                            decision: 'allow',
                                            saveRule: true,
                                          ),
                                        ),
                                    child: Text(l10n.allowAlways),
                                  ),
                                TextButton(
                                  onPressed: () => context.read<WorkbenchBloc>().add(
                                        WorkbenchApprovalResponded(
                                          approval: a,
                                          decision: 'deny',
                                        ),
                                      ),
                                  child: Text(l10n.reject),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    for (final q in state.pendingQuestions)
                      _QuestionPromptRow(key: ValueKey(q.questionId), question: q),
                  ],
                ),
                ),
              ),
            ),
          ),
        );
      },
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

  @override
  void dispose() {
    _ansCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final q = widget.question;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          q.prompt,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: palette.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            for (final opt in q.options)
              OutlinedButton(
                onPressed: () => context.read<WorkbenchBloc>().add(
                      WorkbenchQuestionAnswered(
                        questionId: q.questionId,
                        answer: opt,
                      ),
                    ),
                child: Text(opt),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _ansCtrl,
                decoration: InputDecoration(
                  hintText: l10n.customAnswerHint,
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () {
                final text = _ansCtrl.text.trim();
                if (text.isNotEmpty) {
                  context.read<WorkbenchBloc>().add(
                        WorkbenchQuestionAnswered(
                          questionId: q.questionId,
                          answer: text,
                        ),
                      );
                }
              },
              child: Text(l10n.submit),
            ),
          ],
        ),
      ],
    );
  }
}
