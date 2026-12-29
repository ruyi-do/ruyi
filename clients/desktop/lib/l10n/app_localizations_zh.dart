// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => 'ruyi';

  @override
  String get menuFile => '文件';

  @override
  String get menuSession => '会话';

  @override
  String get newSession => '新建会话';

  @override
  String get newRealSession => '新建真实会话';

  @override
  String get newDryRunSession => '新建演练会话 (Dry-Run)';

  @override
  String get openWorkspace => '打开工作区…';

  @override
  String get providerKeysMenu => '模型密钥…';

  @override
  String get preferencesMenu => '外观与语言…';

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
  String get search => '搜索';

  @override
  String get hideSearch => '收起搜索';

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
  String get composerHint => '向 ruyi 提问…（⌘Enter 发送）';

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
    return '$totalTokens · 缓存命中 $cachePct%';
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
  String get redoCancel => '重做 (取消撤销)';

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
  String get settingsTitle => '外观与语言';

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
  String get clearUnusedBlobs => '清理未引用 Blob';

  @override
  String get updateChannel => '更新通道';

  @override
  String get confirmDeleteTitle => '确认删除';
}
