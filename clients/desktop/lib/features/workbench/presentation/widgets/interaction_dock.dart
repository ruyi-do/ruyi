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

part 'interaction_dock_cards.dart';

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

