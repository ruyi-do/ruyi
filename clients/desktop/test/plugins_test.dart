import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/plugins/data/local_plugins_service.dart';
import 'package:ruyi_desktop/features/plugins/presentation/widgets/plugins_view.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

class _FakePluginsService extends LocalPluginsService {
  const _FakePluginsService({required this.skills});

  final List<SkillEntry> skills;

  @override
  Future<List<SkillEntry>> loadSkills({String workspaceRoot = ''}) async =>
      skills;

  @override
  Future<List<McpServerEntry>> loadMcpServers({String? configPath}) async =>
      const <McpServerEntry>[];
}

void main() {
  group('LocalPluginsService.parseSkillFrontmatter', () {
    test('parses folded block scalar description (academy-guide style)', () {
      const raw = '''---
name: academy-guide
description: >
  Stop and check this skill before finishing any reply
  to a question about Claude.

  Only recommend on a strong match.
license: Complete terms
---

# Guide
''';
      final parsed = LocalPluginsService.parseSkillFrontmatter(raw);
      expect(parsed.name, 'academy-guide');
      expect(
        parsed.description,
        'Stop and check this skill before finishing any reply to a question about Claude.\n\nOnly recommend on a strong match.',
      );
    });

    test('parses literal block scalar description', () {
      const raw = '''---
name: lit-skill
description: |-
  Line one
  Line two
---
Body
''';
      final parsed = LocalPluginsService.parseSkillFrontmatter(raw);
      expect(parsed.name, 'lit-skill');
      expect(parsed.description, 'Line one\nLine two');
    });

    test('parses single-line quoted and unquoted values', () {
      const raw = '''---
name: "my-skill"
description: 'It''s a clean skill'
---
Body
''';
      final parsed = LocalPluginsService.parseSkillFrontmatter(raw);
      expect(parsed.name, 'my-skill');
      expect(parsed.description, "It's a clean skill");
    });

    test('returns empty values when frontmatter is absent', () {
      final parsed = LocalPluginsService.parseSkillFrontmatter('# No header');
      expect(parsed.name, isEmpty);
      expect(parsed.description, isEmpty);
    });
  });

  testWidgets('PluginsView auto-selects first skill and fits 980x640', (tester) async {
    tester.view.physicalSize = const Size(980, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    const skills = <SkillEntry>[
      SkillEntry(
        name: 'academy-guide',
        description: 'Recommends Claude Academy courses.',
        sourceLabel: '~/.agents',
        directoryPath: '/tmp/academy-guide',
        skillFilePath: '/tmp/academy-guide/SKILL.md',
        content: '---\nname: academy-guide\ndescription: >\n  Recommends Claude Academy courses.\n---\n\n# Academy Guide\n\nHelpful text.',
      ),
      SkillEntry(
        name: 'ruyi-helper',
        description: 'Local workspace helper.',
        sourceLabel: '~/.ruyi',
        directoryPath: '/tmp/ruyi-helper',
        skillFilePath: '/tmp/ruyi-helper/SKILL.md',
        content: '---\nname: ruyi-helper\ndescription: Local workspace helper.\n---\n\n# Helper',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(useMaterial3: true).copyWith(
          extensions: const [RuyiPalette.light],
        ),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: PluginsView(
            workspaceRoot: '/tmp/ws',
            service: const _FakePluginsService(skills: skills),
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('子代理清单已接入 subagent.parallel 运行时'),
      findsOneWidget,
    );
    expect(find.text('academy-guide'), findsWidgets);
    expect(find.text('Academy Guide'), findsOneWidget);
    expect(find.text('>'), findsNothing);

    await tester.tap(find.text('源码'));
    await tester.pumpAndSettle();
    expect(find.textContaining('description: >'), findsOneWidget);

    await tester.tap(find.text('MCP'));
    await tester.pumpAndSettle();
    expect(find.text('添加服务'), findsWidgets);
  });

  testWidgets('PluginsView back button fits English label without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(980, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(useMaterial3: true).copyWith(
          extensions: const [RuyiPalette.light],
        ),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: PluginsView(
            workspaceRoot: '/tmp/ws',
            service: const _FakePluginsService(skills: <SkillEntry>[]),
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Back to workbench'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PluginsView dialogs dispose controllers safely across exit animations',
      (tester) async {
    tester.view.physicalSize = const Size(980, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    const skills = <SkillEntry>[
      SkillEntry(
        name: 'demo-skill',
        description: 'Demo description',
        sourceLabel: '~/.ruyi',
        directoryPath: '/tmp/demo-skill',
        skillFilePath: '/tmp/demo-skill/SKILL.md',
        content: '---\nname: demo-skill\ndescription: Demo description\n---\n\n# Demo',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: PluginsView(
            workspaceRoot: '/tmp/ws',
            service: const _FakePluginsService(skills: skills),
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Create skill dialog: open and dismiss across exit frames.
    await tester.tap(find.text('New Skill'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Edit skill dialog: open and dismiss across exit frames.
    await tester.tap(find.byTooltip('Edit skill'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // MCP editor dialog: open and dismiss across exit frames.
    await tester.tap(find.text('MCP'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Server').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
