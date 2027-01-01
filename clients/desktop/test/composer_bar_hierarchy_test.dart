import 'dart:ui';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_event.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/composer_bar.dart';

import 'support/fake_workbench_repo.dart';
import 'support/test_workbench_runtime.dart';

const _session = SessionEntity(
  sessionId: 'ses_demo',
  workspaceRoots: <String>['/tmp/ruyi-demo'],
  createdAt: 1,
  updatedAt: 1700000000000,
  mode: 'real',
  title: 'Demo',
);

const _configuredModel = ModelEntity(
  id: 'deepseek/deepseek-chat',
  providerId: 'deepseek',
  modelId: 'deepseek-chat',
  name: 'DeepSeek Chat',
  configured: true,
  contextLimit: 128000,
  reasoning: true,
  toolCall: true,
);

const _unconfiguredModel = ModelEntity(
  id: 'deepseek/deepseek-chat',
  providerId: 'deepseek',
  modelId: 'deepseek-chat',
  name: 'DeepSeek Chat',
  configured: false,
  contextLimit: 128000,
  reasoning: true,
  toolCall: true,
);

const _provider = ProviderEntity(
  id: 'deepseek',
  name: 'DeepSeek',
  baseUrl: 'https://api.deepseek.com',
  configured: true,
  authSource: 'auth.json',
  authOptional: false,
  modelCount: 1,
);

class _MetricsRepo extends FakeWorkbenchRepo {
  _MetricsRepo({
    super.sessions,
    this.models = const <ModelEntity>[],
    this.providers = const <ProviderEntity>[],
    this.metrics,
  });

  final List<ModelEntity> models;
  final List<ProviderEntity> providers;
  final MetricsEntity? metrics;

  @override
  Future<({String defaultModel, List<ProviderEntity> providers})> listProviders() async =>
      (
        defaultModel: models.isNotEmpty ? models.first.id : 'deepseek/deepseek-chat',
        providers: providers,
      );

  @override
  Future<({String defaultModel, List<ModelEntity> models})> listModels({String? provider}) async =>
      (
        defaultModel: models.isNotEmpty ? models.first.id : 'deepseek/deepseek-chat',
        models: models,
      );

  @override
  Future<MetricsEntity> getMetrics(String sessionId) async =>
      metrics ??
      const MetricsEntity(
        turns: 0,
        steps: 0,
        eventCount: 0,
        toolResults: 0,
        errors: 0,
        inputTokens: 0,
        outputTokens: 0,
        cacheReadTokens: 0,
        cacheHitRate: 0,
        totalCostUsd: 0,
      );
}

const _metrics = MetricsEntity(
  turns: 1,
  steps: 1,
  eventCount: 2,
  toolResults: 0,
  errors: 0,
  inputTokens: 4900,
  outputTokens: 0,
  cacheReadTokens: 4312,
  cacheHitRate: 0.88,
  totalCostUsd: 0.01,
  contextTokens: 2400,
  tps: 212.0,
);

class _ComposerHarness {
  _ComposerHarness({
    required this.wb,
    required this.host,
    required this.controller,
    required this.deliveries,
  });

  final WorkbenchBloc wb;
  final HostBloc host;
  final TextEditingController controller;
  final List<String> deliveries;
}

Widget _composerTree(
  _ComposerHarness h, {
  required double width,
  Locale locale = const Locale('en'),
}) {
  return MultiBlocProvider(
    providers: [
      BlocProvider<HostBloc>.value(value: h.host),
      BlocProvider<WorkbenchBloc>.value(value: h.wb),
    ],
    child: testMaterialApp(
      Scaffold(
        body: SingleChildScrollView(
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: width,
              child: ComposerBar(
                promptController: h.controller,
                delivery: 'steer',
                onDeliveryChanged: h.deliveries.add,
                onSubmit: () {},
              ),
            ),
          ),
        ),
      ),
      locale: locale,
    ),
  );
}

Future<_ComposerHarness> _pumpComposer(
  WidgetTester tester, {
  required FakeWorkbenchRepo repo,
  double width = 760,
  Locale locale = const Locale('en'),
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final events = RecordingSessionEvents();
  final wb = WorkbenchBloc(repository: repo, sessionEvents: events);
  final host = HostBloc(repository: FakeHostRepository());
  final controller = TextEditingController();
  final harness = _ComposerHarness(
    wb: wb,
    host: host,
    controller: controller,
    deliveries: <String>[],
  );
  addTearDown(() async {
    await wb.close();
    await host.close();
    controller.dispose();
  });
  host.add(const HostStartManagedRequested());
  wb.add(const WorkbenchHostConnected());
  await tester.pumpWidget(_composerTree(harness, width: width, locale: locale));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  return harness;
}

Future<void> _hover(WidgetTester tester, Offset location) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.addPointer(location: const Offset(2, 2));
  addTearDown(gesture.removePointer);
  await gesture.moveTo(location);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 150));
}

void main() {
  testWidgets('composer controls keep 28px hit height and model chip shows configured dot',
      (tester) async {
    final repo = _MetricsRepo(
      sessions: const <SessionEntity>[_session],
      models: const <ModelEntity>[_configuredModel],
      providers: const <ProviderEntity>[_provider],
    );
    await _pumpComposer(tester, repo: repo);

    const keys = <String>[
      'composer_quick_add',
      'composer_preset_chip',
      'composer_delivery_chip',
      'composer_reasoning_chip',
      'composer_model_chip',
    ];
    for (final key in keys) {
      final finder = find.byKey(ValueKey(key));
      expect(finder, findsOneWidget, reason: key);
      final size = tester.getSize(finder);
      expect(size.height, closeTo(28, 0.01), reason: key);
      expect(size.width, greaterThanOrEqualTo(28), reason: key);
    }
    for (final key in const <String>[
      'status_connection_button',
      'composer_workspace_chip',
    ]) {
      final finder = find.byKey(ValueKey(key));
      expect(finder, findsOneWidget, reason: key);
      expect(tester.getSize(finder).height, greaterThanOrEqualTo(28), reason: key);
    }

    final statusButton = find.byKey(
      const ValueKey('status_connection_button'),
    );
    Focus.of(
      tester.element(
        find.descendant(of: statusButton, matching: find.byType(Text)).first,
      ),
    ).requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final statusRing = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('status_connection_focus_ring')),
    );
    final statusBorder =
        (statusRing.decoration! as BoxDecoration).border! as Border;
    expect(statusBorder.top.width, 2);
    expect(
      statusBorder.top.color,
      tester.element(statusButton).palette.accent,
    );

    final send = find.byKey(const ValueKey('composer_send_button'));
    expect(send, findsOneWidget);
    final sendSize = tester.getSize(send);
    expect(sendSize.width, 32);
    expect(sendSize.height, 32);
    expect(
      tester
          .getSize(find.byKey(const ValueKey('composer_inner_padding')))
          .height,
      lessThanOrEqualTo(132),
    );

    final palette = tester.element(
      find.byKey(const ValueKey('composer_model_chip')),
    ).palette;
    final dot = tester.widget<Container>(
      find.byKey(const ValueKey('composer_model_status_dot')),
    );
    final decoration = dot.decoration! as BoxDecoration;
    expect(decoration.color, palette.success);
    expect(decoration.shape, BoxShape.circle);
    expect(tester.takeException(), isNull);
  });

  testWidgets('model chip dot falls back to muted when no model is configured',
      (tester) async {
    final repo = _MetricsRepo(
      sessions: const <SessionEntity>[_session],
      models: const <ModelEntity>[_unconfiguredModel],
    );
    await _pumpComposer(tester, repo: repo);
    final palette = tester.element(
      find.byKey(const ValueKey('composer_model_chip')),
    ).palette;
    final dot = tester.widget<Container>(
      find.byKey(const ValueKey('composer_model_status_dot')),
    );
    expect((dot.decoration! as BoxDecoration).color, palette.textMuted);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reasoning chip is neutral, prefixed when wide, and compact when narrow',
      (tester) async {
    final repo = _MetricsRepo(
      sessions: const <SessionEntity>[_session],
      models: const <ModelEntity>[_configuredModel],
      providers: const <ProviderEntity>[_provider],
    );
    final h = await _pumpComposer(tester, repo: repo);

    final palette = tester.element(
      find.byKey(const ValueKey('composer_reasoning_chip')),
    ).palette;
    final autoText = find.descendant(
      of: find.byKey(const ValueKey('composer_reasoning_chip')),
      matching: find.text('Reasoning: Auto'),
    );
    expect(autoText, findsOneWidget);
    expect(tester.widget<Text>(autoText).style?.color, palette.textSecondary);
    expect(tester.widget<Text>(autoText).style?.color, isNot(palette.accent));
    expect(
      find.byTooltip('Reasoning effort: higher is slower, usually more stable'),
      findsOneWidget,
    );

    h.wb.add(const WorkbenchThinkingLevelChanged('medium'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    final mediumText = find.descendant(
      of: find.byKey(const ValueKey('composer_reasoning_chip')),
      matching: find.text('Reasoning: Medium'),
    );
    expect(mediumText, findsOneWidget);
    expect(tester.widget<Text>(mediumText).style?.color, palette.textSecondary);
    expect(tester.widget<Text>(mediumText).style?.color, isNot(palette.accent));

    await tester.pumpWidget(_composerTree(h, width: 480));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    final compactText = find.descendant(
      of: find.byKey(const ValueKey('composer_reasoning_chip')),
      matching: find.text('Medium'),
    );
    expect(compactText, findsOneWidget);
    expect(find.text('Reasoning: Medium'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('bottom bar labels cumulative tokens and send button darkens on hover',
      (tester) async {
    final repo = _MetricsRepo(
      sessions: const <SessionEntity>[_session],
      models: const <ModelEntity>[_configuredModel],
      providers: const <ProviderEntity>[_provider],
      metrics: _metrics,
    );
    final h = await _pumpComposer(tester, repo: repo);

    expect(find.text('Total 4.9K tok · Cache 88%'), findsOneWidget);
    expect(find.text('212 tok/s'), findsOneWidget);
    expect(
      tester
          .getSize(find.byKey(const ValueKey('composer_inner_padding')))
          .height,
      lessThanOrEqualTo(132),
    );

    final palette = tester
        .element(find.byKey(const ValueKey('composer_send_button')))
        .palette;
    final send = find.byKey(const ValueKey('composer_send_button'));
    BoxDecoration decorationOf() =>
        tester.widget<AnimatedContainer>(send).decoration! as BoxDecoration;
    expect(decorationOf().color, palette.accent);

    await _hover(tester, tester.getCenter(send));
    expect(
      decorationOf().color,
      Color.lerp(palette.accent, palette.textPrimary, 0.08),
    );
    expect(decorationOf().color, isNot(palette.accent));

    await tester.pumpWidget(
      _composerTree(h, width: 760, locale: const Locale('zh')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('累计 4.9K tok · 缓存 88%'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('delivery chip still opens the delivery menu and switches to queue',
      (tester) async {
    final repo = _MetricsRepo(
      sessions: const <SessionEntity>[_session],
      models: const <ModelEntity>[_configuredModel],
      providers: const <ProviderEntity>[_provider],
    );
    final h = await _pumpComposer(tester, repo: repo);
    await tester.tap(find.byKey(const ValueKey('composer_delivery_chip')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('Delivery'), findsOneWidget);
    expect(find.text('Queue'), findsOneWidget);
    await tester.tap(find.text('Queue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(h.deliveries, <String>['queue']);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('context pill opens the shared context details dialog',
      (tester) async {
    final repo = _MetricsRepo(
      sessions: const <SessionEntity>[_session],
      models: const <ModelEntity>[_configuredModel],
      providers: const <ProviderEntity>[_provider],
      metrics: _metrics,
    );
    await _pumpComposer(tester, repo: repo);
    final contextButton = find.byKey(const ValueKey('composer_context_button'));
    expect(contextButton, findsOneWidget);
    expect(tester.getSize(contextButton).height, greaterThanOrEqualTo(28));

    await tester.tap(contextButton);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('context_breakdown_dialog')),
      findsOneWidget,
    );
    expect(find.text('Context Breakdown'), findsOneWidget);
    expect(find.text('2.4K / 128.0K tokens'), findsOneWidget);
    expect(find.byKey(const ValueKey('context_breakdown_compact')), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('composer interactive chips expose a visible accent focus ring',
      (tester) async {
    final repo = _MetricsRepo(
      sessions: const <SessionEntity>[_session],
      models: const <ModelEntity>[_configuredModel],
      providers: const <ProviderEntity>[_provider],
      metrics: _metrics,
    );
    await _pumpComposer(tester, repo: repo);
    final palette = tester.element(
      find.byKey(const ValueKey('composer_send_button')),
    ).palette;

    BoxDecoration? ringFor(Finder ringKey) {
      final container = find.descendant(
        of: ringKey,
        matching: find.byType(AnimatedContainer),
      );
      if (container.evaluate().isEmpty) return null;
      return tester.widget<AnimatedContainer>(container.first).decoration
          as BoxDecoration?;
    }

    Future<void> expectRing(String ringKey, Finder focusTarget) async {
      Focus.of(tester.element(focusTarget)).requestFocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final decoration = ringFor(find.byKey(ValueKey(ringKey)));
      expect(decoration, isNotNull, reason: ringKey);
      final border = decoration!.border! as Border;
      expect(border.top.width, 2, reason: ringKey);
      expect(border.top.color, palette.accent, reason: ringKey);
    }

    final send = find.byKey(const ValueKey('composer_send_button'));
    await expectRing(
      'composer_send_focus_ring',
      find.descendant(of: send, matching: find.byType(HugeIcon)).first,
    );

    final model = find.byKey(const ValueKey('composer_model_chip'));
    await expectRing(
      'composer_model_focus_ring',
      find.descendant(of: model, matching: find.byType(Text)).first,
    );

    final reasoning = find.byKey(
      const ValueKey('composer_reasoning_chip'),
    );
    Focus.of(
      tester.element(
        find.descendant(of: reasoning, matching: find.byType(Text)).first,
      ),
    ).requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final reasoningBorders = tester
        .widgetList<AnimatedContainer>(
          find.ancestor(
            of: reasoning,
            matching: find.byType(AnimatedContainer),
          ),
        )
        .map((widget) => widget.decoration)
        .whereType<BoxDecoration>()
        .map((decoration) => decoration.border)
        .whereType<Border>()
        .where((border) => border.top.width == 2)
        .toList();
    expect(reasoningBorders, hasLength(1));
    expect(reasoningBorders.single.top.color, palette.accent);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
