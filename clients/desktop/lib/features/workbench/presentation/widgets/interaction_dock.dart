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
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.pendingApprovals != n.pendingApprovals ||
          p.pendingQuestions != n.pendingQuestions,
      builder: (context, state) {
        if (state.pendingApprovals.isEmpty && state.pendingQuestions.isEmpty) {
          return const SizedBox.shrink();
        }
        return Container(
          color: RuyiColors.bgCanvas,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: RuyiColors.warningBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: RuyiColors.warningBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final a in state.pendingApprovals)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Approval required · ${a.toolName} (${a.action})',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: RuyiColors.warning,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    a.resource,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontFamily: 'Menlo',
                                      color: RuyiColors.textPrimary,
                                    ),
                                  ),
                                  if (a.suggestedRule != null)
                                    Text(
                                      'Save rule: ${a.suggestedRule!.action} ${a.suggestedRule!.resource}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: RuyiColors.textSecondary,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            FilledButton(
                              onPressed: () => context.read<WorkbenchBloc>().add(
                                    WorkbenchApprovalResponded(
                                      approval: a,
                                      decision: 'allow',
                                    ),
                                  ),
                              child: const Text('Allow Once'),
                            ),
                            const SizedBox(width: 6),
                            if (a.suggestedRule != null)
                              OutlinedButton(
                                onPressed: () => context.read<WorkbenchBloc>().add(
                                      WorkbenchApprovalResponded(
                                        approval: a,
                                        decision: 'allow',
                                        saveRule: true,
                                      ),
                                    ),
                                child: const Text('Allow Always'),
                              ),
                            const SizedBox(width: 6),
                            TextButton(
                              onPressed: () => context.read<WorkbenchBloc>().add(
                                    WorkbenchApprovalResponded(
                                      approval: a,
                                      decision: 'deny',
                                    ),
                                  ),
                              child: const Text('Reject'),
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
    final q = widget.question;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          q.prompt,
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            color: RuyiColors.textPrimary,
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
                decoration: const InputDecoration(
                  hintText: 'Custom answer…',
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
              child: const Text('Submit'),
            ),
          ],
        ),
      ],
    );
  }
}
