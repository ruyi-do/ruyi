// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => 'Ruyi';

  @override
  String get menuFile => '文件';

  @override
  String get menuSession => '会话';

  @override
  String get newSession => '新建会话';

  @override
  String get newRealSession => '新建会话';

  @override
  String get newDryRunSession => '新建预演会话';

  @override
  String get openWorkspace => '打开工作区…';

  @override
  String get providerKeysMenu => '模型密钥…';

  @override
  String get preferencesMenu => '设置…';

  @override
  String get commandPaletteMenu => '命令面板…';

  @override
  String get compactContext => '压缩上下文';

  @override
  String get interruptTurn => '中断当前轮次';

  @override
  String get toggleSidebar => '切换侧边栏';

  @override
  String get toggleInspector => '切换右侧面板';

  @override
  String get hideSidebar => '隐藏侧边栏';

  @override
  String get showSidebar => '显示侧边栏';

  @override
  String get previousSession => '上一个会话';

  @override
  String get nextSession => '下一个会话';

  @override
  String get sessionActions => '会话操作';

  @override
  String get resume => '恢复内核';

  @override
  String get fork => '分叉';

  @override
  String get forkSession => '分叉会话';

  @override
  String get archive => '归档';

  @override
  String get unarchive => '取消归档';

  @override
  String get exportJsonl => '导出 JSONL…';

  @override
  String get exportOtlp => '导出 OTLP 链路…';

  @override
  String get revealInFinder => '在 Finder 中显示';

  @override
  String get deleteAction => '删除';

  @override
  String get cancel => '取消';

  @override
  String get saveAndReload => '保存并重载';

  @override
  String get saving => '保存中…';

  @override
  String get startingHost => '启动中…';

  @override
  String get disconnected => '未连接';

  @override
  String get localLabel => '本地';

  @override
  String get remoteLabel => '远程';

  @override
  String get offlineLabel => '离线';

  @override
  String get providerApiKeys => '模型 API 密钥';

  @override
  String get hostConnection => '宿主连接';

  @override
  String missingAuthBanner(String providerName) {
    return '尚未配置 $providerName 的 API 密钥，请在设置/模型密钥（~/.ruyi/auth.json）中配置或测试连接后再运行真实对话。';
  }

  @override
  String get configureKey => '配置密钥';

  @override
  String get search => '筛选会话';

  @override
  String get hideSearch => '收起筛选';

  @override
  String get filterSessionsHint => '筛选会话…';

  @override
  String get workspaces => '工作区';

  @override
  String get archived => '已归档';

  @override
  String get archivedOn => '已归档';

  @override
  String get noSessionsYet => '暂无会话';

  @override
  String get deleteSessionTitle => '删除会话？';

  @override
  String deleteSessionBody(String sessionId) {
    return '确定永久删除 $sessionId 及其 SQLite 事件日志吗？';
  }

  @override
  String get sessionsAndWorkspaces => '会话与工作区';

  @override
  String get overviewAndEnv => '概览与环境';

  @override
  String get diffAndSnapshots => '变更与快照';

  @override
  String get backgroundJobs => '后台任务';

  @override
  String get policyAndRules => '策略与规则';

  @override
  String pendingInteractionsTooltip(int count) {
    return '$count 项待处理审批或提问';
  }

  @override
  String get selectOrCreateSession => '选择或创建会话以开始';

  @override
  String get createSession => '创建会话';

  @override
  String filesChangedCount(int count) {
    return '$count 个文件变更';
  }

  @override
  String get jumpToLatest => '跳至最新';

  @override
  String get copy => '复制';

  @override
  String get thinking => '思考中…';

  @override
  String approvalRequired(String toolName, String action) {
    return '需要审批 · $toolName ($action)';
  }

  @override
  String saveRuleLabel(String action, String resource) {
    return '保存规则：$action $resource';
  }

  @override
  String get allowOnce => '允许一次';

  @override
  String get allowAlways => '始终允许';

  @override
  String get reject => '拒绝';

  @override
  String get customAnswerHint => '输入自定义回答…';

  @override
  String get submit => '提交';

  @override
  String get composerHint => '向 Ruyi 提问…（⌘Enter 发送）';

  @override
  String get quickActions => '快捷操作';

  @override
  String get presetAndPolicy => '模式与审批策略';

  @override
  String get promptDelivery => '消息投递方式';

  @override
  String get selectModel => '选择模型';

  @override
  String get stopTurn => '停止轮次';

  @override
  String get sendShortcut => '发送 (⌘Enter)';

  @override
  String turnsAndStepsTps(int turns, int steps, String tps) {
    return '$turns 轮 $steps 步 · $tps';
  }

  @override
  String tokensAndCache(String totalTokens, int cachePct) {
    return '累计 $totalTokens · 缓存 $cachePct%';
  }

  @override
  String get overviewTab => '概览';

  @override
  String get diffTab => 'Diff';

  @override
  String get jobsTab => '任务';

  @override
  String get policyTab => '策略';

  @override
  String get noActiveSession => '暂无活动会话';

  @override
  String runningTurn(int turn) {
    return '运行中 · 第 $turn 轮';
  }

  @override
  String turnAndStep(int turn, int step) {
    return '第 $turn 轮 · 第 $step 步';
  }

  @override
  String get createOrSelectHint => '请在左侧选择或创建会话以开始。';

  @override
  String get readyForInstruction => '已就绪，请输入下一步指令。';

  @override
  String get metricTurns => '轮次';

  @override
  String get metricTools => '工具';

  @override
  String get metricCache => '缓存';

  @override
  String get metricCost => '费用';

  @override
  String get environmentSection => '运行环境';

  @override
  String snapshotsCount(int count) {
    return '$count 个快照';
  }

  @override
  String get viewAll => '查看全部';

  @override
  String get noBackgroundJobs => '暂无后台任务';

  @override
  String get artifactsAndChanges => '产物与变更';

  @override
  String get openDiff => '打开 Diff';

  @override
  String get noFileDiffsYet => '暂未加载文件变更';

  @override
  String snapshotsRecordedHint(int count) {
    return '已记录 $count 个快照，可切换至 Diff 面板查看';
  }

  @override
  String get hostLogs => '宿主日志';

  @override
  String get stageUndo => '暂存撤销';

  @override
  String get commitRevert => '确认回滚';

  @override
  String get redoCancel => '取消回滚';

  @override
  String get snapshotsSection => '快照列表';

  @override
  String get noSnapshotsRecorded => '暂无快照记录';

  @override
  String get unifiedMode => '统一';

  @override
  String get splitMode => '分栏';

  @override
  String allFilesCount(int count) {
    return '全部 ($count)';
  }

  @override
  String get noFileDifferences => '（无文件差异）';

  @override
  String get outputAction => '输出';

  @override
  String get killAction => '终止';

  @override
  String get emptyOutput => '（暂无输出）';

  @override
  String get refreshOutput => '刷新输出';

  @override
  String get sendStdinHint => '向任务发送标准输入…';

  @override
  String get sendAction => '发送';

  @override
  String get approvalPolicySection => '审批策略';

  @override
  String get savedRulesSection => '已保存规则';

  @override
  String get noSavedRules => '暂无保存规则';

  @override
  String get removeRule => '移除规则';

  @override
  String get connectHostTitle => '连接宿主';

  @override
  String get hostUrlLabel => '宿主地址';

  @override
  String get bearerTokenLabel => 'Bearer 令牌（可选）';

  @override
  String get useManagedHost => '使用托管宿主';

  @override
  String get attachAction => '连接';

  @override
  String get providerKeysTitle => '模型密钥 (auth.json)';

  @override
  String get hideKey => '隐藏密钥';

  @override
  String get showKey => '显示密钥';

  @override
  String get keyConfiguredEnv => '已通过环境变量配置（可选覆盖）';

  @override
  String get keyOptionalLocal => '本地模型无需密钥';

  @override
  String get keyLeaveBlank => '留空以移除或使用环境变量';

  @override
  String get commandPaletteHint => '输入命令或搜索会话…';

  @override
  String get openOverviewCmd => '打开概览面板';

  @override
  String get openDiffCmd => '打开变更与快照';

  @override
  String get openJobsCmd => '打开后台任务';

  @override
  String get openPolicyCmd => '打开策略与规则';

  @override
  String get settingsTitle => '设置';

  @override
  String get themeSection => '主题外观';

  @override
  String get themeSystem => '跟随系统';

  @override
  String get themeLight => '浅色';

  @override
  String get themeDark => '深色';

  @override
  String get languageSection => '界面语言';

  @override
  String get languageSystem => '跟随系统';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageChinese => '简体中文';

  @override
  String get done => '完成';

  @override
  String get updatesSection => '版本更新';

  @override
  String currentVersionLabel(String version) {
    return '当前版本：$version';
  }

  @override
  String get checkForUpdates => '检查更新';

  @override
  String get checkForUpdatesCmd => '检查更新…';

  @override
  String get checkingForUpdates => '正在检查更新…';

  @override
  String get upToDate => '已是最新版本';

  @override
  String updateAvailable(String version) {
    return '发现新版本 $version';
  }

  @override
  String get downloadAndUpdate => '下载更新';

  @override
  String downloadingUpdate(int percent) {
    return '正在下载更新… $percent%';
  }

  @override
  String get verifyingUpdate => '正在校验完整性…';

  @override
  String get restartAndInstall => '重启并安装';

  @override
  String get installingUpdate => '正在启动更新程序…';

  @override
  String get openReleasePage => '打开版本页面';

  @override
  String get retryCheck => '重试';

  @override
  String updateFailed(String error) {
    return '检查更新失败：$error';
  }

  @override
  String get clearAction => '清空';

  @override
  String get hostOfflineKeysNotice =>
      '宿主当前离线。密钥将保存在本地 ~/.ruyi/auth.json，并在连接宿主后生效。';

  @override
  String get reasoningLabel => '思考';

  @override
  String get toolResultLabel => '结果';

  @override
  String get toolErrorLabel => '错误';

  @override
  String get requestFailed => '请求失败';

  @override
  String get approvalRequested => '请求审批';

  @override
  String get presetBuild => '模式：build（构建）';

  @override
  String get presetPlan => '模式：plan（规划）';

  @override
  String get approvalAsk => '审批：询问';

  @override
  String get approvalNever => '审批：从不';

  @override
  String get policyAsk => '询问';

  @override
  String get policyNever => '从不';

  @override
  String policyDigestLabel(String digest) {
    return '摘要：$digest';
  }

  @override
  String get copySessionId => '复制会话 ID';

  @override
  String get sessionIdCopied => '已复制会话 ID';

  @override
  String get noMatchingSessions => '未找到匹配的会话';

  @override
  String get justNow => '刚刚';

  @override
  String minutesAgo(int count) {
    return '$count分钟前';
  }

  @override
  String hoursAgo(int count) {
    return '$count小时前';
  }

  @override
  String daysAgo(int count) {
    return '$count天前';
  }

  @override
  String get pluginsTitle => '插件';

  @override
  String get skillsTab => 'Skills';

  @override
  String get mcpTab => 'MCP';

  @override
  String get newSkill => '新建 Skill';

  @override
  String get addMcpServer => '添加服务';

  @override
  String get searchPluginsHint => '搜索 Skill 或 MCP 服务…';

  @override
  String get noSkillsFound => '未发现本地 Skill';

  @override
  String get noMcpServersConfigured => '尚未配置 MCP 服务';

  @override
  String get skillNameLabel => 'Skill 名称';

  @override
  String get skillDescLabel => '描述';

  @override
  String get skillScopeWorkspace => '当前工作区';

  @override
  String get skillScopeGlobal => '全局';

  @override
  String get mcpNameLabel => '服务名称';

  @override
  String get mcpCommandLabel => '启动命令';

  @override
  String get mcpArgsLabel => '参数（空格分隔）';

  @override
  String get mcpUrlLabel => '服务地址 (URL)';

  @override
  String get mcpTransportStdio => 'stdio';

  @override
  String get mcpTransportHttp => 'http';

  @override
  String get createAction => '创建';

  @override
  String get saveAction => '保存';

  @override
  String get editAction => '编辑';

  @override
  String get refreshAction => '刷新';

  @override
  String get mcpConfigHint => '配置保存于 ~/.ruyi/mcp.json';

  @override
  String get providersSection => '模型接入';

  @override
  String get providersDialogSubtitle =>
      '支持 DeepSeek 官方、Magpie 本地网关及 OpenAI 兼容的自定义网关，密钥保存在 ~/.ruyi/auth.json';

  @override
  String get providerDeepSeekTitle => 'DeepSeek 官方';

  @override
  String get providerDeepSeekDesc =>
      '官方直连 API，内置 deepseek-flash / deepseek-chat / deepseek-v4-pro';

  @override
  String get providerMagpieTitle => 'Magpie 本地网关';

  @override
  String get providerMagpieDesc => 'OpenAI 兼容本地网关，自动从 /v1/models 同步可用模型';

  @override
  String get apiKeyLabel => 'API 密钥';

  @override
  String get magpieKeyOptionalLabel => '网关密钥（可选）';

  @override
  String get magpieKeyOptionalHint => '本地默认无需填写，如开启鉴权请填入 Bearer Key';

  @override
  String get providerStatusConfigured => '已配置';

  @override
  String get providerStatusUnconfigured => '未配置';

  @override
  String get providerStatusLocalOptional => '本地免密';

  @override
  String get providerStatusEnv => '环境变量';

  @override
  String get providerStatusAuthFile => '已保存密钥';

  @override
  String providerModelsCount(int count) {
    return '$count 个模型';
  }

  @override
  String get syncModels => '同步模型';

  @override
  String get syncingModels => '同步中…';

  @override
  String syncModelsDone(int count) {
    return '已同步 $count 个模型';
  }

  @override
  String get syncModelsEmpty => '未检测到可用模型，请确认 Magpie 已启动';

  @override
  String get retry => '重试';

  @override
  String get rename => '重命名';

  @override
  String get copied => '已复制到剪贴板';

  @override
  String get openInEditor => '在编辑器中打开';

  @override
  String get close => '关闭';

  @override
  String get save => '保存';

  @override
  String get delete => '删除';

  @override
  String get testConnection => '测试连接';

  @override
  String get modeReal => '执行';

  @override
  String get modeDryRun => '预演';

  @override
  String get modeReplay => '回放';

  @override
  String get forkAtMessage => '从此处分叉';

  @override
  String get rollbackToHere => '回滚到此处';

  @override
  String get kernelMissingTitle => '内核未连接';

  @override
  String get kernelMissingBody => '内核二进制不可用，恢复前无法执行提示词。';

  @override
  String get dataManagement => '数据管理';

  @override
  String get clearUnusedBlobs => '清理无用缓存';

  @override
  String get updateChannel => '更新通道';

  @override
  String get confirmDeleteTitle => '确认删除';

  @override
  String get uiFeedbackConfirm => '确认';

  @override
  String get providerAuthDlgHostClientIsNotConfigured => '宿主客户端未配置';

  @override
  String get providerAuthDlgOfficialAnthropicMessagesApiClaud =>
      'Anthropic 官方 Messages API（Claude 系列模型）。';

  @override
  String get connectHostDlgEnterAValidHttpOr => '请输入有效的 http:// 或 https:// 地址';

  @override
  String get connectHostDlgAttachToAnAlreadyRunning =>
      '连接到已启动的本地或远程 ruyi-host 守护进程。';

  @override
  String get connectHostDlgShowToken => '显示令牌';

  @override
  String get connectHostDlgHideToken => '隐藏令牌';

  @override
  String get connectHostDlgCopyLogs => '复制日志';

  @override
  String get pluginsViewMcpRuntimeReloaded => '已重载 MCP 运行时';

  @override
  String get pluginsViewReloadFailed => '重载失败';

  @override
  String get pluginsViewMcpReloadFailed => 'MCP 重载失败';

  @override
  String get pluginsViewConnectionFailed => '连接失败';

  @override
  String get pluginsViewHostApiIsNotConnected => '宿主 API 未连接';

  @override
  String get pluginsViewDeleteSkill => '删除技能？';

  @override
  String pluginsViewThisRemovesRuyiSkillsOnly(String sName) {
    return '将删除 ~/.ruyi/skills/$sName。此处仅允许删除 ~/.ruyi 下的用户技能。';
  }

  @override
  String get pluginsViewDeleteMcpServer => '删除 MCP 服务器？';

  @override
  String pluginsViewRemoveFromRuyiMcpJson(String entryName) {
    return '将从 ~/.ruyi/mcp.json 移除“$entryName”。重载后会话将不再可用其工具。';
  }

  @override
  String get pluginsViewFilterSkills => '搜索 Skill…';

  @override
  String get pluginsViewFilterMcpServers => '搜索 MCP 服务…';

  @override
  String get pluginsViewBackToWorkbench => '返回工作台';

  @override
  String get pluginsViewClearSearch => '清除搜索';

  @override
  String get pluginsViewReloadMcpRuntime => '重载 MCP 运行时';

  @override
  String get pluginsViewExtensionsHookSkillRuntimeEnabled =>
      '扩展：hook / skill 运行时已启用，tool / agent 仅配置校验预览；子代理清单已接入 subagent.parallel 运行时；内核内置 subagent 工具仍使用固定模板';

  @override
  String get pluginsViewAll => '全部';

  @override
  String get pluginsViewSelectASkillToInspect => '选择左侧技能以查看详情';

  @override
  String get pluginsViewEditSkill => '编辑技能';

  @override
  String get pluginsViewPathCopied => '已复制路径';

  @override
  String get pluginsViewPreview => '预览';

  @override
  String get pluginsViewSource => '源码';

  @override
  String get pluginsViewMcpRuntimeIsNotAttached =>
      'MCP 运行时尚未挂载。配置已保存到 ~/.ruyi/mcp.json，宿主启动 MCP 运行时后生效。';

  @override
  String pluginsViewConnectedTools(String count) {
    return '连接成功 · $count 个工具';
  }

  @override
  String get pluginsViewConnecting => '连接中';

  @override
  String get pluginsViewError => '错误';

  @override
  String get pluginsViewDisabled => '已停用';

  @override
  String get pluginsViewNotAttached => '未挂载';

  @override
  String get pluginsViewInstructionsMarkdown => '指令（Markdown）';

  @override
  String get customProviderDlgProviderIdMustStartWith =>
      '供应商 ID 需以小写字母或数字开头，仅限 a-z、0-9、-、_。';

  @override
  String get customProviderDlgBaseUrlMustBeA =>
      'Base URL 必须是有效的 http:// 或 https:// 地址。';

  @override
  String get customProviderDlgHostDaemonIsNotConnected => '主机服务未连接。';

  @override
  String get customProviderDlgEditProvider => '编辑供应商';

  @override
  String get customProviderDlgAddCustomProvider => '添加自定义供应商';

  @override
  String get customProviderDlgProviderId => '供应商 ID';

  @override
  String get customProviderDlgDisplayName => '显示名称';

  @override
  String get customProviderDlgBaseUrl => 'Base URL';

  @override
  String get customProviderDlgProtocol => '协议';

  @override
  String get customProviderDlgThinkingFormat => '思考格式';

  @override
  String get customProviderDlgNone => '无';

  @override
  String get customProviderDlgDeepseekObject => 'DeepSeek 对象';

  @override
  String get customProviderDlgApiKey => 'API Key';

  @override
  String get customProviderDlgLeaveBlankToKeepExisting => '留空保留现有密钥';

  @override
  String get customProviderDlgAuthOptionalLocalEndpoint => '无需鉴权（本地端点）';

  @override
  String get customProviderDlgModelsIdOrIdName => '模型列表（id 或 id:名称，逗号或换行分隔）';

  @override
  String get customProviderDlgTesting => '测试中...';

  @override
  String get customProviderDlgTest => '测试连接';

  @override
  String get customProviderDlgSaving => '保存中...';

  @override
  String get extExtensionSaved => '扩展已保存';

  @override
  String get extDeleteExtension => '删除扩展？';

  @override
  String extThisRemovesRuyiExtensionsJson(String entryId) {
    return '将立即移除 ~/.ruyi/extensions/$entryId.json。';
  }

  @override
  String get extConnectToTheHostTo => '连接宿主后即可管理 ~/.ruyi/extensions 中的用户级扩展清单。';

  @override
  String get extCouldNotLoadExtensions => '无法读取扩展清单';

  @override
  String get extManageUserManifestsForHooks =>
      '管理用户级 hook、skill、tool 与 agent 清单；工作区 .ruyi/extensions 中的条目在此只读展示。';

  @override
  String get extReload => '刷新';

  @override
  String get extAddExtension => '添加扩展';

  @override
  String get extEnableAll => '全部启用';

  @override
  String get extDisableAll => '全部禁用';

  @override
  String get extNoExtensionManifests => '尚未配置扩展';

  @override
  String get extHookAndSkillManifestsTake =>
      'hook 与 skill 清单保存后立即生效；tool 与 agent 清单目前仅做校验预览。';

  @override
  String extNoExtensions(String kindFilter) {
    return '没有 $kindFilter 类型的扩展';
  }

  @override
  String get extSubagentManifests => '子代理清单';

  @override
  String get extReadOnlyListOfRuyi =>
      '只读展示 ~/.ruyi/subagents 与工作区 .ruyi/subagents 中由 subagent.parallel 解析的清单；内核内置 subagent 工具仍使用固定模板。';

  @override
  String get extCouldNotLoadSubagentManifests => '无法读取子代理清单';

  @override
  String get extNoSubagentManifestsAddJson =>
      '尚未配置子代理清单；可在 ~/.ruyi/subagents 或 <workspace>/.ruyi/subagents 下添加 JSON 文件。';

  @override
  String get extEditExtension => '编辑扩展';

  @override
  String get extDeleteExtension2 => '删除扩展';

  @override
  String get extModeDefaultTools => '按模式默认工具';

  @override
  String get extDefaultModel => '默认模型';

  @override
  String extSteps(String maxSteps) {
    return '上限 $maxSteps 步';
  }

  @override
  String get extDefaultStepLimit => '默认步数上限';

  @override
  String get extReadOnly => '只读';

  @override
  String get extReadWrite => '可读写';

  @override
  String get extIdMustMatchAZa => 'ID 必须匹配 ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}\$';

  @override
  String get extNameMustNotBeEmpty => '名称不能为空';

  @override
  String get extHookCommandMustNotBe => 'Hook 命令不能为空';

  @override
  String get extSkillPathMustNotBe => 'Skill 路径不能为空';

  @override
  String get extId => 'ID';

  @override
  String get extVersion => '版本';

  @override
  String get extName => '名称';

  @override
  String get extKind => '类型';

  @override
  String get extEnabled => '启用';

  @override
  String get extSkillDirectoryRelativeToManifest => 'Skill 目录（相对清单目录）';

  @override
  String get extTheDirectoryMustStayInside =>
      '目录必须位于 ~/.ruyi/extensions 内并包含 SKILL.md。';

  @override
  String get extEvent => '事件';

  @override
  String get extPretoolBeforeTool => 'preTool · 调用前';

  @override
  String get extPosttoolAfterTool => 'postTool · 调用后';

  @override
  String get extUserpromptsubmitBeforePrompt => 'userPromptSubmit · 提交提示词前';

  @override
  String get extStopAfterTurn => 'stop · 回合结束后';

  @override
  String get extPrellmBeforeModelCall => 'preLLM · 模型调用前';

  @override
  String get extPostllmAfterModelCall => 'postLLM · 模型调用后';

  @override
  String get extToolsAllSupportedToolsNone => '工具 · 全部支持的工具（未选择）';

  @override
  String get extCommand => '命令';

  @override
  String get extCapabilities => '能力';

  @override
  String get extLimitsOptional => '限制（可选）';

  @override
  String get hooksHookSaved => 'Hook 已保存';

  @override
  String get hooksExtensionHookUpdated => '扩展 Hook 已更新';

  @override
  String get hooksDeleteHook => '删除 Hook？';

  @override
  String get hooksThisRemovesTheHookFrom => '将立即从 ~/.ruyi/hooks.json 移除该 Hook。';

  @override
  String get hooksRuntimeStatisticsWillAppearHere =>
      '首次触发 Hook 后，这里会显示运行统计（仅统计当前宿主进程）。';

  @override
  String get hooksConnectToTheHostTo =>
      '连接宿主后即可管理 ~/.ruyi/hooks.json 中的生命周期 Hook。';

  @override
  String get hooksCouldNotLoadHooksJson => '无法读取 hooks.json';

  @override
  String get hooksNoHooksConfigured => '尚未配置任何 Hook';

  @override
  String get hooksCreateAHookToIntercept =>
      '创建 Hook，用于拦截提示词、补充工具调用结果或阻止回合提前结束。';

  @override
  String get hooksNewHook => '新建 Hook';

  @override
  String get hooksBrowseExtensions => '浏览扩展';

  @override
  String get hooksShellCommandsRunBeforeOr =>
      '在工具调用前后执行 Shell 命令；优先级数值越大越先执行，未选择工具表示对全部工具生效。';

  @override
  String get hooksExtensionHooks => '扩展 Hook';

  @override
  String get hooksHookKindManifestsFromRuyi =>
      '来自 ~/.ruyi/extensions（可在此启停）与工作区 .ruyi/extensions（只读）的 Hook 类型扩展清单。';

  @override
  String hooksRunsOkNonZeroErrors(
    String total,
    String ok,
    String nonZero,
    String errors,
  ) {
    return '$total 次执行 · 成功 $ok · 非零退出 $nonZero · 错误 $errors';
  }

  @override
  String get hooksRuntimeStatistics => '运行统计';

  @override
  String get hooksInMemoryCountersSinceHost => '仅统计当前宿主进程，重启后清零。';

  @override
  String hooksIssues(String event, String total, String issues) {
    return '$event ×$total · $issues 个异常';
  }

  @override
  String get hooksAllTools => '全部工具';

  @override
  String get hooksEditHook => '编辑 Hook';

  @override
  String get hooksDeleteHook2 => '删除 Hook';

  @override
  String get hooksReadOnly => '只读';

  @override
  String get hooksEnabled => '已启用';

  @override
  String get hooksDisabled => '已停用';

  @override
  String get hooksPriority => '优先级';

  @override
  String get hooksToolsAllToolsNoneSelected => '工具 · 全部工具（未选择）';

  @override
  String get hooksCommandMustNotBeEmpty => '命令不能为空';

  @override
  String get schedulesScheduleSaved => '定时任务已保存';

  @override
  String get schedulesScheduleStarted => '定时任务已触发';

  @override
  String schedulesStartedSession(String sessionId) {
    return '已创建会话 $sessionId';
  }

  @override
  String get schedulesDeleteSchedule => '删除定时任务？';

  @override
  String get schedulesThisRemovesTheScheduleImmediately =>
      '将立即删除该定时任务，已创建的会话不会被删除。';

  @override
  String get schedulesConnectToTheHostTo =>
      '连接宿主后即可管理 ~/.ruyi/schedules.json 中的定时任务。';

  @override
  String get schedulesCouldNotLoadSchedules => '无法读取定时任务';

  @override
  String get schedulesCronSchedulesCreateANew =>
      '定时任务在 ruyi-host 运行期间按 cron 创建新会话并投递提示词。';

  @override
  String get schedulesAddSchedule => '添加定时任务';

  @override
  String get schedulesNoScheduledTasks => '尚未配置定时任务';

  @override
  String get schedulesAddACronScheduleTo => '添加 cron 计划，让重复工作在指定时间自动开始。';

  @override
  String get schedulesUntitledSchedule => '未命名任务';

  @override
  String get schedulesDefaultWorkspace => '默认工作区';

  @override
  String schedulesNext(String next) {
    return '下次 $next';
  }

  @override
  String get schedulesPaused => '已暂停';

  @override
  String schedulesLast(String last) {
    return '上次 $last';
  }

  @override
  String schedulesZone(String trim) {
    return '时区 $trim';
  }

  @override
  String get schedulesRunNow => '立即运行';

  @override
  String get schedulesEditSchedule => '编辑定时任务';

  @override
  String get schedulesDeleteSchedule2 => '删除定时任务';

  @override
  String get schedulesCronMustNotBeEmpty => 'Cron 不能为空';

  @override
  String get schedulesPromptMustNotBeEmpty => '提示词不能为空';

  @override
  String get schedulesWorkspaceRootMustBeAn => '工作区根目录必须是绝对路径';

  @override
  String get schedulesNameOptional => '名称（可选）';

  @override
  String get schedulesWeekdayStandupSummary => '每日站会摘要';

  @override
  String get schedulesCronMinuteHourDayMonth => 'Cron（分 时 日 月 周）';

  @override
  String get schedulesTimezoneOptionalIanaName => '时区（可选 IANA 名称）';

  @override
  String get schedulesCronIsEvaluatedInThis => 'Cron 按该时区计算；留空表示使用宿主本地时区。';

  @override
  String get schedulesWorkspaceRootOptionalAbsolutePath => '工作区根目录（可选绝对路径）';

  @override
  String get schedulesLeaveEmptyToUseThe => '留空表示使用宿主默认工作区。';

  @override
  String get schedulesPrompt => '提示词';

  @override
  String get settingsdlgGeneral => '通用';

  @override
  String get settingsdlgAppearance => '外观';

  @override
  String get settingsdlgExtensions => '扩展';

  @override
  String get settingsdlgHook => 'Hook';

  @override
  String get settingsdlgSchedules => '定时任务';

  @override
  String get settingsdlgChangesAreSavedAutomatically => '更改会自动保存';

  @override
  String get settingsdlgStable => '稳定版';

  @override
  String get settingsdlgPreview => '预览版';

  @override
  String get settingsdlgHostIsNotConfigured => '宿主未配置';

  @override
  String get settingsdlgUnusedCacheFilesUnderRuyi =>
      '将删除 ~/.ruyi/blobs 下不再被任何事件引用的缓存文件，不会修改会话事件记录。';

  @override
  String settingsdlgDeletedUnusedCacheFiles(String count) {
    return '已清理 $count 个无用缓存文件';
  }

  @override
  String get settingsdlgDiagnosticsCopiedNoSecretsIncluded => '已复制诊断报告（不含密钥）';

  @override
  String get settingsdlgRunHealthCheck => '环境自检';

  @override
  String get settingsdlgCopyDiagnostics => '复制诊断报告';

  @override
  String get settingsdlgNoFailuresRecorded => '暂无失败记录';

  @override
  String settingsdlgAllTrackedHealthy(String entriesLength) {
    return '已追踪 $entriesLength 个模型均正常';
  }

  @override
  String settingsdlgDegraded(String degradedLength, String entriesLength) {
    return '$degradedLength/$entriesLength 个模型异常';
  }

  @override
  String get settingsdlgProviders => '模型路由';

  @override
  String get settingsdlgAddProvider => '添加供应商';

  @override
  String get settingsdlgEditProvider => '编辑供应商';

  @override
  String get settingsdlgUseRrggbbFormat => '请输入 #RRGGBB 格式';

  @override
  String get settingsdlgThemeJsonCopiedToClipboard => '已复制主题 JSON 到剪贴板';

  @override
  String get settingsdlgThemeImported => '主题已导入';

  @override
  String settingsdlgInvalidJson(String eMessage) {
    return 'JSON 无效：$eMessage';
  }

  @override
  String get settingsdlgContrast => '对比度';

  @override
  String get settingsdlgStrongerBordersAndHigherText => '更清晰的边框与更高的文字对比度';

  @override
  String get settingsdlgStandard => '标准';

  @override
  String get settingsdlgHigh => '高对比';

  @override
  String get settingsdlgReduceMotion => '减少动态效果';

  @override
  String get settingsdlgDisableNonEssentialAnimationsAnd => '禁用非必要的动画与页面切换过渡';

  @override
  String get settingsdlgAccentColor => '强调色';

  @override
  String get settingsdlgCustomHex => '自定义色值';

  @override
  String get settingsdlgApply => '应用';

  @override
  String get settingsdlgUiFont => '界面字体';

  @override
  String get settingsdlgSystemDefault => '系统默认';

  @override
  String get settingsdlgCodeFont => '代码字体';

  @override
  String get settingsdlgCodeFontSize => '代码字号';

  @override
  String get settingsdlgDecrease => '减小';

  @override
  String get settingsdlgIncrease => '增大';

  @override
  String get settingsdlgImportJson => '导入 JSON';

  @override
  String get settingsdlgExportJson => '导出 JSON';

  @override
  String get settingsdlgResetDefaults => '恢复默认';

  @override
  String get settingsdlgPrimary => '主按钮';

  @override
  String get settingsdlgShapeTheNextStep => '一起推进下一步';

  @override
  String get settingsdlgReadyWhenYouAreHere => '已准备好，这是接下来的计划。';

  @override
  String get settingsdlgImportThemeJson => '导入主题 JSON';

  @override
  String get settingsdlgImport => '导入';

  @override
  String get wbPageWindowIsTooNarrowTo => '窗口过窄，暂无法展开左侧边栏';

  @override
  String get wbPageHostIsNotConnected => '宿主未连接';

  @override
  String get wbPageWindow => '窗口';

  @override
  String get wbPageResizeSidebar => '调整侧栏宽度';

  @override
  String get wbPageResizeInspector => '调整检查器宽度';

  @override
  String get cmddlgActions => '操作';

  @override
  String get cmddlgNewReplaySession => '新建回放会话';

  @override
  String get cmddlgOpenFiles => '打开文件';

  @override
  String get cmddlgOpenBrowser => '打开浏览器';

  @override
  String get cmddlgExportSessionAsMarkdownReport => '导出会话为 Markdown 报告';

  @override
  String get cmddlgSessions => '会话';

  @override
  String get cmddlgUntitledSession => '未命名会话';

  @override
  String get cmddlgSkills => '技能';

  @override
  String get cmddlgFiles => '文件';

  @override
  String get cmddlgMessages => '消息命中';

  @override
  String get cmddlgMessageResult => '消息命中';

  @override
  String get cmddlgUser => '用户';

  @override
  String get cmddlgAssistant => '助手';

  @override
  String get cmddlgTitles => '标题';

  @override
  String get cmddlgNoMatchingCommands => '没有匹配的命令';

  @override
  String get cmddlgLoadingMessages => '正在加载消息…';

  @override
  String get cmddlgLoadMoreMessages => '加载更多消息';

  @override
  String get cmddlgSelectOpenEscClose => '↑↓ 选择 · ⏎ 打开 · esc 关闭';

  @override
  String cmddlgResults(String entriesLength) {
    return '$entriesLength 项结果';
  }

  @override
  String get cmpSwitchPresetToPlanMode => '切换到计划模式';

  @override
  String get cmpSwitchPresetToBuildMode => '切换到构建模式';

  @override
  String get cmpCompactConversationContext => '压缩会话上下文';

  @override
  String get cmpCreateADryRunSession => '创建预演会话';

  @override
  String get cmpCreateAReplaySession => '创建回放会话';

  @override
  String get cmpCreateANewSession => '新建会话';

  @override
  String get cmpSkill => '技能';

  @override
  String cmpAttachmentSkipped(String name, String reason) {
    return '附件“$name”已跳过：$reason';
  }

  @override
  String cmpUnsupportedType(String mime) {
    return '不支持的文件类型 $mime';
  }

  @override
  String get cmpExceeds10MbLimit => '超过 10 MB 上限';

  @override
  String get cmpUnableToOpenFilePicker => '无法打开文件选择器';

  @override
  String get cmpSendFailedDraftRestored => '发送失败，已恢复输入草稿';

  @override
  String get cmpNoMatchingWorkspaceFiles => '没有匹配的工作区文件';

  @override
  String get cmpNewReplaySession => '新建回放会话';

  @override
  String get cmpAttachFiles => '添加附件…';

  @override
  String get cmpMode => '模式';

  @override
  String get cmpBuild => '构建';

  @override
  String get cmpEditFilesAndRunTools => '编辑文件并执行工具';

  @override
  String get cmpPlan => '规划';

  @override
  String get cmpReadOnlyPlanningMode => '只读分析与规划方案';

  @override
  String get cmpApproval => '审批策略';

  @override
  String get cmpAsk => '需确认';

  @override
  String get cmpConfirmBeforeSensitiveOps => '敏感操作前先询问确认';

  @override
  String get cmpNeverAskDeny => '自动拒绝';

  @override
  String get cmpApprovalRequiredActionsAreRejected => '需审批的操作会直接拒绝，不弹窗';

  @override
  String get cmpDeny => '自动拒绝';

  @override
  String get cmpDelivery => '发送方式';

  @override
  String get cmpSteer => '即时插入';

  @override
  String get cmpInterruptAndGuideNow => '立即插入当前运行轮次';

  @override
  String get cmpQueue => '排队';

  @override
  String get cmpWaitForCurrentTurnTo => '等当前轮次完成后发送';

  @override
  String get cmpReasoningEffortHigherIsSlower => '推理强度：越高越慢，通常更稳定';

  @override
  String get cmpReasoningEffort => '推理强度';

  @override
  String get cmpAuto => '自动';

  @override
  String get cmpModelDefault => '按模型默认';

  @override
  String get cmpOff => '关闭';

  @override
  String get cmpFastestReply => '最快响应';

  @override
  String get cmpLow => '低';

  @override
  String get cmpLightThinking => '轻量思考';

  @override
  String get cmpMedium => '中';

  @override
  String get cmpBalancedDepth => '均衡推理';

  @override
  String get cmpHigh => '高';

  @override
  String get cmpDeepReasoning => '深度思考';

  @override
  String get cmpMax => '最高';

  @override
  String get cmpMaximumBudget => '最大预算';

  @override
  String cmpReasoning(String valueLabel) {
    return '推理：$valueLabel';
  }

  @override
  String get cmpSwitchWorkspace => '切换工作区';

  @override
  String cmpContextWindowLimitTok(String contextLimit) {
    return '上下文窗口上限：$contextLimit tok';
  }

  @override
  String cmpTotalCacheNA(String totalTokensText) {
    return '累计 $totalTokensText · 缓存未上报';
  }

  @override
  String get cmpctrlStartingHost => '正在启动宿主…';

  @override
  String get cmpctrlStartingLocalHost => '正在启动本地宿主';

  @override
  String cmpctrlResponseTimeout(String endpointLabel) {
    return '$endpointLabel · 响应超时';
  }

  @override
  String cmpctrlConnectionIssue(String endpointLabel) {
    return '$endpointLabel · 连接异常';
  }

  @override
  String get cmpctrlLocalConnected => '本地 · 已连接';

  @override
  String get cmpctrlHostConnection => '宿主连接';

  @override
  String get cmpctrlHostOffline => '宿主离线';

  @override
  String get cmpPickersNoConfiguredModelsAddA => '暂无已配置密钥的模型，请先在设置中配置模型密钥。';

  @override
  String get cmpPickersContextDetails => '上下文详情';

  @override
  String cmpPickersContext(String usagePct) {
    return '上下文 $usagePct%';
  }

  @override
  String get contextBreakdownDlgContextBreakdown => '上下文详情';

  @override
  String get contextBreakdownDlgCurrentWindow => '当前窗口';

  @override
  String get contextBreakdownDlgUsedInWindow => '当前窗口已用';

  @override
  String get contextBreakdownDlgRemainingWindow => '剩余窗口';

  @override
  String get contextBreakdownDlgSessionCumulative => '会话累计';

  @override
  String get contextBreakdownDlgCacheRead => '缓存读取';

  @override
  String get contextBreakdownDlgCacheWrite => '缓存写入';

  @override
  String get contextBreakdownDlgFreshInput => '新增输入';

  @override
  String get contextBreakdownDlgModelOutput => '模型输出';

  @override
  String get contextBreakdownDlgCost => '总费用';

  @override
  String get contextBreakdownDlgCacheHit => '缓存命中';

  @override
  String get contextBreakdownDlgCompactions => '压缩次数';

  @override
  String get contextBreakdownDlgSeriesStarts => '系列冷启动';

  @override
  String get contextBreakdownDlgToolCalls => '工具调用';

  @override
  String get contextBreakdownDlgEnabledSkills => '已启用技能';

  @override
  String get filePreviewDlgNoFilePathAvailable => '没有可用的文件路径';

  @override
  String get filePreviewDlgFileNotFoundOnDisk => '磁盘上不存在该文件';

  @override
  String get filePreviewDlgTruncatedForPreview => '预览已截断';

  @override
  String get filePreviewDlgReferenceAddedToComposer => '已把引用添加到输入框';

  @override
  String get filePreviewDlgAddToChat => '添加到对话';

  @override
  String get filePreviewDlgUnableToDecodeImage => '无法解码图片';

  @override
  String get filePreviewDlgPdfHtmlPreviewsOpenIn => 'PDF/HTML 将在系统默认应用中打开预览。';

  @override
  String get filePreviewDlgEmptyTable => '空表格';

  @override
  String get filesTabNewFolder => '新建文件夹';

  @override
  String get filesTabNewFile => '新建文件';

  @override
  String get filesTabRenameMove => '重命名 / 移动';

  @override
  String filesTabDelete(String relPath) {
    return '删除“$relPath”？';
  }

  @override
  String get filesTabThisPermanentlyRemovesTheFile => '这将从工作区永久删除该文件或文件夹。';

  @override
  String get filesTabFilterFiles => '筛选文件…';

  @override
  String get filesTabOpenAWorkspaceFirst => '请先打开工作区';

  @override
  String get filesTabNoMatchingFiles => '没有匹配的文件';

  @override
  String get filesTabChooseAProjectFolderTo => '选择一个项目目录以浏览和编辑文件。';

  @override
  String get filesTabTryADifferentFilterKeyword => '换个筛选关键词或点击刷新。';

  @override
  String get filesTabAddReference => '添加 @ 引用';

  @override
  String get filesTabCommitWorkspaceChanges => '提交工作区更改';

  @override
  String get filesTabStagesAndCommitsAllUncommitted =>
      '将暂存并提交此会话工作区内的全部未提交改动；请先用「未提交」Diff 审查。';

  @override
  String get filesTabCommitMessage => '提交信息';

  @override
  String get filesTabCommit => '提交';

  @override
  String get jobsTabBackgroundJobsAndTheirOutput => '后台任务会在这里显示输出与状态。';

  @override
  String get jobsTabRunning => '运行中';

  @override
  String get jobsTabExited => '已结束';

  @override
  String get jobsTabKilled => '已终止';

  @override
  String get jobsTabNewline => '↵ 换行';

  @override
  String get reviewTabReviewComment => '评审评论';

  @override
  String get reviewTabDescribeTheIssueOrFollow => '描述问题或后续动作…';

  @override
  String get reviewTabReviewCommentSaved => '评审评论已保存';

  @override
  String get reviewTabCommentAddedToComposer => '评论已添加到输入框';

  @override
  String get reviewTabReviewComments => '评审意见：\n';

  @override
  String reviewTabReviewCommentsAddedToComposer(String commentsLength) {
    return '已将 $commentsLength 条评审意见添加到输入框';
  }

  @override
  String get reviewTabRevertThisFile => '回滚该文件？';

  @override
  String reviewTabStagesARevertOfTo(String path, String arg2) {
    return '将把“$path”暂存回滚到快照 $arg2，其他文件保持不变；提交前可以取消。';
  }

  @override
  String get reviewTabStageFileRevert => '暂存回滚';

  @override
  String get reviewTabMergeWorktreeBack => '合并 Worktree 回基线？';

  @override
  String reviewTabMergeIntoInTheMain(
    String wtBranch,
    String base,
    String repoRoot,
  ) {
    return '将分支 $wtBranch 合并回 $base（主仓库：$repoRoot）。主仓库需干净且位于 $base；有冲突会在改动前被拒绝。';
  }

  @override
  String get reviewTabMerge => '合并';

  @override
  String get reviewTabNoFilesChangedInThis => '本轮未修改任何文件';

  @override
  String get reviewTabNoFileChangesInThis => '本会话暂无文件变更';

  @override
  String get reviewTabNoUncommittedChanges => '工作区没有未提交变更';

  @override
  String get reviewTabSwitchScopeAboveOrReview => '可切换上方范围，或查看其他范围的改动。';

  @override
  String reviewTabViewUncommitted(String worktreeDirtyCount) {
    return '查看未提交变更 ($worktreeDirtyCount)';
  }

  @override
  String get reviewTabAddCommentToChat => '把评论加入对话';

  @override
  String get reviewTabNoUncommittedChangesToCommit => '没有可提交的未提交改动';

  @override
  String get reviewTabCommitChanges => '提交更改';

  @override
  String get reviewTabThisTurn => '本轮';

  @override
  String get reviewTabSession => '本会话';

  @override
  String get reviewTabUncommitted => '未提交';

  @override
  String get reviewTabSnapshotHistory => '快照历史';

  @override
  String get reviewTabNoSnapshots => '暂无快照';

  @override
  String get reviewTabSnapshotIdCopied => '已复制快照 ID';

  @override
  String get reviewTabWidenThePanel560pxTo => '拉宽面板（≥ 560px）以使用分栏对比';

  @override
  String get reviewTabDiffOutputWasTruncated1 =>
      'Diff 输出已截断（上限 1 MB）。请在编辑器中查看其余内容或缩小范围。';

  @override
  String reviewTabUntrackedFiles(String untrackedpathsLength) {
    return '未跟踪文件（$untrackedpathsLength）';
  }

  @override
  String get reviewTabSendToChat => '发送到对话';

  @override
  String get reviewTabFileActions => '文件操作';

  @override
  String get reviewTabRevertFileToSnapshot => '回滚该文件到快照';

  @override
  String get reviewTabCopyFileDiff => '复制文件 Diff';

  @override
  String get reviewTabAddReviewComment => '添加评审评论';

  @override
  String get reviewTabPreviewFile => '预览文件';

  @override
  String get reviewTabFileDiffCopied => '已复制文件 Diff';

  @override
  String get inspFileViewerFileNotFoundOnDisk => '磁盘上未找到该文件';

  @override
  String get inspFileViewerDiscardUnsavedChanges => '放弃未保存的改动？';

  @override
  String inspFileViewerYouHaveUnsavedEditsIn(String relativePath) {
    return '“$relativePath”中有未保存的编辑内容。';
  }

  @override
  String get inspFileViewerDiscard => '放弃';

  @override
  String get inspFileViewerFileSaved => '文件已保存';

  @override
  String inspFileViewerSaveFailed(String e) {
    return '保存失败：$e';
  }

  @override
  String get inspFileViewerBackToFiles => '返回文件列表';

  @override
  String get inspFileViewerEditInline => '行内编辑';

  @override
  String get inspFileViewerOpenInDialog => '放大预览';

  @override
  String get inspFileViewerPreviewTruncatedAt200Kb => '仅预览前 200 KB 内容（只读）';

  @override
  String get inspPreviewTabOnlyHttpAndHttpsUrls =>
      '预览面板仅支持 http:// 与 https:// 地址。';

  @override
  String get inspPreviewTabBack => '后退';

  @override
  String get inspPreviewTabForward => '前进';

  @override
  String get inspPreviewTabHttpLocalhost3000 => 'http://localhost:3000';

  @override
  String get inspPreviewTabCopyUrl => '复制地址';

  @override
  String get inspPreviewTabOpenInExternalBrowser => '在外部浏览器打开';

  @override
  String get inspPreviewTabDismiss => '关闭';

  @override
  String get inspPreviewTabPreviewUnavailable => '预览不可用';

  @override
  String get inspPreviewTabEmbeddedWebviewIsAvailableIn =>
      '内嵌 WebView 预览在 macOS 桌面端可用。';

  @override
  String get inspPreviewTabPreviewALiveAppOr => '实时预览本地服务或网页';

  @override
  String get inspPreviewTabEnterAUrlAboveOr => '在上方输入地址，或在「终端」中启动开发服务。';

  @override
  String get inspShellNewTab => '新建标签页';

  @override
  String get inspShellCloseTab => '关闭标签页';

  @override
  String get inspTabSpecNewTab => '新标签页';

  @override
  String get inspTabSpecReview => '审查';

  @override
  String get inspTabSpecTerminal => '终端';

  @override
  String get inspTabSpecBrowser => '浏览器';

  @override
  String get inspTerminalTabShell => '终端';

  @override
  String get inspTerminalTabAgents => '子代理';

  @override
  String get inspTerminalTabNoActiveSession => '暂无活跃会话';

  @override
  String get inspTerminalTabSelectASessionToView => '选择会话后可查看子代理运行记录。';

  @override
  String get inspTerminalTabFailedToLoadSubagents => '加载子代理失败';

  @override
  String get inspTerminalTabNoSubagentRunsYet => '暂无子代理运行记录';

  @override
  String get inspTerminalTabParallelAndDelegatedSubagentRuns =>
      '本会话触发的并行或委派子代理运行状态会显示在这里。';

  @override
  String get inspTerminalTabStartedNewShellSession => '已启动新的终端会话';

  @override
  String get inspTerminalTabNoActiveSession2 => '暂无活动会话';

  @override
  String get inspTerminalTabSelectASessionToOpen => '请先选择会话以打开交互式终端。';

  @override
  String get inspTerminalTabConnectingShell => '正在连接终端…';

  @override
  String get inspTerminalTabExited => '已退出';

  @override
  String get inspTerminalTabClearTerminal => '清空终端';

  @override
  String get inspTerminalTabNewRestartShell => '新建 / 重启终端';

  @override
  String get interactionDockActionRequiresYourApproval => '操作需要你的确认';

  @override
  String get interactionDockAllow => '允许';

  @override
  String get interactionDockAlways => '总是';

  @override
  String get interactionDockDeny => '拒绝';

  @override
  String get interactionDockCardsCopied => '已复制';

  @override
  String get interactionDockCardsCopyResource => '复制内容';

  @override
  String get interactionDockCardsRiskExecDelete => '风险：执行/删除';

  @override
  String get interactionDockCardsRiskNetwork => '风险：联网';

  @override
  String get interactionDockCardsRiskWrite => '风险：写入';

  @override
  String get interactionDockCardsRiskReview => '需确认';

  @override
  String get interactionDockCardsReason => '原因';

  @override
  String get interactionDockCardsSingleChoice => '单选';

  @override
  String get interactionDockCardsMultiSelect => '多选';

  @override
  String get keyboardShortcutsDlgSearchInConversation => '会话内搜索';

  @override
  String get keyboardShortcutsDlgInspectorNewTabReviewTermina =>
      '检查器：新标签 / 审阅 / 终端 / 文件 / 浏览器';

  @override
  String get keyboardShortcutsDlgToggleInspector => '切换检查器';

  @override
  String get keyboardShortcutsDlgGlobalQuickComposer => '全局快速输入';

  @override
  String get keyboardShortcutsDlgAllowTheFirstPendingApproval => '允许首个待审批';

  @override
  String get keyboardShortcutsDlgAlwaysAllowTheFirstPending => '总是允许首个待审批';

  @override
  String get keyboardShortcutsDlgDenyTheFirstPendingApproval => '拒绝首个待审批';

  @override
  String get keyboardShortcutsDlgShortcutHelp => '快捷键帮助';

  @override
  String get keyboardShortcutsDlgKeyboardShortcuts => '键盘快捷键';

  @override
  String get mermaidPreviewMermaidPreviewSupportsFlowchartGra =>
      'Mermaid 预览支持 flowchart/graph 流程图，当前仅显示源码。';

  @override
  String get mermaidPreviewMermaidFlowchartPreview => 'Mermaid 流程图预览';

  @override
  String get newSessionDlgWorkspacePathIsRequired => '请填写工作区路径';

  @override
  String get newSessionDlgWorkspace => '工作区';

  @override
  String get newSessionDlgWorktreeIsolation => 'Worktree 隔离';

  @override
  String get newSessionDlgSeparateGitBranchDirectory => '独立 Git 分支与目录';

  @override
  String get newSessionDlgPreset => '预设';

  @override
  String get newSessionDlgApprovalRequiredActionsAreRejected =>
      '需审批的操作会直接拒绝，不弹窗。';

  @override
  String get newSessionDlgSensitiveActionsAskForConfirmation => '敏感操作前会弹窗请求确认。';

  @override
  String get newSessionDlgDeny => '不询问';

  @override
  String get newSessionDlgMoreOptions => '更多选项';

  @override
  String get newSessionDlgExecutionMode => '执行模式';

  @override
  String get newSessionDlgSimulateWithoutModifyingFiles => '仅预演，不改动工作区';

  @override
  String get newSessionDlgReplayRecordedFixtures => '回放已记录结果';

  @override
  String get newSessionDlgModel => '模型';

  @override
  String get newSessionDlgReasoning => '推理强度';

  @override
  String get newSessionDlgInitialPromptOptional => '初始提示词（可选）';

  @override
  String get newSessionDlgDescribeTheTaskOrStart => '描述任务，或以 /技能名 开头…';

  @override
  String get sessionErrorCardModelResponseTimedOut => '模型响应超时';

  @override
  String get sessionErrorCardHostConnectionLost => '宿主连接已断开';

  @override
  String get sessionErrorCardConnectionIssue => '连接异常';

  @override
  String get sessionErrorCardTheModelStreamStoppedResponding =>
      '模型流长时间没有响应，当前会话内容已保留。';

  @override
  String get sessionErrorCardTheDesktopAppCannotReach =>
      '桌面端暂时无法访问 ruyi-host，请检查宿主是否正在运行。';

  @override
  String get sessionErrorCardThisRequestCouldNotFinish =>
      '本次请求未能完成，你可以重试或切换模型。';

  @override
  String get sessionErrorCardTechnicalDetails => '技术详情';

  @override
  String get sessionErrorCardCheckHostConnection => '检查宿主连接';

  @override
  String get sessionErrorCardSwitchModel => '切换模型';

  @override
  String get sessionMarkdownExportSelectASessionFirst => '请先选择会话';

  @override
  String get sessionMarkdownExportSessionReportExportedToMark =>
      '已导出会话 Markdown 报告';

  @override
  String get sessionOverviewPnlSkillsMcp => 'Skills 与 MCP';

  @override
  String get sessionOverviewPnlNoSkillsUsedOrMcp => '暂无已使用技能或已连接 MCP';

  @override
  String get sessionOverviewPnlContextUsage => '上下文占用';

  @override
  String sessionOverviewPnlTotal(String totalTokens) {
    return ' · 累计 $totalTokens';
  }

  @override
  String get sessionOverviewPnlTurnActivity => '本轮活动';

  @override
  String get sessionOverviewPnlEachBarIsOneTurn =>
      '每根柱代表一轮；柱高为该轮 token 用量，颜色区分缓存读取、新增输入与输出。';

  @override
  String get sessionOverviewPnlTimeline => '时间线';

  @override
  String get sessionOverviewPnlNewInput => '新增输入';

  @override
  String get sessionOverviewPnlTools => '工具';

  @override
  String get sessionOverviewPnlSkills => '技能';

  @override
  String get sessionOverviewPnlTurns => '轮次';

  @override
  String sessionOverviewPnlTurnTok(String turnIndex, String compactTotal) {
    return '第 $turnIndex 轮 · $compactTotal token';
  }

  @override
  String sessionOverviewPnlCache(String c) {
    return '缓存 $c';
  }

  @override
  String sessionOverviewPnlIn(String i) {
    return '输入 $i';
  }

  @override
  String sessionOverviewPnlOut(String o) {
    return '输出 $o';
  }

  @override
  String sessionOverviewPnlEffects(String effectCount) {
    return '$effectCount 项副作用';
  }

  @override
  String get sessionOverviewPnlExecutionTrace => '执行轨迹';

  @override
  String get sessionOverviewPnlNoTurnTraceRecordedYet => '暂无轮次轨迹记录。';

  @override
  String get sessionOverviewPnlCache2 => '缓存';

  @override
  String get sbAlsoRemoveWorktree => '同时移除 worktree';

  @override
  String get sbRefusedWhileItHasUncommitted => '有未提交更改时会拒绝清理';

  @override
  String get sbSessionTitle => '会话标题';

  @override
  String get sbNewWorktreeSession => '新建 Worktree 会话…';

  @override
  String get sbFiltersTheSessionListOnly => '仅筛选左侧会话列表；全局搜索用 ⌘K';

  @override
  String get sbRunning => '运行中';

  @override
  String get sbUnread => '未读';

  @override
  String get sbNoRunningSessions => '没有运行中的会话';

  @override
  String get sbNoUnreadSessions => '没有未读会话';

  @override
  String get sbClearFilters => '清除筛选';

  @override
  String get sbShowAll => '显示全部';

  @override
  String get sbsUnpin => '取消置顶';

  @override
  String get sbsPin => '置顶';

  @override
  String get tlCardItemSubagentFailed => '子代理失败';

  @override
  String get tlCardItemSubagent => '子代理';

  @override
  String get tlCardItemSubagentTrace => '子代理轨迹';

  @override
  String tlCardItemTurnStarted(String arg1) {
    return '第 $arg1 轮开始';
  }

  @override
  String tlCardItemContextCompacted(String strategy) {
    return '上下文已压缩（$strategy）';
  }

  @override
  String get tlCardItemContextCompacted2 => '上下文已压缩';

  @override
  String get tlCardItemCompleted => '已完成';

  @override
  String get tlCardItemInterrupted => '已中断';

  @override
  String get tlCardItemStoppedAtBudgetLimit => '达到预算上限已停止';

  @override
  String get tlCardItemEndedWithError => '因错误结束';

  @override
  String get tlCardItemBackgroundJobStarted => '后台任务已开始';

  @override
  String get tlCardItemBackgroundJobExited => '后台任务已退出';

  @override
  String get tlCardItemBackgroundJobFinished => '后台任务已完成';

  @override
  String tlCardItemBackgroundJobFailedExit(String exitCode) {
    return '后台任务失败（退出码 $exitCode）';
  }

  @override
  String get tlCardItemBackgroundJobStopped => '后台任务已停止';

  @override
  String tlCardItemBackgroundJobStopped2(String rawLabel) {
    return '后台任务已停止 · $rawLabel';
  }

  @override
  String get tlCardItemQuestionAsked => '收到提问';

  @override
  String tlCardItemQuestion(String preview) {
    return '提问 · $preview';
  }

  @override
  String get tlCardItemApprovalPolicyNeverApprovalGated =>
      '审批策略：从不询问（需审批的命令会被拒绝）';

  @override
  String get tlCardItemApprovalPolicyAskBeforeRunning => '审批策略：运行命令前询问';

  @override
  String tlCardItemStepCheckpointContinuing(String stepText) {
    return '步骤检查点$stepText · 继续执行';
  }

  @override
  String get tlCardItemNoProgress => '连续无进展';

  @override
  String get tlCardItemRepeatedFailure => '重复失败';

  @override
  String get tlCardItemLoopGuard => '循环保护';

  @override
  String tlCardItemLoopGuard2(String guard) {
    return '循环保护 · $guard';
  }

  @override
  String tlCardItemLoopGuard3(String guard, String answer) {
    return '循环保护 · $guard · $answer';
  }

  @override
  String get tlCardItemModelOrThinkingChanged => '模型或推理档位变化';

  @override
  String get tlCardItemToolSchemasChanged => '工具声明变化';

  @override
  String get tlCardItemContextCompacted3 => '上下文压缩';

  @override
  String get tlCardItemReasoningReplayRepaired => '推理回放修复';

  @override
  String get tlCardItemHistoryReverted => '历史回退';

  @override
  String get tlCardItemFirstRequest => '首次请求';

  @override
  String get tlCardItemNewCacheSeries => '新建缓存序列';

  @override
  String get tlCardItemRequestPrefixChanged => '请求前缀变化';

  @override
  String tlCardItemRequestSeries(String seriesReasonLabel) {
    return '请求系列 · $seriesReasonLabel';
  }

  @override
  String get tlCardItemRequestSeries2 => '请求系列';

  @override
  String tlCardItemFirstRequestCacheNA(String inputTokens) {
    return '首请求 $inputTokens · 缓存未上报';
  }

  @override
  String tlCardItemHeaderChangesStartANew(
    String inputTokens,
    String cacheReadTokens,
    String inputTokens2,
  ) {
    return '请求头变化会开启新的请求系列；实际提示缓存命中以服务商上报为准。首请求输入 $inputTokens，缓存读取 $cacheReadTokens，未缓存 $inputTokens2。';
  }

  @override
  String tlCardItemHeaderChangesStartANew2(String inputTokens) {
    return '请求头变化会开启新的请求系列。首请求输入 $inputTokens，服务商未上报缓存读取。';
  }

  @override
  String get tlCardItemCompactionSummary => '压缩摘要';

  @override
  String get tlCardItemDenied => '已拒绝';

  @override
  String get tlCardItemAllowed => '已允许';

  @override
  String get tlCardItemCancelled => '已取消';

  @override
  String get tlCardItemPending => '待处理';

  @override
  String get tlCardItemArgs => '参数';

  @override
  String get tlCardItemDeniedByApprovalPolicyThe => '已被审批策略拒绝，未执行该命令。';

  @override
  String get tlCardItemDetails => '详情';

  @override
  String get tlCardItemError => '错误';

  @override
  String get tlCardItemOutput => '输出';

  @override
  String get tlCardItemNotFound => '未找到';

  @override
  String get tlCardItemStopped => '已停止';

  @override
  String get tlCardItemRequestTimedOut => '请求超时';

  @override
  String get tlCardItemApprovalBlockedThisTurn => '审批阻止了本轮操作';

  @override
  String get tlCardItemVerifyFailedThisTurn => '验证未通过';

  @override
  String get tlCardItemVerifyFailedDetail => '重试后验证仍未通过，本轮未标记为已完成。';

  @override
  String get tlCardItemTurnBudgetExhausted => '本轮预算已用尽';

  @override
  String get tlCardItemStepLimitReached => '已达单轮步数上限';

  @override
  String get tlCardItemTimeLimitReached => '已达单轮时间上限';

  @override
  String get tlCardItemNoProgressDetected => '连续多步没有进展';

  @override
  String get tlCardItemRepeatedFailureDetected => '检测到重复失败';

  @override
  String get tlCardItemGenerationStoppedBeforeCompletion => '生成在完成前已停止。';

  @override
  String get tlCardItemTheModelTookTooLong => '模型响应超时，可重试继续。';

  @override
  String tlCardItemCurrentApprovalPolicyIsAuto(String approvalCount) {
    return '当前审批策略是“自动拒绝”，$approvalCount 个需审批操作没有执行。切到“需确认”后可重试。';
  }

  @override
  String tlCardItemActionSWereRejectedAnd(String approvalCount) {
    return '本轮有 $approvalCount 个操作被拒绝，未执行。确认权限后再重试。';
  }

  @override
  String get tlCardItemEffectiveTokensExceededTheTurn =>
      '本轮有效 token 已超过上限，已停止执行以避免失控消耗。已完成内容会保留，可缩小任务范围或发送“继续”接着做。';

  @override
  String get tlCardItemThisTurnReachedTheStep =>
      '本轮已达到步数上限并暂停。已完成内容会保留，发送“继续”可接着做。';

  @override
  String get tlCardItemThisTurnReachedTheTime => '本轮已达到时间上限并暂停。发送“继续”可在下一轮接着做。';

  @override
  String get tlCardItemSwitchToAsk => '切换为需确认';

  @override
  String get tlCardItemHideDetails => '收起详情';

  @override
  String get tlCardItemPlan => '计划';

  @override
  String get tlCardItemApproveToSwitchToBuild => '批准后切换到构建模式并自动继续执行。';

  @override
  String get tlCardItemApproving => '正在进入构建…';

  @override
  String get tlCardItemApproveBuild => '批准并构建';

  @override
  String get tlCardItemPreEditSnapshot => '执行前快照';

  @override
  String get tlCardItemPostEditSnapshot => '执行后快照';

  @override
  String get tlCardItemSnapshot => '快照';

  @override
  String get tlCardItemModelCall => '模型调用';

  @override
  String get tlCardItemWorkspaceCheck => '工作区检查';

  @override
  String tlCardItemIn(String inputTokens) {
    return '输入 $inputTokens';
  }

  @override
  String tlCardItemOut(String outputTokens) {
    return '输出 $outputTokens';
  }

  @override
  String tlCardItemCache(String round) {
    return '缓存 $round%';
  }

  @override
  String get tlListChromeGoalCompleted => '目标已完成';

  @override
  String get tlListChromeGoalPaused => '目标已暂停';

  @override
  String get tlListChromeGoalInProgress => '目标进行中';

  @override
  String tlListChromeRounds(String rounds) {
    return '续跑 $rounds 轮';
  }

  @override
  String get tlListChromeResuming => '正在恢复…';

  @override
  String get tlListChromeResumeGoal => '恢复目标';

  @override
  String get tlListChromePausing => '正在暂停…';

  @override
  String get tlListChromePauseGoal => '暂停目标';

  @override
  String get tlListChromeStopping => '正在停止…';

  @override
  String get tlListChromeStopGoal => '停止目标';

  @override
  String get tlListChromeLoadingEarlierEvents => '正在加载更早消息…';

  @override
  String get tlListChromeLoadEarlierEvents => '加载更早消息';

  @override
  String get tlMarkdownDisableLineWrap => '关闭自动换行';

  @override
  String get tlMarkdownWrapLongLines => '自动换行';

  @override
  String get tlMarkdownWrap => '换行';

  @override
  String get tlMarkdownShiftScrollOrDragThe => 'Shift+滚轮或拖动滚动条可横向滚动';

  @override
  String get tlPaneExplainThisRepo => '解释当前仓库';

  @override
  String get tlPaneExplainTheStructureOfThis => '解释当前仓库的目录结构和关键入口文件。';

  @override
  String get tlPaneReviewUncommittedChanges => '检查未提交改动';

  @override
  String get tlPaneReviewTheUncommittedChangesIn => '检查当前工作区未提交的改动并指出潜在风险。';

  @override
  String get tlPaneRunTestsAndDiagnose => '跑测试并定位失败';

  @override
  String get tlPaneFindTheRelevantTestCommand => '找到相关的测试命令并运行，定位任何失败原因。';

  @override
  String get tlPaneCommandCenter => '命令中心';

  @override
  String get tlPaneOpenWorkspace => '打开工作区';

  @override
  String get tlPaneTipRealTurnsRunIn =>
      '提示：real 模式会在工作区真实执行并自动记录 Shadow-Git 快照；使用 /dry-run 预演，或 /replay 回放已记录的效应。';

  @override
  String tlPaneNoMessagesMatch(String searchQuery) {
    return '没有匹配“$searchQuery”的消息';
  }

  @override
  String get tlPaneSearchInConversation => '搜索当前会话…';

  @override
  String get tlPanePreviousMatch => '上一个匹配';

  @override
  String get tlPaneNextMatch => '下一个匹配';

  @override
  String get tlTailsMoreActions => '更多操作';

  @override
  String get tlTailsForkHere => '从此分叉';

  @override
  String tlTailsFailed(String errorsLength) {
    return ' · $errorsLength 次失败';
  }

  @override
  String tlTailsRunning(
    String step,
    String count,
    String active,
    String failSuffix,
  ) {
    return '正在执行 $step/$count · $active$failSuffix';
  }

  @override
  String tlTailsExecutedStepsFailed(
    String count,
    String errorsLength,
    String breakdownSuffix,
  ) {
    return '执行工具 $count 次 · $errorsLength 次失败$breakdownSuffix';
  }

  @override
  String tlTailsExecutedSteps(
    String count,
    String breakdownSuffix,
    String suffix,
  ) {
    return '执行工具 $count 次$breakdownSuffix$suffix';
  }

  @override
  String get topToolbarHideAuditTrail => '隐藏审计轨迹';

  @override
  String get topToolbarShowAuditTrail => '显示审计轨迹';

  @override
  String get trustBarCopyResponse => '复制回复';

  @override
  String get trustBarCopyTurnSummary => '复制本轮摘要';

  @override
  String get trustBarTurnSummaryCopied => '已复制本轮摘要';

  @override
  String get trustBarOpenTurnDiff => '查看本轮 Diff';

  @override
  String get trustBarRollbackToBeforeThisTurn => '回滚到本轮之前';

  @override
  String trustBarTok(String totalTokens) {
    return '用量 $totalTokens tok';
  }

  @override
  String trustBarCache(String round) {
    return '缓存 $round%';
  }

  @override
  String get trustBarCacheNA => '缓存未上报';

  @override
  String get trustBarVerifyPassed => '已验证';

  @override
  String get trustBarVerifyFailed => '验证未通过';

  @override
  String get trustBarVerifyStale => '验证已失效';

  @override
  String get trustBarRollbackWorkspace => '回滚工作区？';

  @override
  String trustBarThisStagesARevertOf(String snapshotId) {
    return '这将把工作区文件暂存回滚到快照 $snapshotId。提交前你仍可检查并提交或取消回滚。';
  }

  @override
  String get trustBarStageRollback => '暂存回滚';

  @override
  String trustBarThisStagesARevertTo(String seq) {
    return '这将暂存回滚到事件 #$seq。提交前你仍可检查并提交或取消。';
  }

  @override
  String trustBarTurn(String turnIndex) {
    return '第 $turnIndex 轮';
  }

  @override
  String trustBarInputOutput(String arg1, String arg2) {
    return '输入 $arg1 · 输出 $arg2';
  }

  @override
  String trustBarCache2(String arg1) {
    return '缓存命中 $arg1%';
  }

  @override
  String get trustBarCacheNotReportedByProvider => '缓存命中未上报';

  @override
  String trustBarDurationS(String arg1) {
    return '耗时 ${arg1}s';
  }

  @override
  String trustBarSnapshot(String snapshotId) {
    return '快照 $snapshotId';
  }

  @override
  String get wbBannersReal => '真实执行';

  @override
  String get wbBannersExecutionModeRealAppliesChanges =>
      '执行模式：真实执行会读写文件，预演模式仅模拟效应，回放模式复用已记录结果。';

  @override
  String get wbBannersReconnecting => '重连中';

  @override
  String worktreeBranchBadgeDirty(String worktreeBranch, String changedCount) {
    return '$worktreeBranch · $changedCount 处未提交';
  }

  @override
  String worktreeBranchBadgeWorktreeBranchUncommittedChan(
    String worktreeBranch,
  ) {
    return '工作树分支：$worktreeBranch（有未提交改动）';
  }

  @override
  String worktreeBranchBadgeWorktreeBranch(String worktreeBranch) {
    return '工作树分支：$worktreeBranch';
  }

  @override
  String hooksLastFailure(String eventName, String error) {
    return '最近失败：$eventName · $error';
  }

  @override
  String get settingsKernelOk => '正常';

  @override
  String get settingsKernelMissing => '缺失';

  @override
  String settingsHealthSummary(
    String version,
    String kernelState,
    String sessionsCount,
    String blobCount,
    String capSuffix,
  ) {
    return '宿主 $version · 内核 $kernelState · $sessionsCount 个会话 · $blobCount 个对象$capSuffix';
  }

  @override
  String get cmddlgHideAuditTrail => '隐藏审计轨迹';

  @override
  String get cmddlgShowAuditTrail => '显示审计轨迹';

  @override
  String get cmpCacheNotReported => '未上报';

  @override
  String cmpMetricsTooltip(
    String turnsCount,
    String stepsCount,
    String tpsText,
    String inputTokens,
    String outputTokens,
    String cacheReadTokens,
    String cacheText,
    String contextTokens,
    String contextLimit,
    String usagePct,
    String costText,
  ) {
    return '轮次：$turnsCount · 步数：$stepsCount · $tpsText\n输入：$inputTokens · 输出：$outputTokens · 缓存命中：$cacheReadTokens ($cacheText)\n上下文：$contextTokens / $contextLimit ($usagePct%) · 费用：\$$costText';
  }

  @override
  String cmpctrlRemoteAuthority(String authority) {
    return '远程 · $authority';
  }

  @override
  String reviewTabMergeIntoBranch(String branch) {
    return '合并回 $branch';
  }

  @override
  String get reviewTabBaseBranchFallback => '基线';

  @override
  String reviewTabCommentsCount(int count) {
    return '已暂存 $count 条评审意见';
  }

  @override
  String inspTerminalRunsCount(int count) {
    return '共 $count 次运行';
  }

  @override
  String tlCardItemStepsCount(int count) {
    return '$count 步';
  }

  @override
  String tlCardItemToolCallsCount(int count) {
    return '$count 次工具';
  }

  @override
  String tlCardItemFirstRequestUncached(String input, String uncached) {
    return '首请求 $input · 未缓存 $uncached';
  }

  @override
  String tlCardItemFirstRequestUncachedHit(
    String input,
    String uncached,
    String hit,
  ) {
    return '首请求 $input · 未缓存 $uncached · 命中 $hit%';
  }

  @override
  String get subagentCreateTitle => '新建子代理';

  @override
  String get subagentEditTitle => '编辑子代理';

  @override
  String get subagentDeleteTitle => '删除子代理？';

  @override
  String subagentDeleteConfirm(String name) {
    return '将从 ~/.ruyi/subagents 删除用户子代理 $name，不会影响工作区文件。';
  }

  @override
  String get subagentSaved => '子代理已保存';

  @override
  String get subagentDeleted => '子代理已删除';

  @override
  String get subagentWorkspaceReadOnly => '工作区清单只读';

  @override
  String get subagentManageHint =>
      '可在 ~/.ruyi/subagents 新建、编辑和删除用户级清单；工作区 .ruyi/subagents 清单只读。';

  @override
  String get subagentSystemPromptLabel => '系统提示词';

  @override
  String get subagentSystemPromptRequired => '系统提示词不能为空';

  @override
  String get subagentAllowedTools => '允许的工具';

  @override
  String get subagentReadonlyLabel => '只读模式（仅允许 read、lsp、question 工具）';

  @override
  String get subagentMaxStepsLabel => 'maxSteps（0–64）';

  @override
  String get subagentMaxStepsHardHint => '0 表示使用默认步数；硬上限为 64';

  @override
  String get subagentMaxStepsInvalid => 'maxSteps 必须是 0 到 64 之间的整数';

  @override
  String get subagentReadonlyToolsError => '只读子代理只能允许 read、lsp、question 工具';

  @override
  String get teamsTitle => '团队';

  @override
  String get teamsNewTeam => '新建团队';

  @override
  String get teamsEmptyTitle => '暂无团队';

  @override
  String get teamsEmptyHint => '创建团队以跨会话协作、分配任务和发送消息。';

  @override
  String get teamsSelectHint => '选择一个团队查看任务、消息和成员。';

  @override
  String get teamsLoadFailed => '加载团队失败';

  @override
  String get teamsDetailLoadFailed => '加载团队详情失败';

  @override
  String teamsActionFailed(String error) {
    return '团队操作失败：$error';
  }

  @override
  String get teamsToggleAutoRefresh => '切换自动刷新';

  @override
  String get teamsTabTasks => '任务';

  @override
  String get teamsTabMessages => '消息';

  @override
  String get teamsTabMembers => '成员';

  @override
  String get teamsFilterAll => '全部';

  @override
  String get teamsStatusOpen => '待认领';

  @override
  String get teamsStatusClaimed => '进行中';

  @override
  String get teamsStatusCompleted => '已完成';

  @override
  String get teamsStatusFailed => '已失败';

  @override
  String get teamsNewTask => '新建任务';

  @override
  String get teamsTaskTitleLabel => '任务标题';

  @override
  String get teamsDescriptionLabel => '描述（可选）';

  @override
  String get teamsTaskTitleRequired => '标题不能为空';

  @override
  String get teamsCreatorLabel => '创建者会话';

  @override
  String get teamsEmptyTasks => '没有符合筛选条件的任务';

  @override
  String get teamsClaimAction => '认领';

  @override
  String get teamsClaimSessionLabel => '认领会话';

  @override
  String get teamsCompleteAction => '完成';

  @override
  String get teamsFailAction => '标记失败';

  @override
  String get teamsSummaryLabel => '总结（可选）';

  @override
  String get teamsFailReasonLabel => '失败原因（可选）';

  @override
  String teamsOwnerLabel(String sessionId) {
    return '负责人：$sessionId';
  }

  @override
  String get teamsBroadcast => '广播';

  @override
  String get teamsMessageHint => '输入消息…';

  @override
  String get teamsSendAction => '发送';

  @override
  String get teamsEmptyMessages => '暂无消息';

  @override
  String get teamsFromLabel => '发送方';

  @override
  String get teamsToLabel => '接收方';

  @override
  String get teamsAddMember => '添加成员';

  @override
  String get teamsSessionIdLabel => '会话 ID';

  @override
  String get teamsRoleLabel => '角色';

  @override
  String get teamsSessionIdRequired => '会话 ID 不能为空';

  @override
  String get teamsMemberAlreadyExists => '该会话已是团队成员';

  @override
  String get teamsEmptyMembers => '暂无成员';

  @override
  String teamsMemberCount(int count) {
    return '$count 位成员';
  }

  @override
  String get teamsTeamNameLabel => '团队名称';

  @override
  String get teamsTeamNameRequired => '团队名称不能为空';

  @override
  String get teamsOwnerSessionLabel => '所有者会话';

  @override
  String get planExitApprovalTitle => '批准计划并开始构建';

  @override
  String get planApprovedNotice => '已批准计划 · 已切换到构建';

  @override
  String get reviewTabRevertHunk => '回退此变更块';
}
